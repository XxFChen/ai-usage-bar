import Foundation
import Security

public protocol HTTPClient: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionHTTPClient: HTTPClient {
    private let session: URLSession

    public init(timeout: TimeInterval = 15) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: config)
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderFetchError.invalidResponse
        }
        return (data, http)
    }
}

public enum ProviderFetchError: LocalizedError, Equatable, Sendable {
    case disabled
    case missingCredentials(String)
    case unauthorized
    case rateLimited(retryAfterSeconds: Int?)
    case httpError(statusCode: Int, message: String?)
    case invalidResponse
    case decodingError(String)
    case networkError(String)

    public var errorDescription: String? {
        switch self {
        case .disabled:
            return "未启用"
        case .missingCredentials(let detail):
            return detail
        case .unauthorized:
            return "登录态已过期或 Token 无效，请重新登录 CLI 或更新 Token"
        case .rateLimited(let retryAfter):
            if let retryAfter {
                return "请求过于频繁（429），建议 \(retryAfter) 秒后重试"
            }
            return "请求过于频繁（429），已自动暂停本轮查询"
        case .httpError(let statusCode, let message):
            if let message, !message.isEmpty {
                return "HTTP \(statusCode)：\(message)"
            }
            return "HTTP 请求失败（状态码 \(statusCode)）"
        case .invalidResponse:
            return "服务器返回了无效响应"
        case .decodingError(let detail):
            return "数据解析失败：\(detail)"
        case .networkError(let detail):
            return "网络错误：\(detail)"
        }
    }
}

public protocol UsageProviderClient: Sendable {
    var providerID: AIProviderID { get }
    func fetchUsage(config: ProviderConfiguration, now: Date) async throws -> ProviderUsageSnapshot
}

public enum CredentialLoader {
    public static func expandPath(_ rawPath: String) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        return (trimmed as NSString).expandingTildeInPath
    }

    public static func readJSONObject(atPath rawPath: String) throws -> [String: Any] {
        let path = expandPath(rawPath)
        guard FileManager.default.fileExists(atPath: path) else {
            throw ProviderFetchError.missingCredentials("未找到本地凭证文件：\(rawPath)")
        }
        let url = URL(fileURLWithPath: path)
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ProviderFetchError.missingCredentials("无法读取凭证文件（\(error.localizedDescription)）")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ProviderFetchError.decodingError("凭证文件不是有效的 JSON")
        }
        return object
    }

    public static func writeJSONObject(_ object: [String: Any], toPath rawPath: String) throws {
        let path = expandPath(rawPath)
        let url = URL(fileURLWithPath: path)
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: [.atomic])
    }

    /// Checks whether a generic password entry exists in macOS Keychain without reading its secret value.
    public static func hasGenericPassword(service: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        return SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess
    }

    /// Reads a generic password payload from macOS Keychain via `/usr/bin/security` first (avoids ad-hoc ACL prompts), falling back to Security framework.
    public static func readGenericPassword(service: String) -> Data? {
        if let cliData = readGenericPasswordViaSecurityCLI(service: service) {
            return decodeKeychainPayload(cliData)
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, !data.isEmpty {
            return decodeKeychainPayload(data)
        }
        return nil
    }

    private static func decodeKeychainPayload(_ data: Data) -> Data {
        guard let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !str.isEmpty else {
            return data
        }
        if str.hasPrefix("{") {
            return Data(str.utf8)
        }
        // macOS `security -w` sometimes hex-encodes UTF-8 payloads.
        if str.count % 2 == 0, str.allSatisfy({ $0.isHexDigit }) {
            var bytes = Data()
            bytes.reserveCapacity(str.count / 2)
            var index = str.startIndex
            while index < str.endIndex {
                let next = str.index(index, offsetBy: 2)
                if let byte = UInt8(str[index..<next], radix: 16) {
                    bytes.append(byte)
                } else {
                    return data
                }
                index = next
            }
            return bytes
        }
        return data
    }

    /// Updates an existing generic password payload in macOS Keychain in-place (preserving ACLs/attributes).
    @discardableResult
    public static func updateGenericPassword(service: String, data: Data) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data
        ]
        return SecItemUpdate(query as CFDictionary, attributes as CFDictionary) == errSecSuccess
    }

    private static func readGenericPasswordViaSecurityCLI(service: String) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", service, "-w"]
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        let raw = stdout.fileHandleForReading.readDataToEndOfFile()
        guard let text = String(data: raw, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            return nil
        }
        return text.data(using: .utf8)
    }

    public static func extractRetryAfter(from response: HTTPURLResponse) -> Int? {
        if let value = response.value(forHTTPHeaderField: "Retry-After"),
           let seconds = Int(value.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return seconds
        }
        return nil
    }
}

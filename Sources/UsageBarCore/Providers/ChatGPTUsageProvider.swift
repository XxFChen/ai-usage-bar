import Foundation

public struct ChatGPTUsageProvider: UsageProviderClient {
    public let providerID: AIProviderID = .chatgpt
    private let httpClient: any HTTPClient
    private let endpointURL: URL
    private let tokenURL: URL

    public init(
        httpClient: any HTTPClient = URLSessionHTTPClient(),
        endpointURL: URL = URL(string: "https://chatgpt.com/backend-api/wham/usage")!,
        tokenURL: URL = URL(string: "https://auth.openai.com/oauth/token")!
    ) {
        self.httpClient = httpClient
        self.endpointURL = endpointURL
        self.tokenURL = tokenURL
    }

    private struct ResolvedCreds {
        let accessToken: String
        let refreshToken: String?
        let accountID: String?
        let sourceDescription: String
        let credentialFilePath: String?
    }

    public func fetchUsage(config: ProviderConfiguration, now: Date = Date()) async throws -> ProviderUsageSnapshot {
        let creds = try resolveCredentials(config: config)

        let firstResult = try await performUsageRequest(
            accessToken: creds.accessToken,
            accountID: creds.accountID
        )

        if (200...299).contains(firstResult.response.statusCode) {
            return try Self.parseUsageResponse(
                data: firstResult.data,
                now: now,
                sourceDescription: creds.sourceDescription
            )
        }

        // Auto-refresh expired OAuth token on 401/403 when refresh_token is available.
        if (firstResult.response.statusCode == 401 || firstResult.response.statusCode == 403),
           let refreshToken = creds.refreshToken, !refreshToken.isEmpty {
            let refreshed = try await OAuthTokenRefresher.refreshCodexToken(
                refreshToken: refreshToken,
                httpClient: httpClient,
                tokenURL: tokenURL
            )
            if let filePath = creds.credentialFilePath {
                persistRefreshedCodexFile(atPath: filePath, refreshed: refreshed, now: now)
            }
            let retryResult = try await performUsageRequest(
                accessToken: refreshed.accessToken,
                accountID: creds.accountID
            )
            return try handleHTTPResult(retryResult, now: now, sourceDescription: creds.sourceDescription)
        }

        return try handleHTTPResult(firstResult, now: now, sourceDescription: creds.sourceDescription)
    }

    private func performUsageRequest(
        accessToken: String,
        accountID: String?
    ) async throws -> (data: Data, response: HTTPURLResponse) {
        var request = URLRequest(url: endpointURL)
        request.httpMethod = "GET"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("UsageBar/1.0", forHTTPHeaderField: "User-Agent")
        if let accountID, !accountID.isEmpty {
            request.setValue(accountID, forHTTPHeaderField: "ChatGPT-Account-Id")
        }

        do {
            let (data, response) = try await httpClient.data(for: request)
            return (data, response)
        } catch let err as ProviderFetchError {
            throw err
        } catch {
            throw ProviderFetchError.networkError(error.localizedDescription)
        }
    }

    private func handleHTTPResult(
        _ result: (data: Data, response: HTTPURLResponse),
        now: Date,
        sourceDescription: String
    ) throws -> ProviderUsageSnapshot {
        switch result.response.statusCode {
        case 200...299:
            return try Self.parseUsageResponse(data: result.data, now: now, sourceDescription: sourceDescription)
        case 401, 403:
            throw ProviderFetchError.unauthorized
        case 429:
            throw ProviderFetchError.rateLimited(retryAfterSeconds: CredentialLoader.extractRetryAfter(from: result.response))
        default:
            let snippet = String(data: result.data.prefix(200), encoding: .utf8)
            throw ProviderFetchError.httpError(statusCode: result.response.statusCode, message: snippet)
        }
    }

    private func resolveCredentials(config: ProviderConfiguration) throws -> ResolvedCreds {
        switch config.authMode {
        case .disabled:
            throw ProviderFetchError.disabled
        case .webLogin:
            throw ProviderFetchError.missingCredentials("请点击「登录 ChatGPT」完成账号登录")
        case .manualToken:
            let token = config.manualAccessToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else {
                throw ProviderFetchError.missingCredentials("请先在设置中填写 ChatGPT Access Token")
            }
            let account = config.extraIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            return ResolvedCreds(
                accessToken: token,
                refreshToken: nil,
                accountID: account.isEmpty ? nil : account,
                sourceDescription: "手动 Token",
                credentialFilePath: nil
            )
        case .localCLI:
            let json = try CredentialLoader.readJSONObject(atPath: config.credentialFilePath)
            let tokens = json["tokens"] as? [String: Any]
            let accessToken = (tokens?["access_token"] as? String)
                ?? (json["access_token"] as? String)
                ?? (json["accessToken"] as? String)
            guard let token = accessToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else {
                throw ProviderFetchError.missingCredentials("在 \(config.credentialFilePath) 中未找到 access_token，请先运行 codex login")
            }
            let refreshToken = ((tokens?["refresh_token"] as? String) ?? (json["refresh_token"] as? String))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let fileAccountID = (tokens?["account_id"] as? String)
                ?? (json["account_id"] as? String)
            let overrideAccount = config.extraIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            let accountID = overrideAccount.isEmpty ? fileAccountID : overrideAccount
            return ResolvedCreds(
                accessToken: token,
                refreshToken: refreshToken,
                accountID: accountID,
                sourceDescription: "Codex CLI",
                credentialFilePath: config.credentialFilePath
            )
        }
    }

    private func persistRefreshedCodexFile(atPath rawPath: String, refreshed: OAuthRefreshResult, now: Date) {
        guard var json = try? CredentialLoader.readJSONObject(atPath: rawPath) else { return }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        if var tokens = json["tokens"] as? [String: Any] {
            tokens["access_token"] = refreshed.accessToken
            if let newRefresh = refreshed.refreshToken, !newRefresh.isEmpty {
                tokens["refresh_token"] = newRefresh
            }
            if let newID = refreshed.idToken, !newID.isEmpty {
                tokens["id_token"] = newID
            }
            json["tokens"] = tokens
        } else {
            json["access_token"] = refreshed.accessToken
            if let newRefresh = refreshed.refreshToken, !newRefresh.isEmpty {
                json["refresh_token"] = newRefresh
            }
        }
        json["last_refresh"] = iso.string(from: now)
        try? CredentialLoader.writeJSONObject(json, toPath: rawPath)
    }

    // MARK: - Response Parsing

    private struct WhamUsageResponse: Decodable {
        let plan_type: String?
        let rate_limit: RateLimitBlock?
        let credits: CreditsBlock?
    }

    private struct CreditsBlock: Decodable {
        let has_credits: Bool?
        let unlimited: Bool?
        let balance: FlexibleBalanceValue?

        var numericBalance: Double? {
            balance?.numericValue
        }

        var hasAvailableCredits: Bool {
            if unlimited == true { return true }
            return (has_credits == true) && ((numericBalance ?? 0) > 0)
        }
    }

    private enum FlexibleBalanceValue: Decodable {
        case string(String)
        case number(Double)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let n = try? container.decode(Double.self) {
                self = .number(n)
            } else if let s = try? container.decode(String.self) {
                self = .string(s)
            } else {
                throw DecodingError.typeMismatch(
                    FlexibleBalanceValue.self,
                    DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Expected numeric or string balance")
                )
            }
        }

        var numericValue: Double? {
            switch self {
            case .number(let n):
                return n
            case .string(let s):
                return Double(s.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
    }

    private struct RateLimitBlock: Decodable {
        let allowed: Bool?
        let limit_reached: Bool?
        let primary_window: WindowBlock?
        let secondary_window: WindowBlock?
    }

    private struct WindowBlock: Decodable {
        let used_percent: Double?
        let limit_window_seconds: Double?
        let reset_after_seconds: Double?
        let reset_at: Double?
    }

    public static func parseUsageResponse(
        data: Data,
        now: Date = Date(),
        sourceDescription: String = "Codex CLI"
    ) throws -> ProviderUsageSnapshot {
        let decoded: WhamUsageResponse
        do {
            decoded = try JSONDecoder().decode(WhamUsageResponse.self, from: data)
        } catch {
            throw ProviderFetchError.decodingError("无法解析 ChatGPT 额度 JSON：\(error.localizedDescription)")
        }

        let windows = [decoded.rate_limit?.primary_window, decoded.rate_limit?.secondary_window].compactMap { $0 }

        var shortWindow: QuotaWindow?
        var weeklyWindow: QuotaWindow?

        for window in windows {
            guard let used = window.used_percent else { continue }
            let remaining = max(0, min(100, 100.0 - used))
            let resetDate: Date?
            if let resetAtEpoch = window.reset_at, resetAtEpoch > 0 {
                resetDate = Date(timeIntervalSince1970: resetAtEpoch)
            } else if let resetAfter = window.reset_after_seconds, resetAfter >= 0 {
                resetDate = now.addingTimeInterval(resetAfter)
            } else {
                resetDate = nil
            }

            let duration = window.limit_window_seconds
            let isLongWindow = (duration ?? 18_000) > 86_400
            if isLongWindow {
                let label = (duration ?? 604_800) >= 518_400 ? "周额度" : "周期额度"
                weeklyWindow = QuotaWindow(
                    label: label,
                    remainingPercent: remaining,
                    windowDurationSeconds: duration,
                    resetAt: resetDate
                )
            } else {
                let hours = Int(round((duration ?? 18_000) / 3_600))
                let label = hours == 5 ? "5小时" : "\(max(1, hours))小时"
                shortWindow = QuotaWindow(
                    label: label,
                    remainingPercent: remaining,
                    windowDurationSeconds: duration,
                    resetAt: resetDate
                )
            }
        }

        let planTitle = decoded.plan_type.map { $0.capitalized }
        let isLimitReached = (decoded.rate_limit?.limit_reached == true) || (decoded.rate_limit?.allowed == false)
        let hasExtraUsageAvailable = decoded.credits?.hasAvailableCredits == true

        return ProviderUsageSnapshot(
            provider: .chatgpt,
            state: .connected,
            planName: planTitle,
            fiveHourWindow: shortWindow,
            weeklyWindow: weeklyWindow,
            modelDetails: [],
            isLimitReached: isLimitReached,
            hasExtraUsageAvailable: hasExtraUsageAvailable,
            lastUpdated: now,
            sourceDescription: sourceDescription
        )
    }
}

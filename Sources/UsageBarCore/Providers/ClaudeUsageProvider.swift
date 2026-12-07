import Foundation

public struct ClaudeUsageProvider: UsageProviderClient {
    public static let keychainService = "Claude Code-credentials"

    public let providerID: AIProviderID = .claude
    private let httpClient: any HTTPClient
    private let endpointURL: URL
    private let tokenURL: URL

    public init(
        httpClient: any HTTPClient = URLSessionHTTPClient(),
        endpointURL: URL = URL(string: "https://api.anthropic.com/api/oauth/usage")!,
        tokenURL: URL = URL(string: "https://platform.claude.com/v1/oauth/token")!
    ) {
        self.httpClient = httpClient
        self.endpointURL = endpointURL
        self.tokenURL = tokenURL
    }

    private enum CredentialBacking {
        case manual
        case file(path: String)
        case keychain(service: String)
    }

    private struct ResolvedCreds {
        let accessToken: String
        let refreshToken: String?
        let expiresAtMs: Double?
        let sourceDescription: String
        let backing: CredentialBacking
    }

    public func fetchUsage(config: ProviderConfiguration, now: Date = Date()) async throws -> ProviderUsageSnapshot {
        var creds = try resolveCredentials(config: config)

        // Proactively refresh if expiresAt is known and already within 2 minutes of expiry.
        if let expiresAtMs = creds.expiresAtMs,
           expiresAtMs > 0,
           Date(timeIntervalSince1970: expiresAtMs / 1000.0) <= now.addingTimeInterval(120),
           let refreshToken = creds.refreshToken, !refreshToken.isEmpty {
            if let refreshed = try? await OAuthTokenRefresher.refreshClaudeToken(
                refreshToken: refreshToken,
                httpClient: httpClient,
                tokenURL: tokenURL
            ) {
                persistRefreshedClaudeCredentials(backing: creds.backing, refreshed: refreshed, now: now)
                creds = ResolvedCreds(
                    accessToken: refreshed.accessToken,
                    refreshToken: refreshed.refreshToken ?? creds.refreshToken,
                    expiresAtMs: refreshed.expiresInSeconds.map { (now.timeIntervalSince1970 + $0) * 1000.0 },
                    sourceDescription: creds.sourceDescription,
                    backing: creds.backing
                )
            }
        }

        let firstResult = try await performUsageRequest(accessToken: creds.accessToken)
        if (200...299).contains(firstResult.response.statusCode) {
            return try Self.parseUsageResponse(
                data: firstResult.data,
                now: now,
                sourceDescription: creds.sourceDescription
            )
        }

        if (firstResult.response.statusCode == 401 || firstResult.response.statusCode == 403),
           let refreshToken = creds.refreshToken, !refreshToken.isEmpty {
            let refreshed = try await OAuthTokenRefresher.refreshClaudeToken(
                refreshToken: refreshToken,
                httpClient: httpClient,
                tokenURL: tokenURL
            )
            persistRefreshedClaudeCredentials(backing: creds.backing, refreshed: refreshed, now: now)
            let retryResult = try await performUsageRequest(accessToken: refreshed.accessToken)
            return try handleHTTPResult(retryResult, now: now, sourceDescription: creds.sourceDescription)
        }

        return try handleHTTPResult(firstResult, now: now, sourceDescription: creds.sourceDescription)
    }

    private func performUsageRequest(accessToken: String) async throws -> (data: Data, response: HTTPURLResponse) {
        var request = URLRequest(url: endpointURL)
        request.httpMethod = "GET"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("claude-code/2.0.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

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
            throw ProviderFetchError.missingCredentials("请点击「登录 Claude」完成账号登录")
        case .manualToken:
            let token = config.manualAccessToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else {
                throw ProviderFetchError.missingCredentials("请先在设置中填写 Claude OAuth Access Token")
            }
            return ResolvedCreds(
                accessToken: token,
                refreshToken: nil,
                expiresAtMs: nil,
                sourceDescription: "手动 Token",
                backing: .manual
            )
        case .localCLI:
            if let json = try? CredentialLoader.readJSONObject(atPath: config.credentialFilePath),
               let extracted = Self.extractTokens(from: json) {
                return ResolvedCreds(
                    accessToken: extracted.accessToken,
                    refreshToken: extracted.refreshToken,
                    expiresAtMs: extracted.expiresAtMs,
                    sourceDescription: "Claude Code 文件",
                    backing: .file(path: config.credentialFilePath)
                )
            }
            if config.allowKeychainFallback,
               let keychainData = CredentialLoader.readGenericPassword(service: Self.keychainService),
               let json = try? JSONSerialization.jsonObject(with: keychainData) as? [String: Any],
               let extracted = Self.extractTokens(from: json) {
                return ResolvedCreds(
                    accessToken: extracted.accessToken,
                    refreshToken: extracted.refreshToken,
                    expiresAtMs: extracted.expiresAtMs,
                    sourceDescription: "Claude Code 钥匙串",
                    backing: .keychain(service: Self.keychainService)
                )
            }
            throw ProviderFetchError.missingCredentials(
                "未找到 Claude Code 凭证（请运行 `claude` 登录，并保持钥匙串读取开启）"
            )
        }
    }

    private static func extractTokens(from json: [String: Any]) -> (accessToken: String, refreshToken: String?, expiresAtMs: Double?)? {
        let oauth = json["claudeAiOauth"] as? [String: Any]
        let candidate = (oauth?["accessToken"] as? String)
            ?? (oauth?["access_token"] as? String)
            ?? (json["accessToken"] as? String)
            ?? (json["access_token"] as? String)
        guard let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let refresh = ((oauth?["refreshToken"] as? String)
            ?? (oauth?["refresh_token"] as? String)
            ?? (json["refreshToken"] as? String)
            ?? (json["refresh_token"] as? String))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let expiresAt = (oauth?["expiresAt"] as? Double)
            ?? (oauth?["expiresAt"] as? Int).map(Double.init)
            ?? (json["expiresAt"] as? Double)
        return (trimmed, refresh, expiresAt)
    }

    private func persistRefreshedClaudeCredentials(backing: CredentialBacking, refreshed: OAuthRefreshResult, now: Date) {
        let newExpiresAtMs = refreshed.expiresInSeconds.map { Int64((now.timeIntervalSince1970 + $0) * 1000.0) }

        func mutateJSON(_ json: inout [String: Any]) {
            if var oauth = json["claudeAiOauth"] as? [String: Any] {
                oauth["accessToken"] = refreshed.accessToken
                if let newRefresh = refreshed.refreshToken, !newRefresh.isEmpty {
                    oauth["refreshToken"] = newRefresh
                }
                if let exp = newExpiresAtMs {
                    oauth["expiresAt"] = exp
                }
                json["claudeAiOauth"] = oauth
            } else {
                json["accessToken"] = refreshed.accessToken
                if let newRefresh = refreshed.refreshToken, !newRefresh.isEmpty {
                    json["refreshToken"] = newRefresh
                }
                if let exp = newExpiresAtMs {
                    json["expiresAt"] = exp
                }
            }
        }

        switch backing {
        case .manual:
            break
        case .file(let path):
            guard var json = try? CredentialLoader.readJSONObject(atPath: path) else { return }
            mutateJSON(&json)
            try? CredentialLoader.writeJSONObject(json, toPath: path)
        case .keychain(let service):
            guard let data = CredentialLoader.readGenericPassword(service: service),
                  var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return
            }
            mutateJSON(&json)
            if let updatedData = try? JSONSerialization.data(withJSONObject: json) {
                CredentialLoader.updateGenericPassword(service: service, data: updatedData)
            }
        }
    }

    // MARK: - Response Parsing

    private struct ClaudeOAuthUsageResponse: Decodable {
        let five_hour: UsageBucket?
        let seven_day: UsageBucket?
        let seven_day_opus: UsageBucket?
        let seven_day_sonnet: UsageBucket?
        let extra_usage: ExtraUsageBlock?
    }

    private struct ExtraUsageBlock: Decodable {
        let is_enabled: Bool?
        let monthly_limit: Double?
        let used_credits: Double?
        let utilization: Double?

        var hasAvailableBalance: Bool {
            guard is_enabled == true else { return false }
            if (utilization ?? 0) >= 100.0 {
                return false
            }
            if let monthlyLimit = monthly_limit, monthlyLimit > 0,
               let usedCredits = used_credits, usedCredits >= monthlyLimit {
                return false
            }
            return true
        }
    }

    private struct UsageBucket: Decodable {
        let utilization: Double?
        let used_percentage: Double?
        let resets_at: FlexibleDateValue?

        var effectiveUtilization: Double? {
            utilization ?? used_percentage
        }
    }

    private enum FlexibleDateValue: Decodable {
        case string(String)
        case number(Double)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let s = try? container.decode(String.self) {
                self = .string(s)
            } else if let n = try? container.decode(Double.self) {
                self = .number(n)
            } else {
                throw DecodingError.typeMismatch(
                    FlexibleDateValue.self,
                    DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Expected ISO string or epoch number")
                )
            }
        }

        var date: Date? {
            switch self {
            case .string(let s):
                return TimeFormatting.parseISO8601(s)
            case .number(let n):
                // Handle both seconds and milliseconds epoch timestamps.
                return Date(timeIntervalSince1970: n > 10_000_000_000 ? n / 1000.0 : n)
            }
        }
    }

    public static func parseUsageResponse(
        data: Data,
        now: Date = Date(),
        sourceDescription: String = "Claude Code"
    ) throws -> ProviderUsageSnapshot {
        let decoded: ClaudeOAuthUsageResponse
        do {
            decoded = try JSONDecoder().decode(ClaudeOAuthUsageResponse.self, from: data)
        } catch {
            throw ProviderFetchError.decodingError("无法解析 Claude 额度 JSON：\(error.localizedDescription)")
        }

        let fiveHour: QuotaWindow? = decoded.five_hour.flatMap { bucket in
            guard let util = bucket.effectiveUtilization else { return nil }
            return QuotaWindow(
                label: "5小时",
                remainingPercent: max(0, min(100, 100.0 - util)),
                windowDurationSeconds: 18_000,
                resetAt: bucket.resets_at?.date
            )
        }

        let sevenDay: QuotaWindow? = decoded.seven_day.flatMap { bucket in
            guard let util = bucket.effectiveUtilization else { return nil }
            return QuotaWindow(
                label: "周额度",
                remainingPercent: max(0, min(100, 100.0 - util)),
                windowDurationSeconds: 604_800,
                resetAt: bucket.resets_at?.date
            )
        }

        var details: [ModelQuotaDetail] = []
        if let sonnet = decoded.seven_day_sonnet, let util = sonnet.effectiveUtilization {
            details.append(ModelQuotaDetail(
                modelName: "Sonnet (7d)",
                remainingPercent: max(0, min(100, 100.0 - util)),
                resetAt: sonnet.resets_at?.date
            ))
        }
        if let opus = decoded.seven_day_opus, let util = opus.effectiveUtilization {
            details.append(ModelQuotaDetail(
                modelName: "Opus (7d)",
                remainingPercent: max(0, min(100, 100.0 - util)),
                resetAt: opus.resets_at?.date
            ))
        }

        let hasExtraUsageAvailable = decoded.extra_usage?.hasAvailableBalance == true

        return ProviderUsageSnapshot(
            provider: .claude,
            state: .connected,
            planName: "Pro / Max",
            fiveHourWindow: fiveHour,
            weeklyWindow: sevenDay,
            modelDetails: details,
            hasExtraUsageAvailable: hasExtraUsageAvailable,
            lastUpdated: now,
            sourceDescription: sourceDescription
        )
    }
}

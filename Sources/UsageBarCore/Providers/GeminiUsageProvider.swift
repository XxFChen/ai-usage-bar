import Foundation

public struct GeminiUsageProvider: UsageProviderClient {
    public static let keychainService = "gemini-cli-oauth"
    public static let defaultStatusLineSnapshotPath = "~/.config/usagebar/gemini-quota.json"

    public let providerID: AIProviderID = .gemini
    private let httpClient: any HTTPClient
    private let loadCodeAssistURL: URL
    private let retrieveQuotaURL: URL
    private let tokenURL: URL
    private let statusLineSnapshotPath: String
    private let agyBinaryCandidates: [String]

    public init(
        httpClient: any HTTPClient = URLSessionHTTPClient(),
        loadCodeAssistURL: URL = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist")!,
        retrieveQuotaURL: URL = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota")!,
        tokenURL: URL = URL(string: "https://oauth2.googleapis.com/token")!,
        statusLineSnapshotPath: String = GeminiUsageProvider.defaultStatusLineSnapshotPath,
        agyBinaryCandidates: [String] = [
            "~/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy"
        ]
    ) {
        self.httpClient = httpClient
        self.loadCodeAssistURL = loadCodeAssistURL
        self.retrieveQuotaURL = retrieveQuotaURL
        self.tokenURL = tokenURL
        self.statusLineSnapshotPath = statusLineSnapshotPath
        self.agyBinaryCandidates = agyBinaryCandidates
    }

    public static func locateAgyBinary(candidates: [String] = [
        "~/.local/bin/agy",
        "/opt/homebrew/bin/agy",
        "/usr/local/bin/agy"
    ]) -> String? {
        for raw in candidates {
            let expanded = CredentialLoader.expandPath(raw)
            if FileManager.default.isExecutableFile(atPath: expanded) {
                return expanded
            }
        }
        return nil
    }

    private struct ResolvedCreds {
        let accessToken: String
        let refreshToken: String?
        let clientID: String?
        let clientSecret: String?
        let expiryDateMs: Double?
        let projectID: String?
        let sourceDescription: String
        let credentialFilePath: String?
    }

    public func fetchUsage(config: ProviderConfiguration, now: Date = Date()) async throws -> ProviderUsageSnapshot {
        // 1. In localCLI mode, prefer live official Antigravity CLI (`/usage`) when installed and no explicit GCP project override is set.
        let explicitProject = config.extraIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if config.authMode == .localCLI && explicitProject.isEmpty {
            if let agyPath = Self.locateAgyBinary(candidates: agyBinaryCandidates) {
                if let agySnap = try? await fetchViaAntigravityCLI(binaryPath: agyPath, now: now) {
                    return agySnap
                }
            }
            let expandedBridge = CredentialLoader.expandPath(statusLineSnapshotPath)
            if FileManager.default.fileExists(atPath: expandedBridge),
               let data = try? Data(contentsOf: URL(fileURLWithPath: expandedBridge)),
               let snapshot = try? Self.parseAntigravityStatusLine(data: data, now: now) {
                return snapshot
            }
        }

        var creds = try resolveCredentials(config: config)

        // Proactively refresh Google OAuth token if expiry_date has passed and client_id is available.
        if let expiryMs = creds.expiryDateMs,
           expiryMs > 0,
           Date(timeIntervalSince1970: expiryMs / 1000.0) <= now.addingTimeInterval(120),
           let refreshToken = creds.refreshToken, !refreshToken.isEmpty,
           let clientID = creds.clientID, !clientID.isEmpty {
            if let refreshed = try? await OAuthTokenRefresher.refreshGoogleToken(
                refreshToken: refreshToken,
                clientID: clientID,
                clientSecret: creds.clientSecret,
                httpClient: httpClient,
                tokenURL: tokenURL
            ) {
                if let path = creds.credentialFilePath {
                    persistRefreshedGeminiFile(atPath: path, refreshed: refreshed, now: now)
                }
                creds = ResolvedCreds(
                    accessToken: refreshed.accessToken,
                    refreshToken: refreshed.refreshToken ?? creds.refreshToken,
                    clientID: creds.clientID,
                    clientSecret: creds.clientSecret,
                    expiryDateMs: refreshed.expiresInSeconds.map { (now.timeIntervalSince1970 + $0) * 1000.0 },
                    projectID: creds.projectID,
                    sourceDescription: creds.sourceDescription,
                    credentialFilePath: creds.credentialFilePath
                )
            }
        }

        let projectID: String?
        var clientDeprecatedReason: String?
        if let explicit = creds.projectID, !explicit.isEmpty {
            projectID = explicit
        } else {
            let discovery = await discoverProjectID(accessToken: creds.accessToken)
            projectID = discovery.projectID
            clientDeprecatedReason = discovery.ineligibleReason
        }

        let firstResult = try await performQuotaRequest(accessToken: creds.accessToken, projectID: projectID)
        if (200...299).contains(firstResult.response.statusCode) {
            return try Self.parseUsageResponse(
                data: firstResult.data,
                now: now,
                sourceDescription: creds.sourceDescription
            )
        }

        if firstResult.response.statusCode == 403 {
            let bodyText = String(data: firstResult.data, encoding: .utf8) ?? ""
            if clientDeprecatedReason != nil || bodyText.contains("SUBSCRIPTION_REQUIRED") || bodyText.contains("UNSUPPORTED_CLIENT") {
                throw ProviderFetchError.missingCredentials(
                    "Google 已停用旧版 gemini-cli 个人额度接口，请先登录 Antigravity CLI (`agy`) 或填写付费 GCP Project ID"
                )
            }
        }

        if firstResult.response.statusCode == 401,
           let refreshToken = creds.refreshToken, !refreshToken.isEmpty,
           let clientID = creds.clientID, !clientID.isEmpty {
            let refreshed = try await OAuthTokenRefresher.refreshGoogleToken(
                refreshToken: refreshToken,
                clientID: clientID,
                clientSecret: creds.clientSecret,
                httpClient: httpClient,
                tokenURL: tokenURL
            )
            if let path = creds.credentialFilePath {
                persistRefreshedGeminiFile(atPath: path, refreshed: refreshed, now: now)
            }
            let retryProject: String?
            if let projectID {
                retryProject = projectID
            } else {
                retryProject = await discoverProjectID(accessToken: refreshed.accessToken).projectID
            }
            let retryResult = try await performQuotaRequest(accessToken: refreshed.accessToken, projectID: retryProject)
            return try handleHTTPResult(retryResult, now: now, sourceDescription: creds.sourceDescription)
        }

        return try handleHTTPResult(firstResult, now: now, sourceDescription: creds.sourceDescription)
    }

    // MARK: - Official Antigravity CLI (`/usage`) Runner

    private func fetchViaAntigravityCLI(binaryPath: String, now: Date) async throws -> ProviderUsageSnapshot {
        let rawOutput: String = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("usagebar-agy-\(UUID().uuidString).txt")
                defer { try? FileManager.default.removeItem(at: tempURL) }

                let pythonScript = """
                import fcntl, os, pty, re, select, signal, struct, subprocess, sys, termios, time

                agy_bin = sys.argv[1]
                out_path = sys.argv[2]
                master, slave = pty.openpty()
                fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 120, 0, 0))
                env = os.environ.copy()
                env["TERM"] = "xterm-256color"
                proc = subprocess.Popen(
                    [agy_bin],
                    cwd=os.path.expanduser("~"),
                    stdin=slave,
                    stdout=slave,
                    stderr=slave,
                    env=env,
                    close_fds=True,
                    start_new_session=True,
                )
                os.close(slave)

                buf = bytearray()
                start = time.time()
                stage = 0
                stage1_time = 0.0
                got_quota = False
                try:
                    while time.time() - start < 15:
                        r, _, _ = select.select([master], [], [], 0.2)
                        if r:
                            try:
                                chunk = os.read(master, 8192)
                                if not chunk:
                                    break
                                buf.extend(chunk)
                            except OSError:
                                break
                        clean = re.sub(r"\\x1b\\[[0-9;?]*[ -/]*[@-~]", "", buf.decode("utf-8", errors="replace"))
                        clean = re.sub(r"\\x1b\\][^\\x07]*\\x07", "", clean)
                        elapsed = time.time() - start
                        if stage == 0 and ("for shortcuts" in clean or elapsed > 3.0):
                            os.write(master, b"\\x1b")
                            stage = 1
                            stage1_time = elapsed
                        elif stage == 1 and (elapsed - stage1_time) > 0.7:
                            os.write(master, b"/usage\\r")
                            stage = 2
                        if "GEMINI MODELS" in clean and "Five Hour Limit Remaining" in clean:
                            idx = clean.find("Five Hour Limit Remaining")
                            tail = clean[idx:]
                            if "%" in tail and ("Refreshes in" in tail or "Quota available" in tail):
                                got_quota = True
                                time.sleep(0.25)
                                break
                        if proc.poll() is not None:
                            break
                finally:
                    try:
                        os.write(master, b"\\x1b\\x04\\x04")
                    except OSError:
                        pass
                    time.sleep(0.15)
                    try:
                        os.killpg(proc.pid, signal.SIGTERM)
                    except OSError:
                        pass
                    try:
                        proc.wait(timeout=1.5)
                    except subprocess.TimeoutExpired:
                        try:
                            os.killpg(proc.pid, signal.SIGKILL)
                        except OSError:
                            pass
                        try:
                            proc.wait(timeout=1.0)
                        except Exception:
                            pass
                    try:
                        os.close(master)
                    except OSError:
                        pass

                out = re.sub(r"\\x1b\\[[0-9;?]*[ -/]*[@-~]", "", buf.decode("utf-8", errors="replace"))
                out = re.sub(r"\\x1b\\][^\\x07]*\\x07", "", out)
                with open(out_path, "w", encoding="utf-8") as f:
                    f.write(out)
                sys.exit(0 if got_quota else 2)
                """

                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
                process.arguments = ["-c", pythonScript, binaryPath, tempURL.path]
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice

                do {
                    try process.run()
                    let watchdog = DispatchWorkItem {
                        if process.isRunning {
                            process.terminate()
                        }
                    }
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 20, execute: watchdog)
                    process.waitUntilExit()
                    watchdog.cancel()

                    let text = (try? String(contentsOf: tempURL, encoding: .utf8)) ?? ""
                    if process.terminationStatus == 0 && !text.isEmpty {
                        continuation.resume(returning: text)
                    } else {
                        continuation.resume(throwing: ProviderFetchError.missingCredentials("尚未在 Antigravity CLI 中登录 Gemini"))
                    }
                } catch {
                    continuation.resume(throwing: ProviderFetchError.networkError(error.localizedDescription))
                }
            }
        }

        return try Self.parseAgyUsageOutput(rawOutput, now: now)
    }

    public static func parseAgyUsageOutput(_ rawText: String, now: Date = Date()) throws -> ProviderUsageSnapshot {
        // Normalize carriage returns and split into trimmed lines.
        let normalized = rawText.replacingOccurrences(of: "\r", with: "\n")
        let allLines = normalized.components(separatedBy: .newlines).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Extract plan tier if shown in header e.g. "(Google AI Ultra)" or "(Google AI Pro)".
        var planName: String?
        let planPattern = #"\((Google AI [A-Za-z0-9 +]+|Pro|Ultra|Free)\)"#
        if let regex = try? NSRegularExpression(pattern: planPattern),
           let match = regex.firstMatch(in: normalized, range: NSRange(normalized.startIndex..., in: normalized)),
           match.numberOfRanges > 1,
           let range = Range(match.range(at: 1), in: normalized) {
            planName = String(normalized[range])
        }

        // Isolate the "GEMINI MODELS" section up to the next model group (e.g. "CLAUDE AND GPT MODELS").
        guard let geminiHeaderIndex = allLines.firstIndex(where: { $0.uppercased().contains("GEMINI MODELS") }) else {
            throw ProviderFetchError.decodingError("未在 Antigravity `/usage` 输出中找到 GEMINI MODELS 分组")
        }

        var sectionLines: [String] = []
        for idx in (geminiHeaderIndex + 1)..<allLines.count {
            let line = allLines[idx]
            let upper = line.uppercased()
            if upper.contains("CLAUDE AND GPT MODELS") || upper.contains("CLAUDE MODELS") || upper.contains("GPT MODELS") || upper.contains("OPENAI MODELS") {
                break
            }
            sectionLines.append(line)
        }

        let weeklyWindow = extractAgyWindow(
            heading: "Weekly Limit Remaining",
            label: "周额度",
            durationSeconds: 604_800,
            from: sectionLines,
            now: now
        )
        let fiveHourWindow = extractAgyWindow(
            heading: "Five Hour Limit Remaining",
            label: "5小时",
            durationSeconds: 18_000,
            from: sectionLines,
            now: now
        )

        guard weeklyWindow != nil || fiveHourWindow != nil else {
            throw ProviderFetchError.decodingError("未能从 Antigravity `/usage` 输出解析出 Gemini 额度百分比")
        }

        return ProviderUsageSnapshot(
            provider: .gemini,
            state: .connected,
            planName: planName ?? "Antigravity",
            fiveHourWindow: fiveHourWindow,
            weeklyWindow: weeklyWindow,
            modelDetails: [],
            lastUpdated: now,
            sourceDescription: "Antigravity CLI"
        )
    }

    private static func extractAgyWindow(
        heading: String,
        label: String,
        durationSeconds: TimeInterval,
        from lines: [String],
        now: Date
    ) -> QuotaWindow? {
        guard let startIndex = lines.firstIndex(where: { $0.localizedCaseInsensitiveContains(heading) }) else {
            return nil
        }

        let percentRegex = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s*%"#)
        var remaining: Double?
        var resetAt: Date?

        let upperBound = min(lines.count, startIndex + 7)
        for idx in (startIndex + 1)..<upperBound {
            let line = lines[idx]
            if line.localizedCaseInsensitiveContains("Limit Remaining") {
                break
            }
            if remaining == nil,
               let regex = percentRegex,
               let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               match.numberOfRanges > 1,
               let range = Range(match.range(at: 1), in: line),
               let value = Double(line[range]) {
                remaining = value
            }
            if resetAt == nil, line.localizedCaseInsensitiveContains("Refreshes in") {
                if let interval = parseRelativeDuration(line) {
                    resetAt = now.addingTimeInterval(interval)
                }
            }
        }

        guard let remaining else { return nil }
        return QuotaWindow(
            label: label,
            remainingPercent: remaining,
            windowDurationSeconds: durationSeconds,
            resetAt: resetAt
        )
    }

    public static func parseRelativeDuration(_ text: String) -> TimeInterval? {
        let pattern = #"(\d+)\s*([dhms])"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard !matches.isEmpty else { return nil }

        var totalSeconds: TimeInterval = 0
        for match in matches {
            guard match.numberOfRanges >= 3,
                  let numRange = Range(match.range(at: 1), in: text),
                  let unitRange = Range(match.range(at: 2), in: text),
                  let value = Double(text[numRange]) else { continue }
            switch text[unitRange].lowercased() {
            case "d": totalSeconds += value * 86_400
            case "h": totalSeconds += value * 3_600
            case "m": totalSeconds += value * 60
            case "s": totalSeconds += value
            default: break
            }
        }
        return totalSeconds > 0 ? totalSeconds : nil
    }

    // MARK: - Cloud Code Assist (Enterprise / Paid GCP)

    private func performQuotaRequest(
        accessToken: String,
        projectID: String?
    ) async throws -> (data: Data, response: HTTPURLResponse) {
        var request = URLRequest(url: retrieveQuotaURL)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let bodyDict: [String: Any] = projectID.map { ["project": $0] } ?? [:]
        request.httpBody = try? JSONSerialization.data(withJSONObject: bodyDict)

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
        let trimmedProject = config.extraIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let project = trimmedProject.isEmpty ? nil : trimmedProject

        switch config.authMode {
        case .disabled:
            throw ProviderFetchError.disabled
        case .webLogin:
            throw ProviderFetchError.missingCredentials("Gemini 请点击「立即登录 Gemini」使用 Antigravity CLI 或手动 Token")
        case .manualToken:
            let token = config.manualAccessToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else {
                throw ProviderFetchError.missingCredentials("请先在设置中填写 Gemini OAuth Access Token")
            }
            return ResolvedCreds(
                accessToken: token,
                refreshToken: nil,
                clientID: nil,
                clientSecret: nil,
                expiryDateMs: nil,
                projectID: project,
                sourceDescription: "手动 Token",
                credentialFilePath: nil
            )
        case .localCLI:
            if let json = try? CredentialLoader.readJSONObject(atPath: config.credentialFilePath),
               let parsed = Self.extractTokens(from: json) {
                return ResolvedCreds(
                    accessToken: parsed.accessToken,
                    refreshToken: parsed.refreshToken,
                    clientID: parsed.clientID,
                    clientSecret: parsed.clientSecret,
                    expiryDateMs: parsed.expiryDateMs,
                    projectID: project,
                    sourceDescription: "Gemini CLI",
                    credentialFilePath: config.credentialFilePath
                )
            }
            if config.allowKeychainFallback,
               let keychainData = CredentialLoader.readGenericPassword(service: Self.keychainService),
               let json = try? JSONSerialization.jsonObject(with: keychainData) as? [String: Any],
               let parsed = Self.extractTokens(from: json) {
                return ResolvedCreds(
                    accessToken: parsed.accessToken,
                    refreshToken: parsed.refreshToken,
                    clientID: parsed.clientID,
                    clientSecret: parsed.clientSecret,
                    expiryDateMs: parsed.expiryDateMs,
                    projectID: project,
                    sourceDescription: "Gemini 钥匙串",
                    credentialFilePath: nil
                )
            }
            throw ProviderFetchError.missingCredentials(
                "未找到 Gemini 额度源（请点击「立即登录 Gemini」完成 Antigravity CLI 登录）"
            )
        }
    }

    private static func extractTokens(from json: [String: Any]) -> (
        accessToken: String,
        refreshToken: String?,
        clientID: String?,
        clientSecret: String?,
        expiryDateMs: Double?
    )? {
        let tokenBlock = (json["token"] as? [String: Any]) ?? json
        let candidate = (tokenBlock["access_token"] as? String)
            ?? (tokenBlock["accessToken"] as? String)
        guard let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let refresh = ((tokenBlock["refresh_token"] as? String) ?? (tokenBlock["refreshToken"] as? String))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let clientID = (tokenBlock["client_id"] as? String) ?? (json["client_id"] as? String)
        let clientSecret = (tokenBlock["client_secret"] as? String) ?? (json["client_secret"] as? String)
        let expiry = (tokenBlock["expiry_date"] as? Double)
            ?? (tokenBlock["expiry_date"] as? Int).map(Double.init)
            ?? (tokenBlock["expiresAt"] as? Double)
        return (trimmed, refresh, clientID, clientSecret, expiry)
    }

    private func persistRefreshedGeminiFile(atPath rawPath: String, refreshed: OAuthRefreshResult, now: Date) {
        guard var json = try? CredentialLoader.readJSONObject(atPath: rawPath) else { return }
        json["access_token"] = refreshed.accessToken
        if let newRefresh = refreshed.refreshToken, !newRefresh.isEmpty {
            json["refresh_token"] = newRefresh
        }
        if let expiresIn = refreshed.expiresInSeconds {
            json["expiry_date"] = Int64((now.timeIntervalSince1970 + expiresIn) * 1000.0)
        }
        try? CredentialLoader.writeJSONObject(json, toPath: rawPath)
    }

    private func discoverProjectID(accessToken: String) async -> (projectID: String?, ineligibleReason: String?) {
        var request = URLRequest(url: loadCodeAssistURL)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "metadata": [
                "ideType": "IDE_UNSPECIFIED",
                "platform": "PLATFORM_UNSPECIFIED",
                "pluginType": "GEMINI"
            ]
        ])

        guard let (data, response) = try? await httpClient.data(for: request),
              (200...299).contains(response.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, nil)
        }

        var reason: String?
        if let ineligible = json["ineligibleTiers"] as? [[String: Any]],
           let first = ineligible.first,
           let code = first["reasonCode"] as? String {
            reason = code
        }

        if let project = json["cloudaicompanionProject"] as? String, !project.isEmpty {
            return (project, reason)
        }
        if let projectObj = json["cloudaicompanionProject"] as? [String: Any],
           let id = projectObj["id"] as? String, !id.isEmpty {
            return (id, reason)
        }
        return (nil, reason)
    }

    // MARK: - Antigravity Official statusLine Snapshot Parsing

    private struct AntigravityStatusLineSnapshot: Decodable {
        let plan_tier: String?
        let updated_at_epoch: Double?
        let quota: [String: AntigravityQuotaEntry]?
    }

    private struct AntigravityQuotaEntry: Decodable {
        let remaining_fraction: Double?
        let reset_time: String?
        let reset_in_seconds: Double?
        let disabled: Bool?
    }

    public static func parseAntigravityStatusLine(
        data: Data,
        now: Date = Date()
    ) throws -> ProviderUsageSnapshot {
        let decoded = try JSONDecoder().decode(AntigravityStatusLineSnapshot.self, from: data)
        guard let quota = decoded.quota, !quota.isEmpty else {
            throw ProviderFetchError.decodingError("Antigravity 状态栏快照中不含 quota 数据")
        }

        let updatedDate = decoded.updated_at_epoch.map { Date(timeIntervalSince1970: $0) } ?? now
        var shortCandidates: [(name: String, remaining: Double, resetAt: Date?, horizon: TimeInterval)] = []
        var weeklyCandidates: [(name: String, remaining: Double, resetAt: Date?, horizon: TimeInterval)] = []
        var details: [ModelQuotaDetail] = []

        for (bucketID, entry) in quota {
            if entry.disabled == true { continue }
            guard let fraction = entry.remaining_fraction else { continue }
            let lower = bucketID.lowercased()
            let isGeminiBucket = lower.contains("gemini") || (!lower.contains("claude") && !lower.contains("gpt"))
            guard isGeminiBucket else { continue }

            let remaining = max(0, min(100, fraction * 100.0))
            let resetAt: Date? = TimeFormatting.parseISO8601(entry.reset_time)
                ?? entry.reset_in_seconds.map { updatedDate.addingTimeInterval($0) }
            let horizon = resetAt.map { $0.timeIntervalSince(now) } ?? entry.reset_in_seconds ?? 18_000

            let prettyName = prettifyModelName(bucketID)
            details.append(ModelQuotaDetail(modelName: prettyName, remainingPercent: remaining, resetAt: resetAt))

            let isWeekly = lower.contains("week") || lower.contains("7d") || horizon > 90_000
            if isWeekly {
                weeklyCandidates.append((prettyName, remaining, resetAt, horizon))
            } else {
                shortCandidates.append((prettyName, remaining, resetAt, horizon))
            }
        }

        guard !shortCandidates.isEmpty || !weeklyCandidates.isEmpty else {
            throw ProviderFetchError.decodingError("未在快照中找到 Gemini 配额分组")
        }

        let shortWindow = shortCandidates.min(by: { $0.remaining < $1.remaining }).map { c in
            QuotaWindow(
                label: c.horizon <= 21_600 ? "5小时" : "24小时",
                remainingPercent: c.remaining,
                windowDurationSeconds: c.horizon <= 21_600 ? 18_000 : 86_400,
                resetAt: c.resetAt
            )
        }

        let weeklyWindow = weeklyCandidates.min(by: { $0.remaining < $1.remaining }).map { c in
            QuotaWindow(
                label: "周额度",
                remainingPercent: c.remaining,
                windowDurationSeconds: 604_800,
                resetAt: c.resetAt
            )
        }

        return ProviderUsageSnapshot(
            provider: .gemini,
            state: .connected,
            planName: decoded.plan_tier ?? "Antigravity",
            fiveHourWindow: shortWindow,
            weeklyWindow: weeklyWindow,
            modelDetails: Array(details.sorted { $0.remainingPercent < $1.remainingPercent }.prefix(4)),
            lastUpdated: updatedDate,
            sourceDescription: "Antigravity CLI"
        )
    }

    // MARK: - Cloud Code Assist Response Parsing

    private struct RetrieveUserQuotaResponse: Decodable {
        let buckets: [QuotaBucket]?
    }

    private struct QuotaBucket: Decodable {
        let modelId: String?
        let remainingFraction: Double?
        let resetTime: String?
        let tokenType: String?
    }

    public static func parseUsageResponse(
        data: Data,
        now: Date = Date(),
        sourceDescription: String = "Gemini CLI"
    ) throws -> ProviderUsageSnapshot {
        let decoded: RetrieveUserQuotaResponse
        do {
            decoded = try JSONDecoder().decode(RetrieveUserQuotaResponse.self, from: data)
        } catch {
            throw ProviderFetchError.decodingError("无法解析 Gemini 额度 JSON：\(error.localizedDescription)")
        }

        let buckets = decoded.buckets ?? []
        var perModelBest: [String: (remaining: Double, resetAt: Date?)] = [:]
        var shortTermCandidates: [(remaining: Double, resetAt: Date?, horizon: TimeInterval)] = []
        var longTermCandidates: [(remaining: Double, resetAt: Date?, horizon: TimeInterval)] = []

        for bucket in buckets {
            guard let fraction = bucket.remainingFraction else { continue }
            let remaining = max(0, min(100, fraction * 100.0))
            let resetAt = TimeFormatting.parseISO8601(bucket.resetTime)
            let modelName = prettifyModelName(bucket.modelId ?? "Gemini")

            if let existing = perModelBest[modelName] {
                if remaining < existing.remaining {
                    perModelBest[modelName] = (remaining, resetAt ?? existing.resetAt)
                }
            } else {
                perModelBest[modelName] = (remaining, resetAt)
            }

            let horizon = resetAt.map { $0.timeIntervalSince(now) } ?? 18_000
            if horizon > 90_000 {
                longTermCandidates.append((remaining, resetAt, horizon))
            } else {
                shortTermCandidates.append((remaining, resetAt, horizon))
            }
        }

        let shortWindow: QuotaWindow? = shortTermCandidates
            .min(by: { $0.remaining < $1.remaining })
            .map { candidate in
                let isFiveHour = candidate.horizon <= 21_600
                return QuotaWindow(
                    label: isFiveHour ? "5小时" : "24小时",
                    remainingPercent: candidate.remaining,
                    windowDurationSeconds: isFiveHour ? 18_000 : 86_400,
                    resetAt: candidate.resetAt
                )
            }

        let weeklyWindow: QuotaWindow? = longTermCandidates
            .min(by: { $0.remaining < $1.remaining })
            .map { candidate in
                QuotaWindow(
                    label: "周额度",
                    remainingPercent: candidate.remaining,
                    windowDurationSeconds: 604_800,
                    resetAt: candidate.resetAt
                )
            }

        let details = perModelBest
            .map { ModelQuotaDetail(modelName: $0.key, remainingPercent: $0.value.remaining, resetAt: $0.value.resetAt) }
            .sorted { $0.remainingPercent < $1.remainingPercent }

        return ProviderUsageSnapshot(
            provider: .gemini,
            state: .connected,
            planName: "Code Assist",
            fiveHourWindow: shortWindow,
            weeklyWindow: weeklyWindow,
            modelDetails: Array(details.prefix(4)),
            lastUpdated: now,
            sourceDescription: sourceDescription
        )
    }

    private static func prettifyModelName(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "gemini-", with: "Gemini ")
            .replacingOccurrences(of: "-", with: " ")
            .split(separator: " ")
            .map { part in
                let s = String(part)
                if s.lowercased() == "pro" { return "Pro" }
                if s.lowercased() == "flash" { return "Flash" }
                if s.lowercased() == "gemini" { return "Gemini" }
                if s.lowercased() == "weekly" { return "周额度" }
                return s
            }
            .joined(separator: " ")
    }
}

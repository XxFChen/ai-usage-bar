import Foundation
import UsageBarCore

struct MockHTTPClient: HTTPClient {
    let handler: @Sendable (URLRequest) throws -> (Data, Int, [String: String])

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, status, headers) = try handler(request)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
        return (data, response)
    }
}

struct AssertionFailure: Error, CustomStringConvertible {
    let description: String
}

func assertEqual<T: Equatable>(_ actual: T, _ expected: T, _ label: String) throws {
    if actual != expected {
        throw AssertionFailure(description: "FAIL [\(label)]: expected \(expected), got \(actual)")
    }
}

func assertTrue(_ condition: Bool, _ label: String) throws {
    if !condition {
        throw AssertionFailure(description: "FAIL [\(label)]")
    }
}

@main
struct SelfTestRunner {
    static func main() async {
        if CommandLine.arguments.contains("--live") {
            await runLiveProbe()
            return
        }

        do {
            try testChatGPTParsing()
            try testChatGPTWeeklyOnly()
            try testClaudeParsing()
            try testGeminiParsing()
            try testAntigravityStatusLineParsing()
            try testAgyUsageTextParsing()
            try await testClaudeHeadersAndRateLimit()
            try await testGeminiProjectDiscoveryAndQuota()
            try await testCodexAutoRefreshOn401()
            try testTimeFormatting()
            try await testUsageServiceDemoMode()
            try testClaudeWeeklyExhaustedWithFullFiveHour()
            try testClaudeWeeklyExhaustedWithExtraUsage()
            try testChatGPTLimitReachedAndStringBalance()
            try testEffectiveRemainingUsesMinimumWhenHealthy()
            try testMenuBarStylePreferencesBackwardCompat()
            print("ALL 16 SELF-TESTS PASSED")
        } catch {
            fputs("\(error)\n", stderr)
            exit(1)
        }
    }

    static func runLiveProbe() async {
        let now = Date()
        let service = UsageService()
        let prefs = AppPreferences(useDemoData: false)
        let results = await service.fetchAll(preferences: prefs, now: now)

        for id in AIProviderID.allCases {
            guard let snap = results[id] else { continue }
            print("=== \(id.displayName) ===")
            print("  state: \(snap.state)")
            if let plan = snap.planName { print("  plan: \(plan)") }
            if let src = snap.sourceDescription { print("  source: \(src)") }
            if let five = snap.fiveHourWindow {
                print("  short(\(five.label)): remaining \(TimeFormatting.formatPercent(five.remainingPercent)), resets \(TimeFormatting.formatResetDateTime(five.resetAt, now: now)) (\(TimeFormatting.formatCountdown(until: five.resetAt, now: now)))")
            } else {
                print("  short: none")
            }
            if let week = snap.weeklyWindow {
                print("  weekly(\(week.label)): remaining \(TimeFormatting.formatPercent(week.remainingPercent)), resets \(TimeFormatting.formatResetDateTime(week.resetAt, now: now)) (\(TimeFormatting.formatCountdown(until: week.resetAt, now: now)))")
            } else {
                print("  weekly: none")
            }
            if !snap.modelDetails.isEmpty {
                let models = snap.modelDetails.map { "\($0.modelName)=\(TimeFormatting.formatPercent($0.remainingPercent))" }.joined(separator: ", ")
                print("  models: \(models)")
            }
        }
    }

    static func testChatGPTParsing() throws {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        let json = """
        {
          "plan_type": "plus",
          "rate_limit": {
            "allowed": true,
            "limit_reached": false,
            "primary_window": {
              "used_percent": 22.0,
              "limit_window_seconds": 18000,
              "reset_after_seconds": 7200,
              "reset_at": 1780007200
            },
            "secondary_window": {
              "used_percent": 36.5,
              "limit_window_seconds": 604800,
              "reset_after_seconds": 345600,
              "reset_at": 1780345600
            }
          }
        }
        """
        let snapshot = try ChatGPTUsageProvider.parseUsageResponse(data: Data(json.utf8), now: now)
        try assertEqual(snapshot.provider, .chatgpt, "chatgpt.provider")
        try assertEqual(snapshot.planName, "Plus", "chatgpt.plan")
        try assertEqual(snapshot.fiveHourWindow?.remainingPercent, 78.0, "chatgpt.5h")
        try assertEqual(snapshot.weeklyWindow?.remainingPercent, 63.5, "chatgpt.7d")
        try assertEqual(snapshot.fiveHourWindow?.resetAt, Date(timeIntervalSince1970: 1_780_007_200), "chatgpt.5h.reset")
        print("PASS: ChatGPT 5h & 7d parsing")
    }

    static func testChatGPTWeeklyOnly() throws {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        let json = """
        {
          "plan_type": "team",
          "rate_limit": {
            "primary_window": {
              "used_percent": 9,
              "limit_window_seconds": 604800,
              "reset_after_seconds": 584279,
              "reset_at": 1780584279
            },
            "secondary_window": null
          }
        }
        """
        let snapshot = try ChatGPTUsageProvider.parseUsageResponse(data: Data(json.utf8), now: now)
        try assertTrue(snapshot.fiveHourWindow == nil, "chatgpt.team.no5h")
        try assertEqual(snapshot.weeklyWindow?.remainingPercent, 91.0, "chatgpt.team.7d")
        print("PASS: ChatGPT weekly-only plan parsing")
    }

    static func testClaudeParsing() throws {
        let json = """
        {
          "five_hour": {
            "utilization": 33.0,
            "resets_at": "2026-12-04T18:30:00.528743+00:00"
          },
          "seven_day": {
            "utilization": 13.0,
            "resets_at": "2026-12-10T01:00:00.951713+00:00"
          },
          "seven_day_opus": null,
          "seven_day_sonnet": {
            "utilization": 19.0,
            "resets_at": "2026-12-09T03:00:00Z"
          }
        }
        """
        let snapshot = try ClaudeUsageProvider.parseUsageResponse(data: Data(json.utf8))
        try assertEqual(snapshot.fiveHourWindow?.remainingPercent, 67.0, "claude.5h")
        try assertEqual(snapshot.weeklyWindow?.remainingPercent, 87.0, "claude.7d")
        try assertEqual(snapshot.modelDetails.count, 1, "claude.models.count")
        try assertEqual(snapshot.modelDetails.first?.remainingPercent, 81.0, "claude.sonnet")
        print("PASS: Claude 5h, 7d & model breakdown parsing")
    }

    static func testGeminiParsing() throws {
        guard let now = TimeFormatting.parseISO8601("2026-12-04T10:00:00Z") else {
            throw AssertionFailure(description: "ISO8601 parse failed")
        }
        let json = """
        {
          "buckets": [
            {
              "modelId": "gemini-2.5-pro",
              "remainingFraction": 0.45,
              "resetTime": "2026-12-04T13:30:00Z"
            },
            {
              "modelId": "gemini-2.5-flash",
              "remainingFraction": 0.92,
              "resetTime": "2026-12-04T14:00:00Z"
            },
            {
              "modelId": "gemini-2.5-pro",
              "remainingFraction": 0.72,
              "resetTime": "2026-12-09T10:00:00Z"
            }
          ]
        }
        """
        let snapshot = try GeminiUsageProvider.parseUsageResponse(data: Data(json.utf8), now: now)
        try assertEqual(snapshot.fiveHourWindow?.label, "5小时", "gemini.5h.label")
        try assertEqual(snapshot.fiveHourWindow?.remainingPercent, 45.0, "gemini.5h.remaining")
        try assertEqual(snapshot.weeklyWindow?.label, "周额度", "gemini.7d.label")
        try assertEqual(snapshot.weeklyWindow?.remainingPercent, 72.0, "gemini.7d.remaining")
        try assertEqual(snapshot.modelDetails.count, 2, "gemini.models.count")
        print("PASS: Gemini bucket classification & model aggregation")
    }

    static func testAntigravityStatusLineParsing() throws {
        let now = TimeFormatting.parseISO8601("2026-12-04T10:00:00Z")!
        let json = """
        {
          "source": "antigravity-statusline",
          "plan_tier": "Pro",
          "updated_at_epoch": 1796378400,
          "quota": {
            "gemini-5h": {
              "remaining_fraction": 0.84,
              "reset_time": "2026-12-04T14:20:00Z",
              "reset_in_seconds": 15600
            },
            "gemini-weekly": {
              "remaining_fraction": 0.9378,
              "reset_time": "2026-12-10T07:50:32Z",
              "reset_in_seconds": 510632
            },
            "claude-weekly": {
              "remaining_fraction": 0.50,
              "reset_time": "2026-12-10T07:50:32Z"
            }
          }
        }
        """
        let snap = try GeminiUsageProvider.parseAntigravityStatusLine(data: Data(json.utf8), now: now)
        try assertEqual(snap.planName, "Pro", "agy.plan")
        try assertEqual(snap.fiveHourWindow?.remainingPercent, 84.0, "agy.5h")
        try assertTrue(abs((snap.weeklyWindow?.remainingPercent ?? 0) - 93.78) < 0.01, "agy.weekly")
        try assertEqual(snap.modelDetails.count, 2, "agy.geminiOnly")
        print("PASS: Antigravity official statusLine quota parsing")
    }

    static func testAgyUsageTextParsing() throws {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        let sample = """
        Gemini 4 Neon · high (Google AI Ultra)
        └ Models & Quota
          Account: user@example.com

        GEMINI MODELS
          Models within this group: Gemini 4 Neon, Gemini 4 Carbon

          Weekly Limit Remaining
            [██████████████████████████████░░░░░░░░░░░░░░░░░░░░] 60.91%
            Refreshes in 3d 22h 9m

          Five Hour Limit Remaining
            [██████████████████████████████████████████████░░░░] 91.41%
            Refreshes in 8m

        CLAUDE AND GPT MODELS
          Weekly Limit Remaining
            [██████████████████████████████████████████████████] 100.00%
            Quota available
        """
        let snap = try GeminiUsageProvider.parseAgyUsageOutput(sample, now: now)
        try assertEqual(snap.planName, "Google AI Ultra", "agy.tui.plan")
        try assertEqual(snap.weeklyWindow?.remainingPercent, 60.91, "agy.tui.weekly")
        try assertEqual(snap.fiveHourWindow?.remainingPercent, 91.41, "agy.tui.5h")
        let expected5hReset = now.addingTimeInterval(8 * 60)
        let expectedWeeklyReset = now.addingTimeInterval(3 * 86_400 + 22 * 3_600 + 9 * 60)
        try assertEqual(snap.fiveHourWindow?.resetAt, expected5hReset, "agy.tui.5h.reset")
        try assertEqual(snap.weeklyWindow?.resetAt, expectedWeeklyReset, "agy.tui.weekly.reset")
        print("PASS: Antigravity CLI /usage TUI quota parsing")
    }

    static func testClaudeHeadersAndRateLimit() async throws {
        let mock = MockHTTPClient { request in
            try assertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token", "claude.auth")
            try assertEqual(request.value(forHTTPHeaderField: "anthropic-beta"), "oauth-2025-04-20", "claude.beta")
            try assertTrue(request.value(forHTTPHeaderField: "User-Agent")?.contains("claude-code") == true, "claude.ua")
            return (Data(), 429, ["Retry-After": "120"])
        }
        let provider = ClaudeUsageProvider(httpClient: mock)
        let config = ProviderConfiguration(provider: .claude, authMode: .manualToken, manualAccessToken: "test-token")
        do {
            _ = try await provider.fetchUsage(config: config)
            throw AssertionFailure(description: "Expected 429 error")
        } catch let err as ProviderFetchError {
            try assertEqual(err, .rateLimited(retryAfterSeconds: 120), "claude.429")
        }
        print("PASS: Claude OAuth headers & 429 handling")
    }

    static func testGeminiProjectDiscoveryAndQuota() async throws {
        let now = TimeFormatting.parseISO8601("2026-12-04T10:00:00Z")!
        let mock = MockHTTPClient { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("loadCodeAssist") {
                return (Data(#"{"cloudaicompanionProject":"demo-gcp-proj"}"#.utf8), 200, [:])
            }
            if url.contains("retrieveUserQuota") {
                let bodyText = request.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                try assertTrue(bodyText.contains("demo-gcp-proj"), "gemini.project.body")
                let resp = #"{"buckets":[{"modelId":"gemini-2.5-pro","remainingFraction":0.8,"resetTime":"2026-12-04T14:00:00Z"}]}"#
                return (Data(resp.utf8), 200, [:])
            }
            throw AssertionFailure(description: "Unexpected URL \(url)")
        }
        let provider = GeminiUsageProvider(httpClient: mock)
        let config = ProviderConfiguration(provider: .gemini, authMode: .manualToken, manualAccessToken: "gem-token")
        let snapshot = try await provider.fetchUsage(config: config, now: now)
        try assertEqual(snapshot.fiveHourWindow?.remainingPercent, 80.0, "gemini.live.remaining")
        print("PASS: Gemini project discovery & quota fetch")
    }

    static func testCodexAutoRefreshOn401() async throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("usagebar-codex-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let initialJSON = """
        {
          "tokens": {
            "access_token": "expired-token",
            "refresh_token": "old-refresh",
            "account_id": "acct-123"
          }
        }
        """
        try Data(initialJSON.utf8).write(to: tempURL)

        let mock = MockHTTPClient { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("oauth/token") {
                return (Data(#"{"access_token":"fresh-token","refresh_token":"rotated-refresh"}"#.utf8), 200, [:])
            }
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer expired-token" {
                return (Data(), 401, [:])
            }
            try assertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fresh-token", "codex.refreshed.auth")
            let usage = #"{"plan_type":"pro","rate_limit":{"primary_window":{"used_percent":15,"limit_window_seconds":18000,"reset_after_seconds":3600}}}"#
            return (Data(usage.utf8), 200, [:])
        }

        let provider = ChatGPTUsageProvider(httpClient: mock)
        let config = ProviderConfiguration(
            provider: .chatgpt,
            authMode: .localCLI,
            credentialFilePath: tempURL.path
        )
        let snap = try await provider.fetchUsage(config: config)
        try assertEqual(snap.fiveHourWindow?.remainingPercent, 85.0, "codex.refresh.remaining")

        let persisted = try CredentialLoader.readJSONObject(atPath: tempURL.path)
        let persistedTokens = persisted["tokens"] as? [String: Any]
        try assertEqual(persistedTokens?["access_token"] as? String, "fresh-token", "codex.persisted.access")
        try assertEqual(persistedTokens?["refresh_token"] as? String, "rotated-refresh", "codex.persisted.refresh")
        print("PASS: Codex auto-refresh on 401 & atomic token rotation persistence")
    }

    static func testTimeFormatting() throws {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        try assertEqual(TimeFormatting.formatCountdown(until: now.addingTimeInterval(2 * 3_600 + 15 * 60), now: now, language: .zhHans), "2小时15分后", "fmt.hm.zh")
        try assertEqual(TimeFormatting.formatCountdown(until: now.addingTimeInterval(2 * 3_600 + 15 * 60), now: now, language: .en), "in 2h 15m", "fmt.hm.en")
        try assertEqual(TimeFormatting.formatCountdown(until: now.addingTimeInterval(3 * 86_400 + 4 * 3_600), now: now, language: .zhHans), "3天4小时后", "fmt.dh.zh")
        try assertEqual(TimeFormatting.formatCountdown(until: now.addingTimeInterval(3 * 86_400 + 4 * 3_600), now: now, language: .en), "in 3d 4h", "fmt.dh.en")
        try assertEqual(TimeFormatting.formatShortCountdown(until: now.addingTimeInterval(45 * 60), now: now), "45m", "fmt.short")
        try assertEqual(TimeFormatting.formatCountdown(until: now.addingTimeInterval(-10), now: now, language: .zhHans), "即将重置", "fmt.past.zh")
        try assertEqual(TimeFormatting.formatCountdown(until: now.addingTimeInterval(-10), now: now, language: .en), "Resetting", "fmt.past.en")
        print("PASS: Bilingual countdown & reset time formatting")
    }

    static func testUsageServiceDemoMode() async throws {
        let service = UsageService()
        let snapshots = await service.fetchAll(preferences: AppPreferences(useDemoData: true))
        try assertEqual(snapshots.count, 3, "demo.count")
        try assertEqual(snapshots[.chatgpt]?.state, .demo, "demo.chatgpt")
        try assertTrue(snapshots[.claude]?.fiveHourWindow != nil, "demo.claude.5h")
        try assertTrue(snapshots[.gemini]?.weeklyWindow != nil, "demo.gemini.7d")
        print("PASS: UsageService demo mode")
    }

    static func testClaudeWeeklyExhaustedWithFullFiveHour() throws {
        let json = """
        {
          "five_hour": {
            "utilization": 0.0,
            "resets_at": "2026-12-07T12:00:00Z"
          },
          "seven_day": {
            "utilization": 100.0,
            "resets_at": "2026-12-10T01:00:00Z"
          },
          "extra_usage": {
            "is_enabled": false,
            "monthly_limit": null,
            "used_credits": null,
            "utilization": null
          }
        }
        """
        let snap = try ClaudeUsageProvider.parseUsageResponse(data: Data(json.utf8))
        try assertEqual(snap.fiveHourWindow?.remainingPercent, 100.0, "claude.blocked.5h")
        try assertEqual(snap.weeklyWindow?.remainingPercent, 0.0, "claude.blocked.7d")
        try assertTrue(snap.isBlockedByWeekly, "claude.blocked.byWeekly")
        try assertTrue(snap.isFiveHourCappedByWeekly, "claude.blocked.5hCapped")
        try assertTrue(snap.isEffectivelyBlocked, "claude.blocked.effective")
        try assertEqual(snap.effectiveRemainingPercent, 0.0, "claude.blocked.effectivePct")
        try assertEqual(snap.overallHealth, .critical, "claude.blocked.health")
        print("PASS: Claude weekly exhausted blocks full 5h window")
    }

    static func testClaudeWeeklyExhaustedWithExtraUsage() throws {
        let json = """
        {
          "five_hour": {
            "utilization": 0.0,
            "resets_at": "2026-12-07T12:00:00Z"
          },
          "seven_day": {
            "utilization": 100.0,
            "resets_at": "2026-12-10T01:00:00Z"
          },
          "extra_usage": {
            "is_enabled": true,
            "monthly_limit": 50.0,
            "used_credits": 10.0,
            "utilization": 20.0
          }
        }
        """
        let snap = try ClaudeUsageProvider.parseUsageResponse(data: Data(json.utf8))
        try assertTrue(snap.hasExtraUsageAvailable, "claude.extra.available")
        try assertTrue(!snap.isEffectivelyBlocked, "claude.extra.notBlocked")
        try assertTrue(!snap.isFiveHourCappedByWeekly, "claude.extra.notCapped")
        print("PASS: Claude extra usage unlocks exhausted weekly window")
    }

    static func testChatGPTLimitReachedAndStringBalance() throws {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        let json = """
        {
          "plan_type": "plus",
          "rate_limit": {
            "allowed": false,
            "limit_reached": true,
            "primary_window": {
              "used_percent": 50.0,
              "limit_window_seconds": 18000,
              "reset_after_seconds": 3600
            }
          },
          "credits": {
            "has_credits": false,
            "unlimited": false,
            "balance": "0"
          }
        }
        """
        let snap = try ChatGPTUsageProvider.parseUsageResponse(data: Data(json.utf8), now: now)
        try assertTrue(snap.isLimitReached, "chatgpt.limitReached")
        try assertTrue(snap.isEffectivelyBlocked, "chatgpt.effectiveBlocked")
        try assertEqual(snap.effectiveRemainingPercent, 0.0, "chatgpt.effectivePct")
        print("PASS: ChatGPT rate_limit.limit_reached & string balance parsing")
    }

    static func testEffectiveRemainingUsesMinimumWhenHealthy() throws {
        let snap = ProviderUsageSnapshot(
            provider: .claude,
            state: .connected,
            fiveHourWindow: QuotaWindow(label: "5小时", remainingPercent: 80),
            weeklyWindow: QuotaWindow(label: "周额度", remainingPercent: 35)
        )
        try assertEqual(snap.effectiveRemainingPercent, 35.0, "healthy.min")
        try assertTrue(!snap.isEffectivelyBlocked, "healthy.notBlocked")
        try assertEqual(snap.overallHealth, .warning, "healthy.warning")
        print("PASS: Healthy windows use minimum effective remaining percent")
    }

    static func testMenuBarStylePreferencesBackwardCompat() throws {
        let defaultPrefs = AppPreferences()
        try assertEqual(defaultPrefs.menuBarStyle, .coloredBars, "menubar.default")

        let legacyHidden = #"{"showPercentagesInMenuBar": false}"#
        let decodedHidden = try JSONDecoder().decode(AppPreferences.self, from: Data(legacyHidden.utf8))
        try assertEqual(decodedHidden.menuBarStyle, .iconOnly, "menubar.legacyHidden")

        let legacyShown = #"{"showPercentagesInMenuBar": true}"#
        let decodedShown = try JSONDecoder().decode(AppPreferences.self, from: Data(legacyShown.utf8))
        try assertEqual(decodedShown.menuBarStyle, .coloredBars, "menubar.legacyShown")

        var dualPrefs = AppPreferences()
        dualPrefs.menuBarStyle = .dualCompactBars
        let encoded = try JSONEncoder().encode(dualPrefs)
        let roundTripped = try JSONDecoder().decode(AppPreferences.self, from: encoded)
        try assertEqual(roundTripped.menuBarStyle, .dualCompactBars, "menubar.roundTrip")
        print("PASS: MenuBarDisplayStyle defaults & legacy migration")
    }
}

import Foundation
import XCTest
@testable import UsageBarCore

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

final class UsageProvidersTests: XCTestCase {
    func testChatGPTParsing() throws {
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

        let snapshot = try ChatGPTUsageProvider.parseUsageResponse(
            data: Data(json.utf8),
            now: now,
            sourceDescription: "Codex CLI"
        )

        XCTAssertEqual(snapshot.provider, .chatgpt)
        XCTAssertEqual(snapshot.state, .connected)
        XCTAssertEqual(snapshot.planName, "Plus")
        XCTAssertEqual(snapshot.fiveHourWindow?.remainingPercent, 78.0)
        XCTAssertEqual(snapshot.fiveHourWindow?.label, "5小时")
        XCTAssertEqual(snapshot.fiveHourWindow?.resetAt, Date(timeIntervalSince1970: 1_780_007_200))
        XCTAssertEqual(snapshot.weeklyWindow?.remainingPercent, 63.5)
        XCTAssertEqual(snapshot.weeklyWindow?.label, "周额度")
        XCTAssertEqual(snapshot.weeklyWindow?.resetAt, Date(timeIntervalSince1970: 1_780_345_600))
    }

    func testChatGPTWeeklyOnlyPrimary() throws {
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
        XCTAssertNil(snapshot.fiveHourWindow)
        XCTAssertEqual(snapshot.weeklyWindow?.remainingPercent, 91.0)
    }

    func testClaudeParsing() throws {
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
        XCTAssertEqual(snapshot.provider, .claude)
        XCTAssertEqual(snapshot.fiveHourWindow?.remainingPercent, 67.0)
        XCTAssertNotNil(snapshot.fiveHourWindow?.resetAt)
        XCTAssertEqual(snapshot.weeklyWindow?.remainingPercent, 87.0)
        XCTAssertNotNil(snapshot.weeklyWindow?.resetAt)
        XCTAssertEqual(snapshot.modelDetails.count, 1)
        XCTAssertEqual(snapshot.modelDetails.first?.modelName, "Sonnet (7d)")
        XCTAssertEqual(snapshot.modelDetails.first?.remainingPercent, 81.0)
    }

    func testGeminiParsing() throws {
        let now = try XCTUnwrap(TimeFormatting.parseISO8601("2026-12-04T10:00:00Z"))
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
        XCTAssertEqual(snapshot.provider, .gemini)
        XCTAssertEqual(snapshot.fiveHourWindow?.label, "5小时")
        XCTAssertEqual(snapshot.fiveHourWindow?.remainingPercent, 45.0)
        XCTAssertEqual(snapshot.weeklyWindow?.label, "周额度")
        XCTAssertEqual(snapshot.weeklyWindow?.remainingPercent, 72.0)
        XCTAssertEqual(snapshot.modelDetails.count, 2)
    }

    func testClaudeHeadersAndRateLimit() async {
        let mock = MockHTTPClient { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
            XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-beta"), "oauth-2025-04-20")
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent")?.contains("claude-code"), true)
            return (Data(), 429, ["Retry-After": "120"])
        }

        let provider = ClaudeUsageProvider(httpClient: mock)
        let config = ProviderConfiguration(
            provider: .claude,
            authMode: .manualToken,
            manualAccessToken: "test-token"
        )

        do {
            _ = try await provider.fetchUsage(config: config)
            XCTFail("Expected rateLimited error")
        } catch let error as ProviderFetchError {
            XCTAssertEqual(error, .rateLimited(retryAfterSeconds: 120))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testTimeFormatting() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        XCTAssertEqual(TimeFormatting.formatCountdown(until: now.addingTimeInterval(2 * 3_600 + 15 * 60), now: now), "2小时15分后")
        XCTAssertEqual(TimeFormatting.formatCountdown(until: now.addingTimeInterval(3 * 86_400 + 4 * 3_600), now: now), "3天4小时后")
        XCTAssertEqual(TimeFormatting.formatShortCountdown(until: now.addingTimeInterval(45 * 60), now: now), "45m")
        XCTAssertEqual(TimeFormatting.formatCountdown(until: now.addingTimeInterval(-10), now: now), "即将重置")
    }

    func testUsageServiceDemoMode() async {
        let service = UsageService()
        let prefs = AppPreferences(useDemoData: true)
        let snapshots = await service.fetchAll(preferences: prefs)
        XCTAssertEqual(snapshots.count, 3)
        XCTAssertEqual(snapshots[.chatgpt]?.state, .demo)
        XCTAssertNotNil(snapshots[.claude]?.fiveHourWindow)
        XCTAssertNotNil(snapshots[.gemini]?.weeklyWindow)
    }
}

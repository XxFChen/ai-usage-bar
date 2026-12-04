import Foundation

public enum DemoUsageGenerator {
    public static func snapshots(now: Date = Date()) -> [AIProviderID: ProviderUsageSnapshot] {
        let chatgpt = ProviderUsageSnapshot(
            provider: .chatgpt,
            state: .demo,
            planName: "Plus / Codex",
            fiveHourWindow: QuotaWindow(
                label: "5小时",
                remainingPercent: 78,
                windowDurationSeconds: 18_000,
                resetAt: now.addingTimeInterval(2 * 3_600 + 35 * 60)
            ),
            weeklyWindow: QuotaWindow(
                label: "周额度",
                remainingPercent: 64,
                windowDurationSeconds: 604_800,
                resetAt: now.addingTimeInterval(4 * 86_400 + 5 * 3_600)
            ),
            modelDetails: [],
            lastUpdated: now,
            sourceDescription: "演示数据"
        )

        let claude = ProviderUsageSnapshot(
            provider: .claude,
            state: .demo,
            planName: "Max 5x",
            fiveHourWindow: QuotaWindow(
                label: "5小时",
                remainingPercent: 34,
                windowDurationSeconds: 18_000,
                resetAt: now.addingTimeInterval(1 * 3_600 + 18 * 60)
            ),
            weeklyWindow: QuotaWindow(
                label: "周额度",
                remainingPercent: 72,
                windowDurationSeconds: 604_800,
                resetAt: now.addingTimeInterval(3 * 86_400 + 11 * 3_600)
            ),
            modelDetails: [
                ModelQuotaDetail(
                    modelName: "Sonnet (7d)",
                    remainingPercent: 81,
                    resetAt: now.addingTimeInterval(3 * 86_400 + 11 * 3_600)
                ),
                ModelQuotaDetail(
                    modelName: "Opus (7d)",
                    remainingPercent: 52,
                    resetAt: now.addingTimeInterval(3 * 86_400 + 11 * 3_600)
                )
            ],
            lastUpdated: now,
            sourceDescription: "演示数据"
        )

        let gemini = ProviderUsageSnapshot(
            provider: .gemini,
            state: .demo,
            planName: "AI Pro / CLI",
            fiveHourWindow: QuotaWindow(
                label: "5小时",
                remainingPercent: 91,
                windowDurationSeconds: 18_000,
                resetAt: now.addingTimeInterval(3 * 3_600 + 48 * 60)
            ),
            weeklyWindow: QuotaWindow(
                label: "周额度",
                remainingPercent: 86,
                windowDurationSeconds: 604_800,
                resetAt: now.addingTimeInterval(5 * 86_400 + 2 * 3_600)
            ),
            modelDetails: [
                ModelQuotaDetail(
                    modelName: "Gemini 2.5 Pro",
                    remainingPercent: 88,
                    resetAt: now.addingTimeInterval(3 * 3_600 + 48 * 60)
                ),
                ModelQuotaDetail(
                    modelName: "Gemini 2.5 Flash",
                    remainingPercent: 96,
                    resetAt: now.addingTimeInterval(3 * 3_600 + 48 * 60)
                )
            ],
            lastUpdated: now,
            sourceDescription: "演示数据"
        )

        return [
            .chatgpt: chatgpt,
            .claude: claude,
            .gemini: gemini
        ]
    }
}

import Foundation

public enum AIProviderID: String, CaseIterable, Codable, Identifiable, Sendable {
    case chatgpt
    case claude
    case gemini

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .chatgpt: return "ChatGPT"
        case .claude: return "Claude"
        case .gemini: return "Gemini"
        }
    }

    public var shortCode: String {
        switch self {
        case .chatgpt: return "GPT"
        case .claude: return "CLD"
        case .gemini: return "GEM"
        }
    }

    public var subtitle: String {
        switch self {
        case .chatgpt: return "ChatGPT / Codex"
        case .claude: return "Claude Pro / Max / Code"
        case .gemini: return "Gemini CLI / Code Assist"
        }
    }

    public var defaultCredentialPath: String {
        switch self {
        case .chatgpt: return "~/.codex/auth.json"
        case .claude: return "~/.claude/.credentials.json"
        case .gemini: return "~/.gemini/oauth_creds.json"
        }
    }
}

public enum QuotaHealth: String, Codable, Sendable {
    case healthy
    case warning
    case critical
    case unknown

    public static func from(remainingPercent: Double?) -> QuotaHealth {
        guard let remaining = remainingPercent else { return .unknown }
        if remaining <= 20 { return .critical }
        if remaining <= 50 { return .warning }
        return .healthy
    }
}

public struct QuotaWindow: Codable, Equatable, Sendable {
    public var label: String
    /// Remaining percentage from 0 to 100.
    public var remainingPercent: Double
    /// Total rolling window duration in seconds (e.g. 18_000 for 5h, 604_800 for 7d).
    public var windowDurationSeconds: TimeInterval?
    /// Exact reset date if reported by the provider.
    public var resetAt: Date?

    public init(
        label: String,
        remainingPercent: Double,
        windowDurationSeconds: TimeInterval? = nil,
        resetAt: Date? = nil
    ) {
        self.label = label
        self.remainingPercent = max(0, min(100, remainingPercent))
        self.windowDurationSeconds = windowDurationSeconds
        self.resetAt = resetAt
    }

    public var usedPercent: Double {
        max(0, min(100, 100 - remainingPercent))
    }

    public var health: QuotaHealth {
        QuotaHealth.from(remainingPercent: remainingPercent)
    }

    public var isExhausted: Bool {
        remainingPercent <= 0.5
    }

    public func localizedLabel(language: AppLanguage) -> String {
        switch language {
        case .zhHans:
            if label == "5h" { return "5小时" }
            if label == "24h" { return "24小时" }
            if label == "Weekly" { return "周额度" }
            return label
        case .en:
            if label == "5小时" || label == "5小时额度" { return "5h" }
            if label == "24小时" { return "24h" }
            if label == "周额度" { return "Weekly" }
            if label == "周期额度" { return "Cycle" }
            if label.hasSuffix("小时") {
                return label.replacingOccurrences(of: "小时", with: "h")
            }
            return label
        }
    }
}

public struct ModelQuotaDetail: Codable, Equatable, Identifiable, Sendable {
    public var id: String { modelName }
    public var modelName: String
    public var remainingPercent: Double
    public var resetAt: Date?

    public init(modelName: String, remainingPercent: Double, resetAt: Date? = nil) {
        self.modelName = modelName
        self.remainingPercent = max(0, min(100, remainingPercent))
        self.resetAt = resetAt
    }

    public var isExhausted: Bool {
        remainingPercent <= 0.5
    }
}

public enum QuotaBlockReason: Equatable, Sendable {
    case weeklyExhausted(resetAt: Date?)
    case fiveHourExhausted(resetAt: Date?)
    case providerLimitReached(resetAt: Date?)
}

public enum ProviderConnectionState: Equatable, Sendable {
    case unconfigured
    case loading
    case connected
    case demo
    case error(String)

    public var isError: Bool {
        if case .error = self { return true }
        return false
    }

    public var errorMessage: String? {
        if case let .error(msg) = self { return msg }
        return nil
    }
}

public struct ProviderUsageSnapshot: Equatable, Identifiable, Sendable {
    public var id: AIProviderID { provider }
    public var provider: AIProviderID
    public var state: ProviderConnectionState
    public var planName: String?
    /// Short-term rolling window (typically 5 hours, or 24h for Gemini daily buckets).
    public var fiveHourWindow: QuotaWindow?
    /// Long-term rolling window (typically 7 days / weekly).
    public var weeklyWindow: QuotaWindow?
    /// Optional per-model quota breakdown (e.g., Sonnet/Opus or Gemini Pro/Flash).
    public var modelDetails: [ModelQuotaDetail]
    public var isLimitReached: Bool
    public var hasExtraUsageAvailable: Bool
    public var lastUpdated: Date?
    public var sourceDescription: String?

    public init(
        provider: AIProviderID,
        state: ProviderConnectionState = .unconfigured,
        planName: String? = nil,
        fiveHourWindow: QuotaWindow? = nil,
        weeklyWindow: QuotaWindow? = nil,
        modelDetails: [ModelQuotaDetail] = [],
        isLimitReached: Bool = false,
        hasExtraUsageAvailable: Bool = false,
        lastUpdated: Date? = nil,
        sourceDescription: String? = nil
    ) {
        self.provider = provider
        self.state = state
        self.planName = planName
        self.fiveHourWindow = fiveHourWindow
        self.weeklyWindow = weeklyWindow
        self.modelDetails = modelDetails
        self.isLimitReached = isLimitReached
        self.hasExtraUsageAvailable = hasExtraUsageAvailable
        self.lastUpdated = lastUpdated
        self.sourceDescription = sourceDescription
    }

    public var lowestRemainingPercent: Double? {
        let values = [fiveHourWindow?.remainingPercent, weeklyWindow?.remainingPercent].compactMap { $0 }
        return values.min()
    }

    public var isBlockedByWeekly: Bool {
        (weeklyWindow?.isExhausted == true) && !hasExtraUsageAvailable
    }

    public var isBlockedByFiveHour: Bool {
        (fiveHourWindow?.isExhausted == true) && !hasExtraUsageAvailable
    }

    public var blockReason: QuotaBlockReason? {
        if isBlockedByWeekly {
            return .weeklyExhausted(resetAt: weeklyWindow?.resetAt)
        }
        if isBlockedByFiveHour {
            return .fiveHourExhausted(resetAt: fiveHourWindow?.resetAt)
        }
        if isLimitReached && !hasExtraUsageAvailable {
            let earliestReset = [fiveHourWindow?.resetAt, weeklyWindow?.resetAt].compactMap { $0 }.min()
            return .providerLimitReached(resetAt: earliestReset)
        }
        return nil
    }

    public var isEffectivelyBlocked: Bool {
        blockReason != nil
    }

    public var isFiveHourCappedByWeekly: Bool {
        isBlockedByWeekly && fiveHourWindow != nil
    }

    public var effectiveRemainingPercent: Double? {
        if isEffectivelyBlocked {
            return 0.0
        }
        return lowestRemainingPercent
    }

    public var overallHealth: QuotaHealth {
        QuotaHealth.from(remainingPercent: effectiveRemainingPercent)
    }
}

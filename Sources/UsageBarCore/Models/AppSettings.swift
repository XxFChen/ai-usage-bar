import Foundation

public enum ProviderAuthMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case webLogin
    case localCLI
    case manualToken
    case disabled

    public var id: String { rawValue }

    public var title: String {
        title(language: .zhHans)
    }

    public func title(language: AppLanguage) -> String {
        switch self {
        case .webLogin: return L10n.t("应用内登录", "In-App Login", lang: language)
        case .localCLI: return L10n.t("本地 CLI 凭证", "Local CLI", lang: language)
        case .manualToken: return L10n.t("手动 Token", "Manual Token", lang: language)
        case .disabled: return L10n.t("未启用", "Disabled", lang: language)
        }
    }

    public static func supportedModes(for provider: AIProviderID) -> [ProviderAuthMode] {
        switch provider {
        case .chatgpt, .claude:
            return [.webLogin, .localCLI, .manualToken, .disabled]
        case .gemini:
            return [.localCLI, .manualToken, .disabled]
        }
    }
}

public struct ProviderConfiguration: Codable, Equatable, Sendable {
    public var provider: AIProviderID
    public var authMode: ProviderAuthMode
    public var credentialFilePath: String
    public var allowKeychainFallback: Bool
    public var manualAccessToken: String
    /// Optional ChatGPT-Account-Id (ChatGPT) or Google Cloud Project ID (Gemini).
    public var extraIdentifier: String

    public init(
        provider: AIProviderID,
        authMode: ProviderAuthMode = .localCLI,
        credentialFilePath: String? = nil,
        allowKeychainFallback: Bool = true,
        manualAccessToken: String = "",
        extraIdentifier: String = ""
    ) {
        self.provider = provider
        self.authMode = authMode
        self.credentialFilePath = credentialFilePath ?? provider.defaultCredentialPath
        self.allowKeychainFallback = allowKeychainFallback
        self.manualAccessToken = manualAccessToken
        self.extraIdentifier = extraIdentifier
    }
}

public enum DesktopWidgetLayout: String, CaseIterable, Codable, Identifiable, Sendable {
    case horizontalBar
    case verticalCards

    public var id: String { rawValue }

    public var title: String {
        title(language: .zhHans)
    }

    public func title(language: AppLanguage) -> String {
        switch self {
        case .horizontalBar: return L10n.t("横向 Usage Bar", "Horizontal Bar", lang: language)
        case .verticalCards: return L10n.t("纵向详细卡片", "Vertical Cards", lang: language)
        }
    }
}

public enum DesktopWindowPlacement: String, CaseIterable, Codable, Identifiable, Sendable {
    case floating
    case desktopPinned

    public var id: String { rawValue }

    public var title: String {
        title(language: .zhHans)
    }

    public func title(language: AppLanguage) -> String {
        switch self {
        case .floating: return L10n.t("置顶悬浮", "Always on Top", lang: language)
        case .desktopPinned: return L10n.t("贴附桌面", "Desktop Level", lang: language)
        }
    }
}

public enum MenuBarDisplayStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case coloredBars
    case dualCompactBars
    case coloredDots
    case iconOnly

    public var id: String { rawValue }

    public func title(language: AppLanguage) -> String {
        switch self {
        case .coloredBars: return L10n.t("彩色进度条", "Colored Bars", lang: language)
        case .dualCompactBars: return L10n.t("极简双条", "Compact Dual", lang: language)
        case .coloredDots: return L10n.t("彩色圆点", "Colored Dots", lang: language)
        case .iconOnly: return L10n.t("彩色图标", "Meter Icon", lang: language)
        }
    }
}

public struct AppPreferences: Codable, Equatable, Sendable {
    public var language: AppLanguage
    public var useDemoData: Bool
    public var showDesktopWidget: Bool
    public var widgetLayout: DesktopWidgetLayout
    public var windowPlacement: DesktopWindowPlacement
    public var lockWidgetPosition: Bool
    public var widgetOpacity: Double
    public var refreshIntervalMinutes: Int
    public var showPercentagesInMenuBar: Bool
    public var menuBarStyle: MenuBarDisplayStyle
    public var providers: [AIProviderID: ProviderConfiguration]

    public init(
        language: AppLanguage = .systemDefault,
        useDemoData: Bool = false,
        showDesktopWidget: Bool = true,
        widgetLayout: DesktopWidgetLayout = .horizontalBar,
        windowPlacement: DesktopWindowPlacement = .floating,
        lockWidgetPosition: Bool = false,
        widgetOpacity: Double = 0.94,
        refreshIntervalMinutes: Int = 5,
        showPercentagesInMenuBar: Bool = true,
        menuBarStyle: MenuBarDisplayStyle = .coloredBars,
        providers: [AIProviderID: ProviderConfiguration]? = nil
    ) {
        self.language = language
        self.useDemoData = useDemoData
        self.showDesktopWidget = showDesktopWidget
        self.widgetLayout = widgetLayout
        self.windowPlacement = windowPlacement
        self.lockWidgetPosition = lockWidgetPosition
        self.widgetOpacity = widgetOpacity
        self.refreshIntervalMinutes = refreshIntervalMinutes
        self.showPercentagesInMenuBar = showPercentagesInMenuBar
        self.menuBarStyle = menuBarStyle
        if let providers {
            self.providers = providers
        } else {
            let hasCodexFile = FileManager.default.fileExists(
                atPath: (AIProviderID.chatgpt.defaultCredentialPath as NSString).expandingTildeInPath
            )
            self.providers = [
                .chatgpt: ProviderConfiguration(
                    provider: .chatgpt,
                    authMode: hasCodexFile ? .localCLI : .webLogin,
                    allowKeychainFallback: true
                ),
                .claude: ProviderConfiguration(
                    provider: .claude,
                    authMode: .webLogin,
                    allowKeychainFallback: true
                ),
                .gemini: ProviderConfiguration(
                    provider: .gemini,
                    authMode: .localCLI,
                    allowKeychainFallback: true
                )
            ]
        }
    }

    public func configuration(for id: AIProviderID) -> ProviderConfiguration {
        providers[id] ?? ProviderConfiguration(provider: id, authMode: .localCLI, allowKeychainFallback: true)
    }

    private enum CodingKeys: String, CodingKey {
        case language, useDemoData, showDesktopWidget, widgetLayout, windowPlacement
        case lockWidgetPosition, widgetOpacity, refreshIntervalMinutes
        case showPercentagesInMenuBar, menuBarStyle, providers
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.language = try container.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .systemDefault
        self.useDemoData = try container.decodeIfPresent(Bool.self, forKey: .useDemoData) ?? false
        self.showDesktopWidget = try container.decodeIfPresent(Bool.self, forKey: .showDesktopWidget) ?? true
        self.widgetLayout = try container.decodeIfPresent(DesktopWidgetLayout.self, forKey: .widgetLayout) ?? .horizontalBar
        self.windowPlacement = try container.decodeIfPresent(DesktopWindowPlacement.self, forKey: .windowPlacement) ?? .floating
        self.lockWidgetPosition = try container.decodeIfPresent(Bool.self, forKey: .lockWidgetPosition) ?? false
        self.widgetOpacity = try container.decodeIfPresent(Double.self, forKey: .widgetOpacity) ?? 0.94
        self.refreshIntervalMinutes = try container.decodeIfPresent(Int.self, forKey: .refreshIntervalMinutes) ?? 5
        let showPct = try container.decodeIfPresent(Bool.self, forKey: .showPercentagesInMenuBar) ?? true
        self.showPercentagesInMenuBar = showPct
        self.menuBarStyle = try container.decodeIfPresent(MenuBarDisplayStyle.self, forKey: .menuBarStyle)
            ?? (showPct ? .coloredBars : .iconOnly)
        self.providers = try container.decodeIfPresent([AIProviderID: ProviderConfiguration].self, forKey: .providers)
            ?? AppPreferences().providers
    }
}

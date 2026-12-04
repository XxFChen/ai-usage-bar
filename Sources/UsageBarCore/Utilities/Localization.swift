import Foundation

public enum AppLanguage: String, CaseIterable, Codable, Identifiable, Sendable {
    case zhHans = "zh-Hans"
    case en = "en"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .zhHans: return "中文"
        case .en: return "English"
        }
    }

    public static var systemDefault: AppLanguage {
        if let first = Locale.preferredLanguages.first?.lowercased(), first.hasPrefix("zh") {
            return .zhHans
        }
        return .en
    }
}

public enum L10n {
    public static func t(_ zh: String, _ en: String, lang: AppLanguage) -> String {
        switch lang {
        case .zhHans: return zh
        case .en: return en
        }
    }
}

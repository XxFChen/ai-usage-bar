import Foundation

public enum TimeFormatting {
    public static func formatCountdown(until resetDate: Date?, now: Date = Date(), language: AppLanguage = .zhHans) -> String {
        guard let resetDate else { return L10n.t("未知", "Unknown", lang: language) }
        let seconds = Int(resetDate.timeIntervalSince(now))
        if seconds <= 0 {
            return L10n.t("即将重置", "Resetting", lang: language)
        }
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3_600
        let minutes = (seconds % 3_600) / 60

        switch language {
        case .zhHans:
            if days > 0 {
                return hours > 0 ? "\(days)天\(hours)小时后" : "\(days)天后"
            }
            if hours > 0 {
                return minutes > 0 ? "\(hours)小时\(minutes)分后" : "\(hours)小时后"
            }
            return "\(max(1, minutes))分钟后"
        case .en:
            if days > 0 {
                return hours > 0 ? "in \(days)d \(hours)h" : "in \(days)d"
            }
            if hours > 0 {
                return minutes > 0 ? "in \(hours)h \(minutes)m" : "in \(hours)h"
            }
            return "in \(max(1, minutes))m"
        }
    }

    public static func formatShortCountdown(until resetDate: Date?, now: Date = Date(), language: AppLanguage = .zhHans) -> String {
        guard let resetDate else { return "--" }
        let seconds = Int(resetDate.timeIntervalSince(now))
        if seconds <= 0 {
            return L10n.t("马上", "soon", lang: language)
        }
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3_600
        let minutes = (seconds % 3_600) / 60

        if days > 0 {
            return "\(days)d \(hours)h"
        }
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        return "\(max(1, minutes))m"
    }

    public static func formatResetDateTime(
        _ resetDate: Date?,
        now: Date = Date(),
        timeZone: TimeZone = .current,
        language: AppLanguage = .zhHans
    ) -> String {
        guard let resetDate else { return L10n.t("未提供重置时间", "Reset time unavailable", lang: language) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        let locale = Locale(identifier: language == .zhHans ? "zh_CN" : "en_US_POSIX")
        let timeFormatter = DateFormatter()
        timeFormatter.timeZone = timeZone
        timeFormatter.locale = locale
        timeFormatter.dateFormat = "HH:mm"
        let timeString = timeFormatter.string(from: resetDate)

        if calendar.isDate(resetDate, inSameDayAs: now) {
            return L10n.t("今天 \(timeString)", "Today \(timeString)", lang: language)
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(resetDate, inSameDayAs: tomorrow) {
            return L10n.t("明天 \(timeString)", "Tomorrow \(timeString)", lang: language)
        }

        let weekdayFormatter = DateFormatter()
        weekdayFormatter.timeZone = timeZone
        weekdayFormatter.locale = locale
        weekdayFormatter.dateFormat = language == .zhHans ? "M/d EEE HH:mm" : "MMM d EEE HH:mm"
        return weekdayFormatter.string(from: resetDate)
    }

    public static func parseISO8601(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let parsed = fractional.date(from: value) {
            return parsed
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: value)
    }

    public static func formatPercent(_ value: Double?) -> String {
        guard let value else { return "--" }
        return "\(Int(round(max(0, min(100, value)))))%"
    }
}

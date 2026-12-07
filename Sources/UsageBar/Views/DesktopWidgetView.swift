import SwiftUI
import UsageBarCore

struct DesktopWidgetView: View {
    let store: UsageStore
    let onOpenSettings: () -> Void
    let onHideWidget: () -> Void

    @State private var isHovering = false

    private var lang: AppLanguage {
        store.preferences.language
    }

    var body: some View {
        Group {
            switch store.preferences.widgetLayout {
            case .horizontalBar:
                horizontalContent
            case .verticalCards:
                verticalContent
            }
        }
        .background(
            VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.28), radius: 18, x: 0, y: 8)
        .opacity(store.preferences.widgetOpacity)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.16)) {
                isHovering = hovering
            }
        }
    }

    // MARK: - Horizontal Compact Bar

    private var horizontalContent: some View {
        VStack(spacing: 8) {
            headerBar(compact: true)

            HStack(spacing: 10) {
                ForEach(AIProviderID.allCases) { id in
                    CompactProviderColumn(
                        snapshot: store.snapshot(for: id),
                        now: store.now,
                        language: lang,
                        canWebLogin: true,
                        onWebLogin: { store.openWebLogin(for: id) },
                        onConfigure: onOpenSettings
                    )
                    if id != AIProviderID.allCases.last {
                        Divider()
                            .frame(height: 54)
                            .opacity(0.35)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: 650)
    }

    // MARK: - Vertical Detailed Cards

    private var verticalContent: some View {
        VStack(spacing: 10) {
            headerBar(compact: false)

            VStack(spacing: 8) {
                ForEach(AIProviderID.allCases) { id in
                    DetailedProviderCard(
                        snapshot: store.snapshot(for: id),
                        now: store.now,
                        language: lang,
                        canWebLogin: true,
                        onWebLogin: { store.openWebLogin(for: id) },
                        onConfigure: onOpenSettings
                    )
                }
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    // MARK: - Header

    private func headerBar(compact: Bool) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(L10n.t("AI 额度监控", "AI Usage Bar", lang: lang))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.9))
            }

            if store.preferences.useDemoData {
                Button(action: onOpenSettings) {
                    Text(L10n.t("演示数据 · 点击接入账号", "Demo · Connect accounts", lang: lang))
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.18))
                        .foregroundStyle(Color.orange)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            } else if let updated = store.lastRefreshDate {
                Text(L10n.t("更新于 \(formattedTime(updated))", "Updated \(formattedTime(updated))", lang: lang))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 6) {
                Button {
                    var copy = store.preferences
                    copy.language = (copy.language == .zhHans) ? .en : .zhHans
                    store.preferences = copy
                } label: {
                    Text(lang == .zhHans ? "EN" : "中")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help(L10n.t("切换为 English", "Switch to 中文", lang: lang))

                Button {
                    var copy = store.preferences
                    copy.widgetLayout = copy.widgetLayout == .horizontalBar ? .verticalCards : .horizontalBar
                    store.preferences = copy
                } label: {
                    Image(systemName: compact ? "rectangle.split.1x2" : "rectangle.split.3x1")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help(compact
                    ? L10n.t("切换为纵向详细卡片", "Switch to Vertical Cards", lang: lang)
                    : L10n.t("切换为横向 Usage Bar", "Switch to Horizontal Bar", lang: lang))

                Button {
                    Task { await store.refreshAll() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(store.isRefreshing ? 360 : 0))
                        .animation(
                            store.isRefreshing
                                ? .linear(duration: 0.8).repeatForever(autoreverses: false)
                                : .default,
                            value: store.isRefreshing
                        )
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help(L10n.t("立即刷新额度", "Refresh quotas", lang: lang))

                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help(L10n.t("打开设置", "Settings", lang: lang))

                Button(action: onHideWidget) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help(L10n.t("隐藏桌面条（顶部菜单栏可随时重新显示）", "Hide desktop bar (reopen from menu bar)", lang: lang))
            }
            .opacity(isHovering ? 1.0 : 0.45)
        }
    }

    private func formattedTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}

// MARK: - Compact Horizontal Column

private struct CompactProviderColumn: View {
    let snapshot: ProviderUsageSnapshot
    let now: Date
    let language: AppLanguage
    let canWebLogin: Bool
    let onWebLogin: () -> Void
    let onConfigure: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Circle()
                    .fill(snapshot.isEffectivelyBlocked ? QuotaHealth.critical.color : snapshot.provider.brandColor)
                    .frame(width: 7, height: 7)
                Text(snapshot.provider.displayName)
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                if let badge = compactHeaderBadge {
                    Text(badge.text)
                        .font(.system(size: 9, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(badge.color.opacity(0.18))
                        .foregroundStyle(badge.color)
                        .clipShape(Capsule())
                        .lineLimit(1)
                } else if let plan = snapshot.planName {
                    Text(plan)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            if snapshot.fiveHourWindow == nil && snapshot.weeklyWindow == nil {
                statusPlaceholder
            } else {
                compactRow(
                    title: snapshot.fiveHourWindow?.localizedLabel(language: language) ?? L10n.t("5小时", "5h", lang: language),
                    window: snapshot.fiveHourWindow,
                    fallbackTint: snapshot.provider.brandColor,
                    isCappedByWeekly: snapshot.isFiveHourCappedByWeekly
                )
                compactRow(
                    title: snapshot.weeklyWindow?.localizedLabel(language: language) ?? L10n.t("周额度", "Weekly", lang: language),
                    window: snapshot.weeklyWindow,
                    fallbackTint: snapshot.provider.brandColor,
                    isCappedByWeekly: false
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var compactHeaderBadge: (text: String, color: Color)? {
        if let reason = snapshot.blockReason {
            switch reason {
            case .weeklyExhausted:
                return (L10n.t("周已用完", "Weekly 0%", lang: language), QuotaHealth.critical.color)
            case .fiveHourExhausted:
                return (L10n.t("5h已用完", "5h 0%", lang: language), QuotaHealth.critical.color)
            case .providerLimitReached:
                return (L10n.t("已限额", "Limited", lang: language), QuotaHealth.critical.color)
            }
        }
        if snapshot.hasExtraUsageAvailable && (snapshot.weeklyWindow?.isExhausted == true || snapshot.fiveHourWindow?.isExhausted == true) {
            return (L10n.t("超额计费", "Extra", lang: language), QuotaHealth.warning.color)
        }
        return nil
    }

    @ViewBuilder
    private func compactRow(
        title: String,
        window: QuotaWindow?,
        fallbackTint: Color,
        isCappedByWeekly: Bool
    ) -> some View {
        let remaining = window?.remainingPercent
        let barColor: Color = {
            guard let window else { return .secondary }
            if isCappedByWeekly {
                return Color.secondary.opacity(0.35)
            }
            switch window.health {
            case .healthy: return fallbackTint
            case .warning: return QuotaHealth.warning.color
            case .critical: return QuotaHealth.critical.color
            case .unknown: return .secondary
            }
        }()

        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(TimeFormatting.formatPercent(remaining))
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(
                        isCappedByWeekly
                            ? Color.secondary
                            : (window?.health == .critical ? QuotaHealth.critical.color : .primary)
                    )
                if isCappedByWeekly {
                    Text(L10n.t("· 受周限", "· Capped", lang: language))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                } else if let resetAt = window?.resetAt {
                    Text("· \(TimeFormatting.formatShortCountdown(until: resetAt, now: now, language: language))")
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            QuotaProgressBar(remainingPercent: remaining ?? 0, tint: barColor, height: 5)
        }
    }

    private var statusPlaceholder: some View {
        VStack(alignment: .leading, spacing: 5) {
            if canWebLogin {
                Button(action: onWebLogin) {
                    HStack(spacing: 4) {
                        Image(systemName: "person.crop.circle.badge.checkmark")
                            .font(.system(size: 10.5))
                        Text(L10n.t("立即登录 \(snapshot.provider.displayName)", "Sign in \(snapshot.provider.displayName)", lang: language))
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(snapshot.provider.brandColor.opacity(0.22))
                    .foregroundStyle(snapshot.provider.brandColor)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Button(action: onConfigure) {
                    HStack(spacing: 5) {
                        Image(systemName: snapshot.state.isError ? "exclamationmark.triangle.fill" : "link.badge.plus")
                            .font(.system(size: 10))
                            .foregroundStyle(snapshot.state.isError ? .orange : .secondary)
                        Text(L10n.t("点击配置 / 接入", "Configure", lang: language))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.08))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
    }
}

// MARK: - Detailed Provider Card (Shared by Vertical Widget & Menu Bar Popover)

struct DetailedProviderCard: View {
    let snapshot: ProviderUsageSnapshot
    let now: Date
    let language: AppLanguage
    var canWebLogin: Bool = false
    var onWebLogin: (() -> Void)? = nil
    let onConfigure: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: snapshot.provider.symbolName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(snapshot.provider.brandColor)
                    .frame(width: 18, height: 18)
                    .background(snapshot.provider.brandColor.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

                Text(snapshot.provider.displayName)
                    .font(.system(size: 13, weight: .semibold))

                if let plan = snapshot.planName {
                    Text(plan)
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.08))
                        .clipShape(Capsule())
                        .foregroundStyle(.secondary)
                }

                if snapshot.isEffectivelyBlocked {
                    Text(L10n.t("已用完", "Limit", lang: language))
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(QuotaHealth.critical.color.opacity(0.18))
                        .foregroundStyle(QuotaHealth.critical.color)
                        .clipShape(Capsule())
                } else if snapshot.hasExtraUsageAvailable && (snapshot.weeklyWindow?.isExhausted == true || snapshot.fiveHourWindow?.isExhausted == true) {
                    Text(L10n.t("超额计费", "Extra", lang: language))
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(QuotaHealth.warning.color.opacity(0.18))
                        .foregroundStyle(QuotaHealth.warning.color)
                        .clipShape(Capsule())
                }

                Spacer()

                statusPill
            }

            if snapshot.fiveHourWindow == nil && snapshot.weeklyWindow == nil {
                HStack(spacing: 6) {
                    Text(snapshot.state.errorMessage ?? L10n.t("尚未连接账号，点击立即登录或配置", "Not connected yet", lang: language))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if canWebLogin, let onWebLogin {
                        Button(L10n.t("立即登录", "Sign in", lang: language), action: onWebLogin)
                            .font(.system(size: 11, weight: .semibold))
                            .buttonStyle(.borderedProminent)
                            .tint(snapshot.provider.brandColor)
                            .controlSize(.mini)
                    } else {
                        Button(L10n.t("配置", "Setup", lang: language), action: onConfigure)
                            .font(.system(size: 11, weight: .medium))
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    }
                }
            } else {
                VStack(spacing: 7) {
                    detailedWindowRow(
                        title: snapshot.fiveHourWindow?.localizedLabel(language: language) ?? L10n.t("5小时额度", "5h Quota", lang: language),
                        window: snapshot.fiveHourWindow,
                        accent: snapshot.provider.brandColor,
                        isCappedByWeekly: snapshot.isFiveHourCappedByWeekly
                    )
                    detailedWindowRow(
                        title: snapshot.weeklyWindow?.localizedLabel(language: language) ?? L10n.t("周额度", "Weekly", lang: language),
                        window: snapshot.weeklyWindow,
                        accent: snapshot.provider.brandColor,
                        isCappedByWeekly: false
                    )
                }

                if let reason = snapshot.blockReason {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "exclamationmark.octagon.fill")
                            .font(.system(size: 10))
                            .padding(.top, 1)
                        Text(blockReasonText(reason))
                            .font(.system(size: 10, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(QuotaHealth.critical.color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(QuotaHealth.critical.color.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                } else if snapshot.hasExtraUsageAvailable && (snapshot.weeklyWindow?.isExhausted == true || snapshot.fiveHourWindow?.isExhausted == true) {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "creditcard.fill")
                            .font(.system(size: 9.5))
                            .padding(.top, 1)
                        Text(L10n.t(
                            "基础额度已耗尽，当前正在使用超额按量付费 (Extra Usage)",
                            "Base quota exhausted; currently using Extra Usage credits.",
                            lang: language
                        ))
                        .font(.system(size: 10, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(QuotaHealth.warning.color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(QuotaHealth.warning.color.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }

                if !snapshot.modelDetails.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(snapshot.modelDetails.prefix(2)) { model in
                            HStack(spacing: 4) {
                                Text(model.modelName)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(model.isExhausted ? QuotaHealth.critical.color : .secondary)
                                    .lineLimit(1)
                                Text(TimeFormatting.formatPercent(model.remainingPercent))
                                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(model.isExhausted ? QuotaHealth.critical.color : .primary.opacity(0.85))
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(model.isExhausted ? QuotaHealth.critical.color.opacity(0.16) : Color.primary.opacity(0.06))
                            .clipShape(Capsule())
                        }
                        Spacer()
                    }
                }

                if let errorMessage = snapshot.state.errorMessage {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.orange)
                        Text(errorMessage)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.orange)
                            .lineLimit(2)
                    }
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.055))
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
        )
    }

    @ViewBuilder
    private var statusPill: some View {
        switch snapshot.state {
        case .connected:
            HStack(spacing: 3) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 5, height: 5)
                Text(localizedSource(snapshot.sourceDescription))
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }
        case .demo:
            Text(L10n.t("演示", "Demo", lang: language))
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.orange)
        case .loading:
            ProgressView()
                .controlSize(.mini)
        case .unconfigured:
            Text(L10n.t("未连接", "Offline", lang: language))
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
        case .error:
            Text(L10n.t("异常", "Error", lang: language))
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.orange)
        }
    }

    private func localizedSource(_ raw: String?) -> String {
        guard let raw else { return L10n.t("已连接", "Connected", lang: language) }
        guard language == .en else { return raw }
        switch raw {
        case "网页登录": return "Web Session"
        case "手动 Token": return "Manual Token"
        case "演示数据": return "Demo"
        case "Claude Code 文件": return "Claude Code"
        case "Claude Code 钥匙串": return "Keychain"
        case "Gemini 钥匙串": return "Keychain"
        default: return raw
        }
    }

    private func blockReasonText(_ reason: QuotaBlockReason) -> String {
        switch reason {
        case .weeklyExhausted(let resetAt):
            if let resetAt {
                let dateStr = TimeFormatting.formatResetDateTime(resetAt, now: now, language: language)
                let countdown = TimeFormatting.formatCountdown(until: resetAt, now: now, language: language)
                return L10n.t(
                    "当前不可用：周额度已用尽，预计 \(dateStr) · \(countdown) 恢复",
                    "Unavailable: Weekly limit exhausted. Resets \(dateStr) · \(countdown)",
                    lang: language
                )
            }
            return L10n.t(
                "当前不可用：周额度已用尽，请等待周额度重置",
                "Unavailable: Weekly limit exhausted.",
                lang: language
            )
        case .fiveHourExhausted(let resetAt):
            if let resetAt {
                let dateStr = TimeFormatting.formatResetDateTime(resetAt, now: now, language: language)
                let countdown = TimeFormatting.formatCountdown(until: resetAt, now: now, language: language)
                return L10n.t(
                    "当前不可用：5小时额度已用尽，预计 \(dateStr) · \(countdown) 恢复",
                    "Unavailable: 5h limit exhausted. Resets \(dateStr) · \(countdown)",
                    lang: language
                )
            }
            return L10n.t(
                "当前不可用：5小时额度已用尽",
                "Unavailable: 5h limit exhausted.",
                lang: language
            )
        case .providerLimitReached(let resetAt):
            if let resetAt {
                let dateStr = TimeFormatting.formatResetDateTime(resetAt, now: now, language: language)
                let countdown = TimeFormatting.formatCountdown(until: resetAt, now: now, language: language)
                return L10n.t(
                    "当前不可用：已触发平台限额，预计 \(dateStr) · \(countdown) 恢复",
                    "Unavailable: Rate limit reached. Resets \(dateStr) · \(countdown)",
                    lang: language
                )
            }
            return L10n.t(
                "当前不可用：已触发平台限额",
                "Unavailable: Rate limit reached.",
                lang: language
            )
        }
    }

    @ViewBuilder
    private func detailedWindowRow(
        title: String,
        window: QuotaWindow?,
        accent: Color,
        isCappedByWeekly: Bool
    ) -> some View {
        let remaining = window?.remainingPercent
        let barColor: Color = {
            guard let window else { return .secondary }
            if isCappedByWeekly {
                return Color.secondary.opacity(0.35)
            }
            switch window.health {
            case .healthy: return accent
            case .warning: return QuotaHealth.warning.color
            case .critical: return QuotaHealth.critical.color
            case .unknown: return .secondary
            }
        }()

        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)

                Spacer()

                if isCappedByWeekly {
                    Text(L10n.t("受周限暂停", "Capped by weekly", lang: language))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                } else if let resetAt = window?.resetAt {
                    Text("\(TimeFormatting.formatResetDateTime(resetAt, now: now, language: language)) · \(TimeFormatting.formatCountdown(until: resetAt, now: now, language: language))")
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                } else if window == nil {
                    Text(L10n.t("该套餐未返回此窗口", "Not reported on plan", lang: language))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }

                Text(L10n.t("剩 \(TimeFormatting.formatPercent(remaining))", "\(TimeFormatting.formatPercent(remaining)) left", lang: language))
                    .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(
                        isCappedByWeekly
                            ? Color.secondary
                            : (window?.health == .critical ? QuotaHealth.critical.color : .primary)
                    )
                    .frame(minWidth: language == .zhHans ? 44 : 56, alignment: .trailing)
            }

            QuotaProgressBar(remainingPercent: remaining ?? 0, tint: barColor, height: 6)
        }
    }
}

import AppKit
import SwiftUI
import UsageBarCore

struct MenuBarStatusLabel: View {
    let store: UsageStore
    @Environment(\.colorScheme) private var colorScheme

    private var activeSnapshots: [ProviderUsageSnapshot] {
        let filtered = AIProviderID.allCases.compactMap { id -> ProviderUsageSnapshot? in
            let config = store.preferences.configuration(for: id)
            if !store.preferences.useDemoData && config.authMode == .disabled {
                return nil
            }
            return store.snapshot(for: id)
        }
        if filtered.isEmpty {
            return AIProviderID.allCases.map { store.snapshot(for: $0) }
        }
        return filtered
    }

    var body: some View {
        if let nsImage = renderMenuBarImage() {
            Image(nsImage: nsImage)
                .renderingMode(.original)
        } else {
            Image(systemName: "gauge.with.dots.needle.67percent")
        }
    }

    private func renderMenuBarImage() -> NSImage? {
        let canvas = MenuBarGraphicCanvas(
            style: store.preferences.menuBarStyle,
            snapshots: activeSnapshots,
            isDark: colorScheme == .dark
        )

        let renderer = ImageRenderer(content: canvas.environment(\.colorScheme, colorScheme))
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2.0
        guard let nsImage = renderer.nsImage else { return nil }
        nsImage.isTemplate = false
        return nsImage
    }
}

private struct MenuBarGraphicCanvas: View {
    let style: MenuBarDisplayStyle
    let snapshots: [ProviderUsageSnapshot]
    let isDark: Bool

    private var labelPrimary: Color {
        isDark ? Color.white.opacity(0.95) : Color.black.opacity(0.88)
    }

    private var labelSecondary: Color {
        isDark ? Color.white.opacity(0.72) : Color.black.opacity(0.62)
    }

    private var trackColor: Color {
        isDark ? Color.white.opacity(0.22) : Color.black.opacity(0.16)
    }

    var body: some View {
        Group {
            switch style {
            case .coloredBars:
                coloredBarsView
            case .dualCompactBars:
                dualCompactBarsView
            case .coloredDots:
                coloredDotsView
            case .iconOnly:
                iconOnlyView
            }
        }
        .frame(height: 18)
        .fixedSize()
    }

    // MARK: - Style 1: Colored Mini Progress Bars (Default)

    private var coloredBarsView: some View {
        HStack(spacing: 8) {
            ForEach(snapshots) { snap in
                let effectivePct = snap.effectiveRemainingPercent
                let dotColor = snap.isEffectivelyBlocked ? QuotaHealth.critical.color : snap.provider.brandColor
                let barColor = resolveBarColor(for: snap, percent: effectivePct)
                let percentText = TimeFormatting.formatPercent(effectivePct)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 2) {
                        Circle()
                            .fill(dotColor)
                            .frame(width: 4.5, height: 4.5)
                        Text(snap.provider.shortCode)
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(labelSecondary)
                            .lineLimit(1)
                        Spacer(minLength: 1)
                        Text(percentText)
                            .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(percentColor(for: snap, percent: effectivePct))
                            .lineLimit(1)
                    }

                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(trackColor)
                            .frame(width: 52, height: 3.5)
                            .overlay {
                                if snap.isEffectivelyBlocked {
                                    Capsule()
                                        .strokeBorder(QuotaHealth.critical.color.opacity(0.85), lineWidth: 0.75)
                                }
                            }

                        if let pct = effectivePct, pct > 0 {
                            let fillWidth = max(3.5, 52.0 * CGFloat(min(100, pct)) / 100.0)
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [barColor.opacity(0.85), barColor],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: fillWidth, height: 3.5)
                        }
                    }
                    .frame(width: 52, height: 3.5, alignment: .leading)
                }
                .frame(width: 52, height: 18)
            }
        }
        .padding(.horizontal, 2)
    }

    // MARK: - Style 2: Compact Dual Bars (Notch-friendly)

    private var dualCompactBarsView: some View {
        HStack(spacing: 7) {
            ForEach(snapshots) { snap in
                let badgeColor = snap.isEffectivelyBlocked ? QuotaHealth.critical.color : snap.provider.brandColor
                VStack(alignment: .center, spacing: 1.5) {
                    Text(compactBrandCode(for: snap.provider))
                        .font(.system(size: 8.5, weight: .heavy))
                        .foregroundStyle(badgeColor)
                        .lineLimit(1)

                    if let fiveHour = snap.fiveHourWindow, let weekly = snap.weeklyWindow {
                        VStack(spacing: 1.5) {
                            compactMiniBar(
                                percent: fiveHour.remainingPercent,
                                width: 24,
                                height: 2.5,
                                color: snap.isFiveHourCappedByWeekly
                                    ? Color.gray.opacity(0.45)
                                    : resolveWindowColor(for: snap.provider, window: fiveHour),
                                showBlockedStroke: false
                            )
                            compactMiniBar(
                                percent: weekly.remainingPercent,
                                width: 24,
                                height: 2.5,
                                color: resolveWindowColor(for: snap.provider, window: weekly),
                                showBlockedStroke: weekly.isExhausted && !snap.hasExtraUsageAvailable
                            )
                        }
                    } else if let single = snap.fiveHourWindow ?? snap.weeklyWindow {
                        compactMiniBar(
                            percent: single.remainingPercent,
                            width: 24,
                            height: 4.0,
                            color: resolveWindowColor(for: snap.provider, window: single),
                            showBlockedStroke: snap.isEffectivelyBlocked
                        )
                    } else {
                        Capsule()
                            .fill(trackColor)
                            .frame(width: 24, height: 3.5)
                    }
                }
                .frame(width: 26, height: 18)
            }
        }
        .padding(.horizontal, 2)
    }

    // MARK: - Style 3: Colored Dots + Percentages

    private var coloredDotsView: some View {
        HStack(spacing: 8) {
            ForEach(snapshots) { snap in
                let effectivePct = snap.effectiveRemainingPercent
                let dotColor = snap.isEffectivelyBlocked ? QuotaHealth.critical.color : snap.provider.brandColor

                HStack(spacing: 3) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6, height: 6)
                    Text(snap.provider.shortCode)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(labelSecondary)
                    Text(TimeFormatting.formatPercent(effectivePct))
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(percentColor(for: snap, percent: effectivePct))
                }
            }
        }
        .padding(.horizontal, 2)
    }

    // MARK: - Style 4: Colored Equalizer / Meter Icon Only

    private var iconOnlyView: some View {
        HStack(alignment: .bottom, spacing: 2.5) {
            ForEach(snapshots) { snap in
                let effectivePct = snap.effectiveRemainingPercent
                let barColor = resolveBarColor(for: snap, percent: effectivePct)

                ZStack(alignment: .bottom) {
                    Capsule()
                        .fill(trackColor)
                        .frame(width: 4, height: 14)
                        .overlay {
                            if snap.isEffectivelyBlocked {
                                Capsule()
                                    .strokeBorder(QuotaHealth.critical.color.opacity(0.9), lineWidth: 0.75)
                            }
                        }

                    if let pct = effectivePct, pct > 0 {
                        let fillHeight = max(4.0, 14.0 * CGFloat(min(100, pct)) / 100.0)
                        Capsule()
                            .fill(barColor)
                            .frame(width: 4, height: fillHeight)
                    }
                }
                .frame(width: 4, height: 14, alignment: .bottom)
            }
        }
        .frame(height: 18)
        .padding(.horizontal, 2)
    }

    // MARK: - Helpers

    @ViewBuilder
    private func compactMiniBar(
        percent: Double,
        width: CGFloat,
        height: CGFloat,
        color: Color,
        showBlockedStroke: Bool
    ) -> some View {
        ZStack(alignment: .leading) {
            Capsule()
                .fill(trackColor)
                .frame(width: width, height: height)
                .overlay {
                    if showBlockedStroke {
                        Capsule()
                            .strokeBorder(QuotaHealth.critical.color.opacity(0.9), lineWidth: 0.65)
                    }
                }

            if percent > 0 {
                let fillWidth = max(height, width * CGFloat(min(100, percent)) / 100.0)
                Capsule()
                    .fill(color)
                    .frame(width: fillWidth, height: height)
            }
        }
        .frame(width: width, height: height, alignment: .leading)
    }

    private func compactBrandCode(for provider: AIProviderID) -> String {
        switch provider {
        case .chatgpt: return "G"
        case .claude: return "C"
        case .gemini: return "Ge"
        }
    }

    private func resolveBarColor(for snapshot: ProviderUsageSnapshot, percent: Double?) -> Color {
        if snapshot.isEffectivelyBlocked {
            return QuotaHealth.critical.color
        }
        guard let percent else { return labelSecondary }
        if percent <= 20 { return QuotaHealth.critical.color }
        if percent <= 50 { return QuotaHealth.warning.color }
        return snapshot.provider.brandColor
    }

    private func resolveWindowColor(for provider: AIProviderID, window: QuotaWindow) -> Color {
        switch window.health {
        case .healthy: return provider.brandColor
        case .warning: return QuotaHealth.warning.color
        case .critical: return QuotaHealth.critical.color
        case .unknown: return labelSecondary
        }
    }

    private func percentColor(for snapshot: ProviderUsageSnapshot, percent: Double?) -> Color {
        if snapshot.isEffectivelyBlocked {
            return QuotaHealth.critical.color
        }
        guard let percent else { return labelSecondary }
        if percent <= 20 { return QuotaHealth.critical.color }
        if percent <= 50 { return QuotaHealth.warning.color }
        return labelPrimary
    }
}

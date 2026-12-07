import AppKit
import SwiftUI
import UsageBarCore

struct MenuBarPopoverView: View {
    let store: UsageStore
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    private var lang: AppLanguage {
        store.preferences.language
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "gauge.with.dots.needle.67percent")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("AI Usage Bar")
                        .font(.system(size: 14, weight: .bold))
                }

                Spacer()

                if store.preferences.useDemoData {
                    Text(L10n.t("演示模式", "Demo", lang: lang))
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.18))
                        .foregroundStyle(.orange)
                        .clipShape(Capsule())
                }

                Picker("", selection: Binding(
                    get: { store.preferences.language },
                    set: { newValue in
                        var copy = store.preferences
                        copy.language = newValue
                        store.preferences = copy
                    }
                )) {
                    Text("中文").tag(AppLanguage.zhHans)
                    Text("EN").tag(AppLanguage.en)
                }
                .pickerStyle(.segmented)
                .frame(width: 82)
                .controlSize(.mini)

                Button {
                    Task { await store.refreshAll() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.borderless)
                .disabled(store.isRefreshing)
                .help(L10n.t("立即刷新所有平台额度", "Refresh all quotas", lang: lang))
            }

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

            Divider()

            VStack(spacing: 8) {
                HStack {
                    Toggle(L10n.t("显示桌面悬浮条", "Show Desktop Bar", lang: lang), isOn: Binding(
                        get: { store.preferences.showDesktopWidget },
                        set: { newValue in
                            var copy = store.preferences
                            copy.showDesktopWidget = newValue
                            store.preferences = copy
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 12))

                    Spacer()

                    Picker("", selection: Binding(
                        get: { store.preferences.widgetLayout },
                        set: { newValue in
                            var copy = store.preferences
                            copy.widgetLayout = newValue
                            store.preferences = copy
                        }
                    )) {
                        Text(L10n.t("横向", "Bar", lang: lang)).tag(DesktopWidgetLayout.horizontalBar)
                        Text(L10n.t("纵向", "Cards", lang: lang)).tag(DesktopWidgetLayout.verticalCards)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 108)
                    .controlSize(.small)
                }

                HStack {
                    Picker(L10n.t("窗口层级", "Level", lang: lang), selection: Binding(
                        get: { store.preferences.windowPlacement },
                        set: { newValue in
                            var copy = store.preferences
                            copy.windowPlacement = newValue
                            store.preferences = copy
                        }
                    )) {
                        Text(L10n.t("置顶悬浮", "Always on Top", lang: lang)).tag(DesktopWindowPlacement.floating)
                        Text(L10n.t("贴附桌面", "Desktop Level", lang: lang)).tag(DesktopWindowPlacement.desktopPinned)
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                }

                HStack {
                    Text(L10n.t("顶部栏样式", "Menu Bar", lang: lang))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { store.preferences.menuBarStyle },
                        set: { newValue in
                            var copy = store.preferences
                            copy.menuBarStyle = newValue
                            copy.showPercentagesInMenuBar = (newValue != .iconOnly)
                            store.preferences = copy
                        }
                    )) {
                        ForEach(MenuBarDisplayStyle.allCases) { style in
                            Text(style.title(language: lang)).tag(style)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .frame(width: 140)
                }
            }

            Divider()

            HStack {
                Button(action: onOpenSettings) {
                    Label(L10n.t("账号与显示设置", "Settings", lang: lang), systemImage: "gearshape")
                        .font(.system(size: 12))
                }
                .buttonStyle(.borderless)

                Spacer()

                Button(L10n.t("退出", "Quit", lang: lang), action: onQuit)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .buttonStyle(.borderless)
            }
        }
        .padding(14)
        .frame(width: 368)
    }
}

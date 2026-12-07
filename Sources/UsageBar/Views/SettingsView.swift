import SwiftUI
import UsageBarCore

struct SettingsView: View {
    let store: UsageStore

    private var lang: AppLanguage {
        store.preferences.language
    }

    var body: some View {
        TabView {
            accountsTab
                .tabItem {
                    Label(L10n.t("账号接入", "Accounts", lang: lang), systemImage: "person.badge.key")
                }

            appearanceTab
                .tabItem {
                    Label(L10n.t("桌面与刷新", "Appearance", lang: lang), systemImage: "macwindow")
                }
        }
        .frame(width: 570, height: 540)
    }

    // MARK: - Accounts Tab

    private var accountsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L10n.t("使用演示数据 (Demo Mode)", "Demo Mode", lang: lang))
                                .font(.system(size: 13, weight: .semibold))
                            Text(L10n.t("关闭后将根据下方各平台配置读取真实 5 小时与周额度", "Turn off to fetch live 5-hour and weekly quotas from your accounts", lang: lang))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { store.preferences.useDemoData },
                            set: { newValue in
                                var copy = store.preferences
                                copy.useDemoData = newValue
                                store.preferences = copy
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }
                    .padding(4)
                }

                ForEach(AIProviderID.allCases) { id in
                    ProviderConfigCard(provider: id, store: store)
                }

                HStack {
                    Spacer()
                    Button {
                        Task { await store.refreshAll() }
                    } label: {
                        Label(L10n.t("立即刷新并验证全部平台", "Refresh All Providers", lang: lang), systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isRefreshing)
                }
            }
            .padding(16)
        }
    }

    // MARK: - Appearance Tab

    private var appearanceTab: some View {
        Form {
            Section(L10n.t("语言 / Language", "Language / 语言", lang: lang)) {
                Picker(L10n.t("界面语言", "Interface Language", lang: lang), selection: binding(\.language)) {
                    ForEach(AppLanguage.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section(L10n.t("桌面悬浮条 (Desktop Usage Bar)", "Desktop Usage Bar", lang: lang)) {
                Toggle(L10n.t("在桌面上显示 Usage Bar", "Show Usage Bar on Desktop", lang: lang), isOn: binding(\.showDesktopWidget))

                Picker(L10n.t("布局样式", "Layout", lang: lang), selection: binding(\.widgetLayout)) {
                    ForEach(DesktopWidgetLayout.allCases) { layout in
                        Text(layout.title(language: lang)).tag(layout)
                    }
                }

                Picker(L10n.t("窗口层级", "Window Level", lang: lang), selection: binding(\.windowPlacement)) {
                    Text(L10n.t("置顶悬浮（写代码时随时可见）", "Always on Top (visible while working)", lang: lang)).tag(DesktopWindowPlacement.floating)
                    Text(L10n.t("贴附桌面（像桌面小组件一样不遮挡窗口）", "Desktop Level (stays behind app windows)", lang: lang)).tag(DesktopWindowPlacement.desktopPinned)
                }

                Toggle(L10n.t("锁定桌面条位置（防止误拖拽）", "Lock Widget Position", lang: lang), isOn: binding(\.lockWidgetPosition))

                HStack {
                    Text(L10n.t("窗口透明度", "Opacity", lang: lang))
                    Slider(value: binding(\.widgetOpacity), in: 0.45...1.0)
                    Text("\(Int(round(store.preferences.widgetOpacity * 100)))%")
                        .font(.caption.monospacedDigit())
                        .frame(width: 38, alignment: .trailing)
                }
            }

            Section(L10n.t("顶部菜单栏与刷新频率", "Menu Bar & Refresh", lang: lang)) {
                Picker(L10n.t("顶部菜单栏样式", "Menu Bar Style", lang: lang), selection: Binding(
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

                Picker(L10n.t("自动刷新间隔", "Refresh Interval", lang: lang), selection: binding(\.refreshIntervalMinutes)) {
                    Text(L10n.t("每 2 分钟", "Every 2 minutes", lang: lang)).tag(2)
                    Text(L10n.t("每 5 分钟（推荐，防 429 限流）", "Every 5 minutes (Recommended)", lang: lang)).tag(5)
                    Text(L10n.t("每 10 分钟", "Every 10 minutes", lang: lang)).tag(10)
                    Text(L10n.t("每 15 分钟", "Every 15 minutes", lang: lang)).tag(15)
                    Text(L10n.t("每 30 分钟", "Every 30 minutes", lang: lang)).tag(30)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<AppPreferences, Value>) -> Binding<Value> {
        Binding(
            get: { store.preferences[keyPath: keyPath] },
            set: { newValue in
                var copy = store.preferences
                copy[keyPath: keyPath] = newValue
                store.preferences = copy
            }
        )
    }
}

private struct ProviderConfigCard: View {
    let provider: AIProviderID
    let store: UsageStore

    private var lang: AppLanguage {
        store.preferences.language
    }

    private var config: ProviderConfiguration {
        store.preferences.configuration(for: provider)
    }

    private var snapshot: ProviderUsageSnapshot {
        store.snapshot(for: provider)
    }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Circle()
                        .fill(provider.brandColor)
                        .frame(width: 8, height: 8)
                    Text(provider.displayName)
                        .font(.system(size: 13, weight: .semibold))
                    Text("· \(provider.subtitle)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { config.authMode },
                        set: { mode in
                            store.updateProviderConfig(provider) { $0.authMode = mode }
                        }
                    )) {
                        ForEach(ProviderAuthMode.supportedModes(for: provider)) { mode in
                            Text(mode.title(language: lang)).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 145)
                }

                if config.authMode == .webLogin {
                    HStack(spacing: 8) {
                        Button {
                            store.openWebLogin(for: provider)
                        } label: {
                            Label(
                                L10n.t("打开 \(provider.displayName) 登录窗口", "Sign in to \(provider.displayName)", lang: lang),
                                systemImage: "person.crop.circle.badge.checkmark"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(provider.brandColor)
                        .controlSize(.small)

                        Button(L10n.t("刷新读取", "Refresh", lang: lang)) {
                            Task { await store.refreshSingle(provider) }
                        }
                        .controlSize(.small)

                        Spacer()

                        Button(L10n.t("退出登录", "Sign Out", lang: lang)) {
                            Task { await store.signOutWebSession(for: provider) }
                        }
                        .controlSize(.small)
                        .foregroundStyle(.secondary)
                    }
                    Text(L10n.t(
                        "在应用内直接登录官方网页账号，登录态保存在本机 WebKit 沙盒中，无需手动找凭证或粘贴 Token。",
                        "Sign in directly in the app. Session cookies stay local in macOS WebKit storage — no manual token copying required.",
                        lang: lang
                    ))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                } else if config.authMode == .localCLI {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(L10n.t("凭证路径:", "Path:", lang: lang))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            TextField(provider.defaultCredentialPath, text: Binding(
                                get: { config.credentialFilePath },
                                set: { path in
                                    store.updateProviderConfig(provider) { $0.credentialFilePath = path }
                                }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                        }

                        let agyInstalled = provider == .gemini && GeminiUsageProvider.locateAgyBinary() != nil
                        let bridgeExists = provider == .gemini && FileManager.default.fileExists(
                            atPath: CredentialLoader.expandPath(GeminiUsageProvider.defaultStatusLineSnapshotPath)
                        )
                        let fileExists = FileManager.default.fileExists(
                            atPath: CredentialLoader.expandPath(config.credentialFilePath)
                        )
                        let keychainExists: Bool = {
                            guard config.allowKeychainFallback else { return false }
                            switch provider {
                            case .claude:
                                return CredentialLoader.hasGenericPassword(service: ClaudeUsageProvider.keychainService)
                            case .gemini:
                                return CredentialLoader.hasGenericPassword(service: GeminiUsageProvider.keychainService)
                            case .chatgpt:
                                return false
                            }
                        }()
                        let detected = agyInstalled || bridgeExists || fileExists || keychainExists
                        HStack(spacing: 5) {
                            Image(systemName: detected ? "checkmark.circle.fill" : "info.circle")
                                .foregroundStyle(detected ? .green : .secondary)
                                .font(.system(size: 11))
                            Text(
                                agyInstalled
                                    ? L10n.t("已检测到官方 Antigravity CLI (agy)", "Detected official Antigravity CLI (agy)", lang: lang)
                                    : (bridgeExists
                                        ? L10n.t("已检测到 Antigravity CLI 同步快照", "Detected Antigravity quota snapshot", lang: lang)
                                        : (fileExists
                                            ? L10n.t("已检测到本地凭证文件", "Local credential file detected", lang: lang)
                                            : (keychainExists
                                                ? L10n.t("已检测到 macOS 钥匙串凭证", "macOS Keychain credential detected", lang: lang)
                                                : cliLoginHint)))
                            )
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            Spacer()
                            Button(L10n.t("测试连接", "Test", lang: lang)) {
                                Task { await store.refreshSingle(provider) }
                            }
                            .controlSize(.mini)
                            if provider == .gemini {
                                Button(L10n.t("登录 Gemini", "Sign in", lang: lang)) {
                                    store.openGeminiCLILogin()
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(provider.brandColor)
                                .controlSize(.mini)
                            }
                        }

                        if provider == .gemini {
                            TextField(
                                L10n.t("可选：付费 GCP Project ID（企业/Standard 版填写）", "Optional: GCP Project ID (Enterprise / Standard)", lang: lang),
                                text: Binding(
                                    get: { config.extraIdentifier },
                                    set: { extra in
                                        store.updateProviderConfig(provider) { $0.extraIdentifier = extra }
                                    }
                                )
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                        }

                        if provider == .claude || provider == .gemini {
                            Toggle(
                                provider == .claude
                                    ? L10n.t("读取 macOS 钥匙串 (Claude Code-credentials)", "Read macOS Keychain (Claude Code-credentials)", lang: lang)
                                    : L10n.t("读取 macOS 钥匙串 (gemini-cli-oauth)", "Read macOS Keychain (gemini-cli-oauth)", lang: lang),
                                isOn: Binding(
                                    get: { config.allowKeychainFallback },
                                    set: { allow in
                                        store.updateProviderConfig(provider) { $0.allowKeychainFallback = allow }
                                    }
                                )
                            )
                            .font(.system(size: 11))
                        }
                    }
                } else if config.authMode == .manualToken {
                    VStack(alignment: .leading, spacing: 6) {
                        SecureField(
                            L10n.t("粘贴 OAuth Access Token（安全保存在本机钥匙串）", "Paste OAuth Access Token (stored in macOS Keychain)", lang: lang),
                            text: Binding(
                                get: { config.manualAccessToken },
                                set: { token in
                                    store.updateProviderConfig(provider) { $0.manualAccessToken = token }
                                }
                            )
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))

                        if provider == .chatgpt || provider == .gemini {
                            TextField(extraFieldPlaceholder, text: Binding(
                                get: { config.extraIdentifier },
                                set: { extra in
                                    store.updateProviderConfig(provider) { $0.extraIdentifier = extra }
                                }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                        }
                    }
                }

                if !store.preferences.useDemoData {
                    if let err = snapshot.state.errorMessage {
                        Text(err)
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                    } else if snapshot.state == .connected {
                        let summaryParts: [String] = [
                            snapshot.fiveHourWindow.map {
                                L10n.t("5h 剩 \(TimeFormatting.formatPercent($0.remainingPercent))", "5h: \(TimeFormatting.formatPercent($0.remainingPercent)) left", lang: lang)
                            },
                            snapshot.weeklyWindow.map {
                                L10n.t("周剩 \(TimeFormatting.formatPercent($0.remainingPercent))", "Weekly: \(TimeFormatting.formatPercent($0.remainingPercent)) left", lang: lang)
                            }
                        ].compactMap { $0 }
                        let summarySuffix = summaryParts.isEmpty ? "" : " · " + summaryParts.joined(separator: " · ")
                        if snapshot.isEffectivelyBlocked {
                            Text(L10n.t("已连接（当前已达限额不可用）\(summarySuffix)", "Connected (Limit Reached)\(summarySuffix)", lang: lang))
                                .font(.system(size: 11))
                                .foregroundStyle(QuotaHealth.critical.color)
                        } else {
                            Text(L10n.t("已连接\(summarySuffix)", "Connected\(summarySuffix)", lang: lang))
                                .font(.system(size: 11))
                                .foregroundStyle(.green)
                        }
                    }
                }
            }
            .padding(4)
        }
    }

    private var cliLoginHint: String {
        switch provider {
        case .chatgpt:
            return L10n.t("未检测到文件，可运行 `codex login` 或切换「应用内登录」", "Not found. Run `codex login` or switch to In-App Login.", lang: lang)
        case .claude:
            return L10n.t("未检测到文件，可运行 `claude` 登录或切换「应用内登录」", "Not found. Run `claude` or switch to In-App Login.", lang: lang)
        case .gemini:
            return L10n.t("未检测到 Antigravity CLI (`agy`)，安装并登录即可自动读取", "Install & sign in to Antigravity CLI (`agy`) for personal accounts.", lang: lang)
        }
    }

    private var extraFieldPlaceholder: String {
        switch provider {
        case .chatgpt:
            return L10n.t("可选：ChatGPT-Account-Id（多 Workspace 账号可填）", "Optional: ChatGPT-Account-Id", lang: lang)
        case .gemini:
            return L10n.t("可选：Google Cloud Project ID（留空则自动识别）", "Optional: Google Cloud Project ID", lang: lang)
        case .claude:
            return ""
        }
    }
}

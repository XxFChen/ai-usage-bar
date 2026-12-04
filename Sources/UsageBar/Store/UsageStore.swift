import Foundation
import Observation
import UsageBarCore

@MainActor
@Observable
final class UsageStore {
    private static let prefsStorageKey = "UsageBar.AppPreferences.v3"

    var preferences: AppPreferences {
        didSet {
            savePreferences()
            onPreferencesChanged?(preferences)
            restartRefreshLoop()
        }
    }

    var snapshots: [AIProviderID: ProviderUsageSnapshot] = [:]
    var isRefreshing: Bool = false
    var now: Date = Date()
    var lastRefreshDate: Date?

    var onPreferencesChanged: ((AppPreferences) -> Void)?

    private let service: UsageService
    private var refreshTask: Task<Void, Never>?
    private var clockTask: Task<Void, Never>?

    init(service: UsageService = UsageService()) {
        self.service = service
        self.preferences = Self.loadPreferences()
        if preferences.useDemoData {
            self.snapshots = DemoUsageGenerator.snapshots(now: Date())
            self.lastRefreshDate = Date()
        } else {
            for id in AIProviderID.allCases {
                self.snapshots[id] = ProviderUsageSnapshot(provider: id, state: .loading)
            }
        }
        startClockLoop()
        restartRefreshLoop()
    }

    func snapshot(for id: AIProviderID) -> ProviderUsageSnapshot {
        snapshots[id] ?? ProviderUsageSnapshot(provider: id, state: .unconfigured)
    }

    func updateProviderConfig(_ id: AIProviderID, mutate: (inout ProviderConfiguration) -> Void) {
        var copy = preferences
        var config = copy.configuration(for: id)
        mutate(&config)
        copy.providers[id] = config
        preferences = copy
    }

    func openWebLogin(for id: AIProviderID) {
        if id == .gemini {
            openGeminiCLILogin()
            return
        }
        guard id == .chatgpt || id == .claude else { return }
        if preferences.useDemoData || preferences.configuration(for: id).authMode != .webLogin {
            var copy = preferences
            copy.useDemoData = false
            var cfg = copy.configuration(for: id)
            cfg.authMode = .webLogin
            copy.providers[id] = cfg
            preferences = copy
        }
        WebSessionManager.shared.presentLogin(for: id, language: preferences.language) { [weak self] snapshot in
            guard let self else { return }
            self.snapshots[id] = snapshot
            self.lastRefreshDate = Date()
            self.now = Date()
        }
    }

    func openGeminiCLILogin() {
        var copy = preferences
        copy.useDemoData = false
        var cfg = copy.configuration(for: .gemini)
        cfg.authMode = .localCLI
        cfg.allowKeychainFallback = true
        copy.providers[.gemini] = cfg
        preferences = copy

        let script = """
        tell application "Terminal"
            activate
            do script "export PATH=$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH; agy"
        end tell
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        try? process.run()

        // Poll gently for 2 minutes so the desktop bar updates automatically right after Google login finishes.
        Task { [weak self] in
            for _ in 0..<40 {
                try? await Task.sleep(for: .seconds(3))
                guard let self else { return }
                await self.refreshSingle(.gemini)
                if self.snapshot(for: .gemini).state == .connected {
                    return
                }
            }
        }
    }

    func signOutWebSession(for id: AIProviderID) async {
        await WebSessionManager.shared.signOut(provider: id)
        snapshots[id] = ProviderUsageSnapshot(
            provider: id,
            state: .error("已退出 \(id.displayName)，请点击「立即登录」")
        )
    }

    func refreshSingle(_ id: AIProviderID) async {
        let currentNow = Date()
        now = currentNow
        let config = preferences.configuration(for: id)

        if config.authMode == .webLogin {
            do {
                let snapshot = try await WebSessionManager.shared.fetchUsage(for: id, now: currentNow)
                snapshots[id] = snapshot
            } catch let err as ProviderFetchError {
                mergeOrStoreError(id: id, message: err.localizedDescription, now: currentNow)
            } catch {
                mergeOrStoreError(id: id, message: error.localizedDescription, now: currentNow)
            }
            return
        }

        var singlePrefs = preferences
        singlePrefs.useDemoData = false
        for other in AIProviderID.allCases where other != id {
            var cfg = singlePrefs.configuration(for: other)
            cfg.authMode = .disabled
            singlePrefs.providers[other] = cfg
        }
        let fetched = await service.fetchAll(preferences: singlePrefs, now: currentNow)
        if let updated = fetched[id] {
            applySnapshot(id: id, newSnapshot: updated)
        }
    }

    func refreshAll() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let currentNow = Date()
        now = currentNow

        if preferences.useDemoData {
            snapshots = DemoUsageGenerator.snapshots(now: currentNow)
            lastRefreshDate = currentNow
            return
        }

        // Partition web-session providers (which run on MainActor via WKWebView) from HTTP/CLI providers.
        var nonWebPrefs = preferences
        var webProviders: [AIProviderID] = []
        for id in AIProviderID.allCases {
            var cfg = nonWebPrefs.configuration(for: id)
            if cfg.authMode == .webLogin {
                webProviders.append(id)
                cfg.authMode = .disabled
                nonWebPrefs.providers[id] = cfg
            }
        }

        let fetchedHTTP = await service.fetchAll(preferences: nonWebPrefs, now: currentNow)
        for (id, snap) in fetchedHTTP where !webProviders.contains(id) {
            applySnapshot(id: id, newSnapshot: snap)
        }

        for id in webProviders {
            do {
                let snap = try await WebSessionManager.shared.fetchUsage(for: id, now: currentNow)
                snapshots[id] = snap
            } catch let err as ProviderFetchError {
                mergeOrStoreError(id: id, message: err.localizedDescription, now: currentNow)
            } catch {
                mergeOrStoreError(id: id, message: error.localizedDescription, now: currentNow)
            }
        }

        lastRefreshDate = currentNow
    }

    private func applySnapshot(id: AIProviderID, newSnapshot: ProviderUsageSnapshot) {
        if case let .error(message) = newSnapshot.state {
            mergeOrStoreError(id: id, message: message, now: newSnapshot.lastUpdated ?? Date())
        } else {
            snapshots[id] = newSnapshot
        }
    }

    private func mergeOrStoreError(id: AIProviderID, message: String, now: Date) {
        if let previous = snapshots[id],
           previous.state == .connected,
           (previous.fiveHourWindow != nil || previous.weeklyWindow != nil) {
            var merged = previous
            merged.state = .error(message)
            snapshots[id] = merged
        } else {
            snapshots[id] = ProviderUsageSnapshot(
                provider: id,
                state: .error(message),
                lastUpdated: now
            )
        }
    }

    func menuBarTitle() -> String {
        guard preferences.showPercentagesInMenuBar else { return "" }
        let parts = AIProviderID.allCases.compactMap { id -> String? in
            let config = preferences.configuration(for: id)
            if !preferences.useDemoData && config.authMode == .disabled {
                return nil
            }
            let snap = snapshot(for: id)
            if let value = snap.fiveHourWindow?.remainingPercent ?? snap.weeklyWindow?.remainingPercent {
                return "\(id.shortCode) \(Int(round(value)))%"
            }
            return "\(id.shortCode) --"
        }
        return parts.joined(separator: " · ")
    }

    private func startClockLoop() {
        clockTask?.cancel()
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled else { break }
                self?.now = Date()
            }
        }
    }

    private func restartRefreshLoop() {
        refreshTask?.cancel()
        let intervalMinutes = max(1, preferences.refreshIntervalMinutes)
        refreshTask = Task { [weak self] in
            await self?.refreshAll()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(intervalMinutes * 60))
                guard !Task.isCancelled else { break }
                await self?.refreshAll()
            }
        }
    }

    // MARK: - Persistence

    private func savePreferences() {
        var sanitized = preferences
        for id in AIProviderID.allCases {
            if var config = sanitized.providers[id] {
                AppKeychain.saveToken(config.manualAccessToken, for: id)
                config.manualAccessToken = ""
                sanitized.providers[id] = config
            }
        }
        if let data = try? JSONEncoder().encode(sanitized) {
            UserDefaults.standard.set(data, forKey: Self.prefsStorageKey)
        }
    }

    private static func loadPreferences() -> AppPreferences {
        var loaded: AppPreferences
        if let data = UserDefaults.standard.data(forKey: prefsStorageKey),
           let decoded = try? JSONDecoder().decode(AppPreferences.self, from: data) {
            loaded = decoded
        } else {
            loaded = AppPreferences()
        }
        for id in AIProviderID.allCases {
            var config = loaded.configuration(for: id)
            config.manualAccessToken = AppKeychain.loadToken(for: id)
            loaded.providers[id] = config
        }
        return loaded
    }
}

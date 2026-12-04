import AppKit
import Foundation
import SwiftUI
import UsageBarCore
@preconcurrency import WebKit

@MainActor
final class WebSessionManager: NSObject {
    static let shared = WebSessionManager()

    private static let safariUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    private var backgroundWebViews: [AIProviderID: WKWebView] = [:]
    private var loginControllers: [AIProviderID: LoginWindowController] = [:]

    private override init() {
        super.init()
    }

    func presentLogin(
        for provider: AIProviderID,
        language: AppLanguage = .zhHans,
        onConnected: @escaping @MainActor (ProviderUsageSnapshot) -> Void
    ) {
        guard provider == .chatgpt || provider == .claude else { return }

        if let existing = loginControllers[provider] {
            existing.show()
            return
        }

        let controller = LoginWindowController(
            provider: provider,
            language: language,
            userAgent: Self.safariUserAgent,
            fetchAction: { [weak self] webView in
                guard let self else { return nil }
                return try? await self.evaluateQuotaFetch(in: webView, provider: provider, now: Date())
            },
            onConnected: { snapshot in
                onConnected(snapshot)
            },
            onClosed: { [weak self] in
                DispatchQueue.main.async {
                    self?.loginControllers[provider] = nil
                }
            }
        )
        loginControllers[provider] = controller
        controller.show()
    }

    func fetchUsage(for provider: AIProviderID, now: Date = Date()) async throws -> ProviderUsageSnapshot {
        guard provider == .chatgpt || provider == .claude else {
            throw ProviderFetchError.missingCredentials("该平台暂不支持应用内网页登录")
        }

        let webView = try await ensureBackgroundWebView(for: provider)
        return try await evaluateQuotaFetch(in: webView, provider: provider, now: now)
    }

    func signOut(provider: AIProviderID) async {
        backgroundWebViews[provider] = nil
        let store = WKWebsiteDataStore.default()
        let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        let domains: [String] = {
            switch provider {
            case .chatgpt: return ["chatgpt.com", "openai.com"]
            case .claude: return ["claude.ai", "anthropic.com"]
            case .gemini: return ["gemini.google.com", "google.com"]
            }
        }()
        let matching = records.filter { record in
            domains.contains { record.displayName.lowercased().contains($0) }
        }
        if !matching.isEmpty {
            await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: matching)
        }
    }

    // MARK: - Background WebView Lifecycle

    private func originURL(for provider: AIProviderID) -> URL {
        switch provider {
        case .chatgpt: return URL(string: "https://chatgpt.com/")!
        case .claude: return URL(string: "https://claude.ai/")!
        case .gemini: return URL(string: "https://gemini.google.com/")!
        }
    }

    private func ensureBackgroundWebView(for provider: AIProviderID) async throws -> WKWebView {
        if let existing = backgroundWebViews[provider],
           let host = existing.url?.host,
           host.contains(provider == .chatgpt ? "chatgpt.com" : "claude.ai") {
            return existing
        }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 960, height: 680), configuration: config)
        webView.customUserAgent = Self.safariUserAgent

        let loader = NavigationWaiter()
        webView.navigationDelegate = loader
        webView.load(URLRequest(url: originURL(for: provider)))
        try await loader.waitForFinish(timeoutSeconds: 18)
        webView.navigationDelegate = nil

        backgroundWebViews[provider] = webView
        return webView
    }

    // MARK: - JavaScript Quota Fetch inside Authenticated Origin

    private func evaluateQuotaFetch(
        in webView: WKWebView,
        provider: AIProviderID,
        now: Date
    ) async throws -> ProviderUsageSnapshot {
        switch provider {
        case .chatgpt:
            return try await fetchChatGPTInWebView(webView, now: now)
        case .claude:
            return try await fetchClaudeInWebView(webView, now: now)
        case .gemini:
            throw ProviderFetchError.missingCredentials("Gemini 请使用本地 CLI 或手动 Token")
        }
    }

    private func fetchChatGPTInWebView(_ webView: WKWebView, now: Date) async throws -> ProviderUsageSnapshot {
        let script = """
        const sessionResp = await fetch('https://chatgpt.com/api/auth/session', {
            method: 'GET',
            credentials: 'include',
            headers: { 'Accept': 'application/json' }
        });
        if (!sessionResp.ok) {
            return JSON.stringify({ error: 'not_logged_in', status: sessionResp.status });
        }
        const session = await sessionResp.json();
        const token = session && session.accessToken;
        if (!token) {
            return JSON.stringify({ error: 'not_logged_in', status: 401 });
        }
        const accountId = (session.account && session.account.id) || '';
        const headers = {
            'Authorization': 'Bearer ' + token,
            'Accept': 'application/json'
        };
        if (accountId) {
            headers['ChatGPT-Account-Id'] = accountId;
        }
        const usageResp = await fetch('https://chatgpt.com/backend-api/wham/usage', {
            method: 'GET',
            credentials: 'include',
            headers
        });
        const text = await usageResp.text();
        return JSON.stringify({ status: usageResp.status, body: text });
        """

        guard let rawResult = try await webView.callAsyncJavaScript(
            script,
            arguments: [:],
            in: nil,
            contentWorld: .page
        ) as? String,
              let wrapperData = rawResult.data(using: .utf8),
              let wrapper = try? JSONSerialization.jsonObject(with: wrapperData) as? [String: Any] else {
            throw ProviderFetchError.invalidResponse
        }

        if let errorTag = wrapper["error"] as? String, errorTag == "not_logged_in" {
            throw ProviderFetchError.missingCredentials("尚未登录 ChatGPT，请点击「立即登录」")
        }

        let status = wrapper["status"] as? Int ?? 0
        let body = wrapper["body"] as? String ?? ""
        switch status {
        case 200...299:
            return try ChatGPTUsageProvider.parseUsageResponse(
                data: Data(body.utf8),
                now: now,
                sourceDescription: "网页登录"
            )
        case 401, 403:
            throw ProviderFetchError.missingCredentials("ChatGPT 登录态已失效，请重新点击「立即登录」")
        case 429:
            throw ProviderFetchError.rateLimited(retryAfterSeconds: nil)
        default:
            throw ProviderFetchError.httpError(statusCode: status, message: String(body.prefix(160)))
        }
    }

    private func fetchClaudeInWebView(_ webView: WKWebView, now: Date) async throws -> ProviderUsageSnapshot {
        let script = """
        const orgResp = await fetch('https://claude.ai/api/organizations', {
            method: 'GET',
            credentials: 'include',
            headers: { 'Accept': 'application/json' }
        });
        if (!orgResp.ok) {
            return JSON.stringify({ error: 'not_logged_in', status: orgResp.status });
        }
        const orgs = await orgResp.json();
        if (!Array.isArray(orgs) || orgs.length === 0) {
            return JSON.stringify({ error: 'not_logged_in', status: 401 });
        }
        const preferred = orgs.find(o => Array.isArray(o.capabilities) && o.capabilities.includes('chat')) || orgs[0];
        const orgId = preferred.uuid;
        const usageResp = await fetch('https://claude.ai/api/organizations/' + encodeURIComponent(orgId) + '/usage', {
            method: 'GET',
            credentials: 'include',
            headers: { 'Accept': 'application/json' }
        });
        const text = await usageResp.text();
        return JSON.stringify({
            status: usageResp.status,
            body: text,
            orgName: preferred.name || ''
        });
        """

        guard let rawResult = try await webView.callAsyncJavaScript(
            script,
            arguments: [:],
            in: nil,
            contentWorld: .page
        ) as? String,
              let wrapperData = rawResult.data(using: .utf8),
              let wrapper = try? JSONSerialization.jsonObject(with: wrapperData) as? [String: Any] else {
            throw ProviderFetchError.invalidResponse
        }

        if let errorTag = wrapper["error"] as? String, errorTag == "not_logged_in" {
            throw ProviderFetchError.missingCredentials("尚未登录 Claude，请点击「立即登录」")
        }

        let status = wrapper["status"] as? Int ?? 0
        let body = wrapper["body"] as? String ?? ""
        switch status {
        case 200...299:
            return try ClaudeUsageProvider.parseUsageResponse(
                data: Data(body.utf8),
                now: now,
                sourceDescription: "网页登录"
            )
        case 401, 403:
            throw ProviderFetchError.missingCredentials("Claude 登录态已失效，请重新点击「立即登录」")
        case 429:
            throw ProviderFetchError.rateLimited(retryAfterSeconds: nil)
        default:
            throw ProviderFetchError.httpError(statusCode: status, message: String(body.prefix(160)))
        }
    }
}

// MARK: - Navigation Waiter

@MainActor
private final class NavigationWaiter: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, Error>?
    private var timeoutTask: Task<Void, Never>?

    func waitForFinish(timeoutSeconds: Double) async throws {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            self.timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                self?.finish(with: .success(()))
            }
        }
    }

    private func finish(with result: Result<Void, Error>) {
        timeoutTask?.cancel()
        timeoutTask = nil
        guard let cont = continuation else { return }
        continuation = nil
        cont.resume(with: result)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(with: .success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(with: .failure(ProviderFetchError.networkError(error.localizedDescription)))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(with: .failure(ProviderFetchError.networkError(error.localizedDescription)))
    }
}

// MARK: - Interactive Login Window

@MainActor
private final class LoginWindowController: NSObject, NSWindowDelegate, WKUIDelegate {
    let provider: AIProviderID
    let language: AppLanguage
    private let window: NSWindow
    private let webView: WKWebView
    private let statusLabel = NSTextField(labelWithString: "")
    private let fetchAction: @MainActor (WKWebView) async -> ProviderUsageSnapshot?
    private let onConnected: @MainActor (ProviderUsageSnapshot) -> Void
    private let onClosed: @MainActor () -> Void
    private var pollTask: Task<Void, Never>?
    private var popupWindows: [NSWindow] = []
    private var hasCompleted = false

    init(
        provider: AIProviderID,
        language: AppLanguage,
        userAgent: String,
        fetchAction: @escaping @MainActor (WKWebView) async -> ProviderUsageSnapshot?,
        onConnected: @escaping @MainActor (ProviderUsageSnapshot) -> Void,
        onClosed: @escaping @MainActor () -> Void
    ) {
        self.provider = provider
        self.language = language
        self.fetchAction = fetchAction
        self.onConnected = onConnected
        self.onClosed = onClosed

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        self.webView = WKWebView(frame: .zero, configuration: config)
        self.webView.customUserAgent = userAgent

        self.window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 740),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        super.init()

        window.title = L10n.t("登录 \(provider.displayName) — AI Usage Bar", "Sign in to \(provider.displayName) — AI Usage Bar", lang: language)
        window.isReleasedWhenClosed = false
        window.center()
        window.delegate = self
        webView.uiDelegate = self

        setupLayout()

        let startURL: URL = (provider == .chatgpt)
            ? URL(string: "https://chatgpt.com/")!
            : URL(string: "https://claude.ai/")!
        webView.load(URLRequest(url: startURL))
        startAutoDetectLoop()
    }

    private func setupLayout() {
        let container = NSView()

        let bar = NSView()
        bar.wantsLayer = true
        bar.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        statusLabel.stringValue = L10n.t(
            "请在下方登录你的 \(provider.displayName) 账号，登录成功后会自动读取额度并关闭窗口",
            "Sign in to \(provider.displayName) below. Quota will sync and close this window automatically.",
            lang: language
        )
        statusLabel.font = .systemFont(ofSize: 12, weight: .medium)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail

        let checkButton = NSButton(
            title: L10n.t("我已登录，立即读取额度", "I'm Signed In — Fetch Quota", lang: language),
            target: self,
            action: #selector(handleManualCheck)
        )
        checkButton.bezelStyle = .rounded
        checkButton.controlSize = .small

        let reloadButton = NSButton(
            title: L10n.t("刷新", "Reload", lang: language),
            target: self,
            action: #selector(handleReload)
        )
        reloadButton.bezelStyle = .rounded
        reloadButton.controlSize = .small

        let stack = NSStackView(views: [statusLabel, reloadButton, checkButton])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(stack)

        bar.translatesAutoresizingMaskIntoConstraints = false
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(bar)
        container.addSubview(webView)

        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: container.topAnchor),
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 44),

            stack.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -14),
            stack.centerYAnchor.constraint(equalTo: bar.centerYAnchor),

            webView.topAnchor.constraint(equalTo: bar.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        window.contentView = container
    }

    func show() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func handleReload() {
        webView.reload()
    }

    @objc private func handleManualCheck() {
        statusLabel.stringValue = "正在检测登录状态并读取额度..."
        Task { await attemptDetect(manual: true) }
    }

    private func startAutoDetectLoop() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, let self, !self.hasCompleted else { break }
                await self.attemptDetect(manual: false)
            }
        }
    }

    private func attemptDetect(manual: Bool) async {
        guard !hasCompleted else { return }
        let expectedHost = provider == .chatgpt ? "chatgpt.com" : "claude.ai"
        guard let host = webView.url?.host, host.contains(expectedHost) else {
            if manual {
                statusLabel.stringValue = "请先完成跳转回到 \(expectedHost) 页面后再点击检测"
            }
            return
        }

        if let snapshot = await fetchAction(webView),
           snapshot.state == .connected {
            hasCompleted = true
            pollTask?.cancel()
            pollTask = nil
            statusLabel.stringValue = "登录成功，已读取真实额度！"
            closeAllPopups()
            onConnected(snapshot)
            window.orderOut(nil)
            window.close()
        } else if manual {
            statusLabel.stringValue = "尚未检测到完整登录态，请确认已进入对话主页后再试"
        }
    }

    private func closeAllPopups() {
        let currentPopups = popupWindows
        popupWindows.removeAll()
        for popup in currentPopups {
            popup.orderOut(nil)
            popup.close()
        }
    }

    func windowWillClose(_ notification: Notification) {
        pollTask?.cancel()
        pollTask = nil
        closeAllPopups()
        webView.uiDelegate = nil
        window.delegate = nil
        onClosed()
    }

    // Support OAuth popups (e.g., Sign in with Google / Apple) cleanly inside a child window.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let popupWebView = WKWebView(frame: NSRect(x: 0, y: 0, width: 540, height: 680), configuration: configuration)
        popupWebView.customUserAgent = webView.customUserAgent
        popupWebView.uiDelegate = self

        let popup = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 680),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        popup.title = "第三方账号授权登录"
        popup.isReleasedWhenClosed = false
        popup.contentView = popupWebView
        popup.center()
        popup.makeKeyAndOrderFront(nil)
        popupWindows.append(popup)
        return popupWebView
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let idx = popupWindows.firstIndex(where: { $0.contentView === webView }) {
            let popup = popupWindows.remove(at: idx)
            popup.orderOut(nil)
            popup.close()
        }
    }
}

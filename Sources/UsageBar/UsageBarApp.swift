import AppKit
import SwiftUI
import UsageBarCore

@MainActor
final class AppCoordinator: NSObject, NSApplicationDelegate {
    let store = UsageStore()
    private var desktopController: DesktopPanelController?
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let controller = DesktopPanelController(store: store) { [weak self] in
            self?.openSettings()
        }
        self.desktopController = controller
        store.onPreferencesChanged = { [weak controller] prefs in
            controller?.apply(preferences: prefs)
        }
        controller.apply(preferences: store.preferences)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func openSettings() {
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 520),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.t("AI Usage Bar 设置", "AI Usage Bar Settings", lang: store.preferences.language)
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = NSHostingView(rootView: SettingsView(store: store))
        self.settingsWindow = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func quitApp() {
        NSApp.terminate(nil)
    }
}

@main
struct UsageBarApp: App {
    @NSApplicationDelegateAdaptor(AppCoordinator.self) private var coordinator

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(
                store: coordinator.store,
                onOpenSettings: { coordinator.openSettings() },
                onQuit: { coordinator.quitApp() }
            )
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                let title = coordinator.store.menuBarTitle()
                if !title.isEmpty {
                    Text(title)
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                }
            }
        }
        .menuBarExtraStyle(.window)
    }
}

import AppKit
import SwiftUI
import UsageBarCore

@MainActor
final class DesktopPanelController: NSObject, NSWindowDelegate {
    private static let originXKey = "UsageBar.DesktopWidget.OriginX"
    private static let originYKey = "UsageBar.DesktopWidget.OriginY"

    private var panel: NSPanel?
    private let store: UsageStore
    private let onOpenSettings: () -> Void

    init(store: UsageStore, onOpenSettings: @escaping () -> Void) {
        self.store = store
        self.onOpenSettings = onOpenSettings
        super.init()
    }

    func apply(preferences: AppPreferences) {
        if preferences.showDesktopWidget {
            ensurePanel()
            updatePanelProperties(preferences: preferences)
            panel?.orderFrontRegardless()
        } else {
            panel?.orderOut(nil)
        }
    }

    private func ensurePanel() {
        if panel != nil { return }

        let rootView = DesktopWidgetView(
            store: store,
            onOpenSettings: onOpenSettings,
            onHideWidget: { [weak self] in
                guard let self else { return }
                var copy = self.store.preferences
                copy.showDesktopWidget = false
                self.store.preferences = copy
            }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.sizingOptions = [.preferredContentSize]

        let initialSize = hostingView.fittingSize
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // SwiftUI renders soft shadow
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = hostingView
        panel.delegate = self

        positionPanel(panel, size: initialSize)
        self.panel = panel
    }

    private func updatePanelProperties(preferences: AppPreferences) {
        guard let panel else { return }

        panel.isMovableByWindowBackground = !preferences.lockWidgetPosition

        switch preferences.windowPlacement {
        case .floating:
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        case .desktopPinned:
            // Sit just above the desktop wallpaper / icons so it behaves like a desktop widget.
            let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
            panel.level = NSWindow.Level(rawValue: desktopLevel)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        }

        if let hosting = panel.contentView as? NSHostingView<DesktopWidgetView> {
            hosting.layoutSubtreeIfNeeded()
            let targetSize = hosting.fittingSize
            if targetSize.width > 50 && targetSize.height > 40 {
                let currentFrame = panel.frame
                // Anchor top-right corner when switching between horizontal & vertical layouts.
                let newOriginX = currentFrame.maxX - targetSize.width
                let newOriginY = currentFrame.maxY - targetSize.height
                let clamped = clampOrigin(
                    NSPoint(x: newOriginX, y: newOriginY),
                    size: targetSize,
                    in: panel.screen ?? NSScreen.main
                )
                panel.setFrame(NSRect(origin: clamped, size: targetSize), display: true, animate: true)
            }
        }
    }

    private func positionPanel(_ panel: NSPanel, size: NSSize) {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.originXKey) != nil,
           defaults.object(forKey: Self.originYKey) != nil {
            let saved = NSPoint(
                x: defaults.double(forKey: Self.originXKey),
                y: defaults.double(forKey: Self.originYKey)
            )
            let clamped = clampOrigin(saved, size: size, in: screen)
            panel.setFrameOrigin(clamped)
        } else {
            let defaultOrigin = NSPoint(
                x: visible.maxX - size.width - 20,
                y: visible.maxY - size.height - 20
            )
            panel.setFrameOrigin(defaultOrigin)
        }
    }

    private func clampOrigin(_ origin: NSPoint, size: NSSize, in screen: NSScreen?) -> NSPoint {
        guard let visible = screen?.visibleFrame else { return origin }
        let x = min(max(origin.x, visible.minX + 8), max(visible.minX + 8, visible.maxX - size.width - 8))
        let y = min(max(origin.y, visible.minY + 8), max(visible.minY + 8, visible.maxY - size.height - 8))
        return NSPoint(x: x, y: y)
    }

    func windowDidMove(_ notification: Notification) {
        guard let origin = panel?.frame.origin else { return }
        UserDefaults.standard.set(origin.x, forKey: Self.originXKey)
        UserDefaults.standard.set(origin.y, forKey: Self.originYKey)
    }
}

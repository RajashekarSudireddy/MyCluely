import AppKit
import SwiftUI

/// Owns the standard app windows. Session actions remain with the caller.
@MainActor
public final class AppWindowCoordinator: NSObject, NSWindowDelegate {
    public private(set) var mainWindow: NSWindow?
    public private(set) var settingsWindow: NSWindow?

    private let mainContent: () -> AnyView
    private let settingsContent: () -> AnyView
    private let onMainClose: () -> Void

    public init(
        mainContent: @escaping () -> AnyView,
        settingsContent: @escaping () -> AnyView,
        onMainClose: @escaping () -> Void
    ) {
        self.mainContent = mainContent
        self.settingsContent = settingsContent
        self.onMainClose = onMainClose
        super.init()
    }

    public func showMainWindow() {
        let window: NSWindow
        if let mainWindow {
            window = mainWindow
        } else {
            window = makeWindow(
                title: "MyCluely",
                size: NSSize(width: 1020, height: 720),
                minimumSize: NSSize(width: 760, height: 520),
                autosaveName: "MyCluelyMainWindow",
                content: mainContent()
            )
            window.collectionBehavior = [.fullScreenPrimary]
            mainWindow = window
        }
        show(window)
    }

    public func showSettingsWindow() {
        let window: NSWindow
        if let settingsWindow {
            window = settingsWindow
        } else {
            window = makeWindow(
                title: "MyCluely Settings",
                size: NSSize(width: 420, height: 640),
                minimumSize: NSSize(width: 400, height: 400),
                autosaveName: "MyCluelySettingsWindow",
                content: settingsContent()
            )
            settingsWindow = window
        }
        show(window)
    }

    public func closeSettingsWindow() {
        settingsWindow?.close()
    }

    public func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === mainWindow else { return }
        onMainClose()
    }

    private func makeWindow(
        title: String,
        size: NSSize,
        minimumSize: NSSize,
        autosaveName: NSWindow.FrameAutosaveName,
        content: AnyView
    ) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(srgbRed: 17.0 / 255.0, green: 19.0 / 255.0, blue: 24.0 / 255.0, alpha: 1.0)
        window.isReleasedWhenClosed = false
        window.level = .normal
        window.contentMinSize = minimumSize
        window.delegate = self
        window.contentView = NSHostingView(rootView: content)
        if !window.setFrameUsingName(autosaveName) {
            window.center()
        }
        window.setFrameAutosaveName(autosaveName)
        return window
    }

    private func show(_ window: NSWindow) {
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

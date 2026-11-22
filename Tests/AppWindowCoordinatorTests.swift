import AppKit
import Darwin
import SwiftUI

@MainActor
private final class WindowTestAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            await AppWindowCoordinatorTestsRunner.runTests()
            NSApp.terminate(nil)
        }
    }
}

@MainActor
private final class WindowTestEvents {
    private var observers: [NSObjectProtocol] = []
    private(set) var events: [String] = []
    private(set) var miniatureTransitions = 0

    init(window: NSWindow) {
        for name in [NSWindow.willMiniaturizeNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didDeminiaturizeNotification, NSWindow.didBecomeKeyNotification,
                     NSWindow.didResignKeyNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] notification in
                MainActor.assumeIsolated {
                    self?.events.append("\(notification.name.rawValue): miniaturized=\(window.isMiniaturized), visible=\(window.isVisible), key=\(window.isKeyWindow)")
                    if notification.name == NSWindow.didMiniaturizeNotification && window.isMiniaturized {
                        self?.miniatureTransitions += 1
                    }
                }
            })
        }
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: NSApp, queue: .main) { [weak self] notification in
                MainActor.assumeIsolated {
                    self?.events.append(notification.name.rawValue)
                }
            })
        }
    }

    func stop() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
    }
}

@main
struct AppWindowCoordinatorTestsRunner {
    @MainActor
    static func check(_ condition: Bool, _ message: String) {
        guard condition else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    @MainActor
    static func observeUntil(_ condition: () -> Bool, timeout: TimeInterval = 5) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return condition()
    }

    @MainActor
    static func waitUntil(_ condition: () -> Bool, _ message: String) async {
        check(await observeUntil(condition), message)
    }

    @MainActor
    static func waitForStableMainWindow(_ window: NSWindow, application: NSApplication) async {
        let deadline = Date().addingTimeInterval(5)
        var stableSamples = 0
        while stableSamples < 3 && Date() < deadline {
            // Close/show sends work to WindowServer and Dock. Give NSApp.run
            // time to process that work before asking for a new native action.
            try? await Task.sleep(nanoseconds: 100_000_000)
            if application.isActive && window.isKeyWindow && window.isMainWindow && window.isVisible {
                stableSamples += 1
            } else {
                stableSamples = 0
            }
        }
        check(stableSamples == 3, "Keep the main window active and stable before native controls")
    }

    @MainActor
    static func main() {
        let application = NSApplication.shared
        let delegate = WindowTestAppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) {
            _ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
        }
    }

    @MainActor
    static func runTests() async {
        let application = NSApplication.shared
        let externalMinimize = CommandLine.arguments.count >= 3 && CommandLine.arguments[2] == "--external-minimize"
        check(application.activationPolicy() == .regular, "Use the standard macOS app activation policy")
        let mainMenu = NSMenu()
        let applicationItem = NSMenuItem()
        let applicationMenu = NSMenu()
        applicationMenu.addItem(withTitle: "Quit Window Tests", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        applicationItem.submenu = applicationMenu
        mainMenu.addItem(applicationItem)
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)
        application.mainMenu = mainMenu
        application.windowsMenu = windowMenu

        var mainContentCount = 0
        var settingsContentCount = 0
        var mainCloseCount = 0
        let coordinator = AppWindowCoordinator(
            mainContent: {
                mainContentCount += 1
                return AnyView(Text("Offline main window fixture"))
            },
            settingsContent: {
                settingsContentCount += 1
                return AnyView(Text("Offline settings window fixture"))
            },
            onMainClose: { mainCloseCount += 1 }
        )
        defer {
            coordinator.mainWindow?.orderOut(nil)
            coordinator.settingsWindow?.orderOut(nil)
            application.setActivationPolicy(.prohibited)
        }

        check(coordinator.mainWindow == nil && coordinator.settingsWindow == nil, "Create windows only when requested")
        check(mainContentCount == 0 && settingsContentCount == 0, "Do not create content before a window is requested")
        coordinator.closeSettingsWindow()
        check(mainCloseCount == 0, "Closing absent Settings must have no session action")

        coordinator.showMainWindow()
        guard let mainWindow = coordinator.mainWindow else {
            check(false, "Create the main window")
            return
        }
        check(mainWindow.isVisible, "Show the main window")
        check(mainWindow.styleMask.contains([.titled, .closable, .miniaturizable, .resizable]), "Use standard main window controls")
        check(!mainWindow.styleMask.contains(.nonactivatingPanel), "Use an activating main window")
        check(mainWindow.level == .normal, "Use the normal main window level")
        check(mainWindow.contentMinSize == NSSize(width: 760, height: 520), "Set the main window minimum size")
        check(mainWindow.contentRect(forFrameRect: mainWindow.frame).size.width >= 760 && mainWindow.contentRect(forFrameRect: mainWindow.frame).size.height >= 520, "Respect the main window minimum content bounds")
        check(mainWindow.collectionBehavior.contains(.fullScreenPrimary), "Support a primary full-screen main window")
        check(!mainWindow.isReleasedWhenClosed, "Retain the main window after close")
        check(mainWindow.standardWindowButton(.closeButton)?.isHidden == false, "Show the main close button")
        check(mainWindow.standardWindowButton(.miniaturizeButton)?.isHidden == false, "Show the main minimize button")
        check(mainWindow.standardWindowButton(.zoomButton)?.isHidden == false, "Show the main zoom button")
        check(settingsContentCount == 0 && coordinator.settingsWindow == nil, "Main window display must not create Settings")
        check(mainCloseCount == 0, "Main window display must have no session action")

        coordinator.showMainWindow()
        check(coordinator.mainWindow === mainWindow && mainContentCount == 1, "Reuse one main window and one content view")
        check(mainCloseCount == 0, "Repeated main window display must have no session action")

        coordinator.showSettingsWindow()
        guard let settingsWindow = coordinator.settingsWindow else {
            check(false, "Create the Settings window")
            return
        }
        check(settingsWindow !== mainWindow, "Use a separate Settings window")
        check(settingsWindow.isVisible && mainWindow.isVisible, "Keep the main window visible when Settings opens")
        check(settingsWindow.styleMask.contains([.titled, .closable, .resizable]), "Use standard Settings window controls")
        check(settingsWindow.level == .normal, "Use the normal Settings window level")
        check(settingsWindow.contentMinSize == NSSize(width: 400, height: 400), "Set the Settings window minimum size")
        check(!settingsWindow.collectionBehavior.contains(.fullScreenPrimary), "Keep Settings out of full-screen primary behavior")
        check(!settingsWindow.isReleasedWhenClosed, "Retain Settings after close")
        coordinator.showSettingsWindow()
        check(coordinator.settingsWindow === settingsWindow && settingsContentCount == 1, "Reuse one Settings window and one content view")
        check(mainCloseCount == 0, "Settings display must have no session action")
        coordinator.closeSettingsWindow()
        check(!settingsWindow.isVisible && mainWindow.isVisible, "Close Settings independently")
        check(mainCloseCount == 0, "Settings close must not stop the session")

        let auxiliaryHUDPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 120),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        auxiliaryHUDPanel.isFloatingPanel = true
        auxiliaryHUDPanel.level = .floating
        auxiliaryHUDPanel.isReleasedWhenClosed = false
        check(!auxiliaryHUDPanel.styleMask.contains(.closable), "Floating HUD panel omits standard closable mask")
        auxiliaryHUDPanel.orderFront(nil)
        auxiliaryHUDPanel.orderOut(nil)
        coordinator.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: auxiliaryHUDPanel))
        check(mainWindow.isVisible && mainCloseCount == 0, "Hiding or closing an auxiliary floating panel must not close Main or stop the session")

        mainWindow.performClose(nil)
        check(!mainWindow.isVisible && mainCloseCount == 1, "Main close must invoke the session stop action once")
        check(coordinator.mainWindow === mainWindow, "Keep the closed main window available for reopening")
        coordinator.showMainWindow()
        check(mainWindow.isVisible && mainContentCount == 1, "Reopen the retained main window")
        check(mainCloseCount == 1, "Reopening the closed main window must have no session action")

        coordinator.showSettingsWindow()
        check(settingsWindow.isVisible && settingsContentCount == 1, "Reopen the retained Settings window")
        mainWindow.performClose(nil)
        check(!mainWindow.isVisible && settingsWindow.isVisible, "Main close must not close Settings")
        check(mainCloseCount == 2, "Each main close must invoke one session stop action")
        settingsWindow.performClose(nil)
        check(!settingsWindow.isVisible && mainCloseCount == 2, "The Settings close button must not invoke the main close action")

        coordinator.showMainWindow()
        let nativeEvents = WindowTestEvents(window: mainWindow)
        defer { nativeEvents.stop() }
        if externalMinimize {
            // Publish the running app only after all lifecycle checks finish and
            // the observer can record a real native minimize transition.
            if CommandLine.arguments.count >= 4 {
                do {
                    try Data("\(Bundle.main.bundlePath)\n".utf8).write(
                        to: URL(fileURLWithPath: CommandLine.arguments[3]), options: .atomic
                    )
                } catch {
                    check(false, "Write the external window test manifest")
                }
            }
            FileHandle.standardOutput.write(Data("READY: external native minimize input\n".utf8))
        } else {
            await waitForStableMainWindow(mainWindow, application: application)
            mainWindow.performMiniaturize(nil)
        }
        let minimized = await observeUntil(
            { mainWindow.isMiniaturized && nativeEvents.miniatureTransitions == 1 },
            timeout: externalMinimize ? 180 : 5
        )
        if !minimized {
            print("Native control diagnostics: active=\(application.isActive), key=\(mainWindow.isKeyWindow), main=\(mainWindow.isMainWindow), visible=\(mainWindow.isVisible), miniaturized=\(mainWindow.isMiniaturized), miniaturizable=\(mainWindow.isMiniaturizable), buttonEnabled=\(mainWindow.standardWindowButton(.miniaturizeButton)?.isEnabled == true), modifiers=\(NSEvent.modifierFlags.rawValue)")
            for event in nativeEvents.events { print(event) }
        }
        check(minimized, "Minimize the main window through AppKit")
        check(mainCloseCount == 2, "Minimize must not stop the session")
        coordinator.showMainWindow()
        await waitUntil({ !mainWindow.isMiniaturized && mainWindow.isVisible }, "Reopen a minimized main window")
        check(coordinator.mainWindow === mainWindow && mainContentCount == 1, "Reuse the minimized main window")
        check(mainCloseCount == 2, "Reopen must have no session action")

        if CommandLine.arguments.count >= 2 {
            do {
                try Data("PASS\n".utf8).write(to: URL(fileURLWithPath: CommandLine.arguments[1]), options: .atomic)
            } catch {
                check(false, "Write the native test completion result")
            }
        }
        print("PASS: standard main window controls, lazy singleton windows, minimize/reopen, close callbacks, independent Settings")
    }
}

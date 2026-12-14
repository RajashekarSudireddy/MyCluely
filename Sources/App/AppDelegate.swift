import AppKit
import Carbon.HIToolbox
import SwiftUI
import Combine

private let hotKeySignature: OSType = 0x4D43_4C59 // 'MCLY'
private let pauseHotKeyIdentifier: UInt32 = 1
private let hudHotKeyIdentifier: UInt32 = 2

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    private var hudWindow: FloatingHUDWindow?
    private var statusItem: NSStatusItem?
    private var currentHUD: FloatingHUDWindow? { FloatingHUDWindow.shared ?? FloatingHUDWindow.current }
    private let statusMenu = NSMenu()
    private weak var windowMenuToggleHUDItem: NSMenuItem?
    private lazy var session = ListeningSessionController.shared
    private var subscriptions = Set<AnyCancellable>()
    private var isTerminating = false
    private var keyboardMonitor: Any?
    private var hotKeyEventHandler: EventHandlerRef?
    private var pauseHotKeyRef: EventHotKeyRef?
    private var hudHotKeyRef: EventHotKeyRef?
    private var lastGlobalPauseHotKeyUptime: TimeInterval = 0
    private var lastGlobalHUDHotKeyUptime: TimeInterval = 0
    private lazy var windows: AppWindowCoordinator = AppWindowCoordinator(
        mainContent: { [weak self] in
            AnyView(MainWindowView(
                appState: .shared,
                session: .shared,
                onShowHUD: { [weak self] in self?.toggleHUD() },
                onOpenSettings: { [weak self] in self?.openSettings() }
            ))
        },
        settingsContent: { [weak self] in
            AnyView(SettingsWindowView(appState: .shared, onClose: { [weak self] in self?.windows.closeSettingsWindow() }))
        },
        onMainClose: { [weak self] in
            self?.stopListening()
            self?.currentHUD?.orderOut(nil)
        }
    )
    
    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        
        let state = AppState.shared
        state.onSessionConfigurationChange = { [weak self] in self?.session.configurationChanged() }
        state.onListeningToggleRequested = { [weak self] in self?.togglePauseHearing() }
        state.onSessionStopRequested = { [weak self] in self?.session.stop() }
        state.onSettingsRequested = { [weak self] in self?.openSettings() }
        state.onSpeechPreferenceChange = { spoken in
            GeminiLiveClient.shared.shouldSpeakAnswers = spoken
            OpenAILiveClient.shared.shouldSpeakAnswers = spoken
        }
        state.onManualQuestionRequested = { [weak self] prompt in
            self?.handleManualQuestion(prompt)
        }
        session.$phase.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateStatusMenu() }
        }.store(in: &subscriptions)
        setupMainMenu()
        setupStatusItem()
        windows.showMainWindow()
        
        // Listen for authentication state changes
        AuthManager.shared.onAuthStateChanged = { [weak self] isAuthenticated in
            let ownerChanged = AppState.shared.synchronizeAuthentication()
            if ownerChanged || !isAuthenticated {
                self?.windows.closeSettingsWindow()
                self?.currentHUD?.orderOut(nil)
            }
            if !isAuthenticated { self?.stopListening() }
            self?.updateStatusMenu()
        }
        
        registerKeyboardShortcuts()
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !isTerminating else { return false }
        windows.showMainWindow()
        return true
    }
    
    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        isTerminating = true
        session.beginShutdown()
        Task { @MainActor in
            await session.waitUntilSettled()
            await AuthManager.shared.waitForPendingCloudSync(timeoutSeconds: 2.5)
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    public func applicationWillTerminate(_ notification: Notification) {
        removeKeyboardMonitor()
        stopListening()
    }
    
    // MARK: - Main Menu (Enables Cmd+C, Cmd+V, Cmd+X, Cmd+A in TextFields)
    private func setupMainMenu() {
        let mainMenu = NSMenu()
        
        // App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About MyCluely", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        let settings = appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Hide MyCluely", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Quit MyCluely", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        let closeItem = fileMenu.addItem(withTitle: "Close", action: #selector(closeKeyWindow), keyEquivalent: "w")
        closeItem.target = self
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)
        
        // Edit Menu (Essential for paste, copy, cut, undo, select all)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)
        
        // Window Menu (Standard macOS Minimize and Navigation)
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.delegate = self
        let minimize = windowMenu.addItem(withTitle: "Minimize", action: #selector(minimizeKeyWindow), keyEquivalent: "m")
        minimize.target = self
        let main = windowMenu.addItem(withTitle: "Show Main Window", action: #selector(showMainWindow), keyEquivalent: "1")
        main.target = self
        let toggleItem = NSMenuItem(
            title: currentHUD?.isVisible == true ? "Minimize HUD" : "Show Floating HUD",
            action: #selector(toggleHUD),
            keyEquivalent: "H"
        )
        toggleItem.keyEquivalentModifierMask = [.command, .shift]
        toggleItem.target = self
        windowMenu.addItem(toggleItem)
        windowMenuToggleHUDItem = toggleItem
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)
        NSApp.windowsMenu = windowMenu

        let sessionItem = NSMenuItem()
        let sessionMenu = NSMenu(title: "Session")
        let start = sessionMenu.addItem(withTitle: "Start / Pause / Resume", action: #selector(togglePauseHearing), keyEquivalent: "p")
        start.keyEquivalentModifierMask = [.command, .shift]
        start.target = self
        let stop = sessionMenu.addItem(withTitle: "Stop Listening", action: #selector(stopListening), keyEquivalent: "")
        stop.target = self
        sessionMenu.addItem(NSMenuItem.separator())
        let copyAnswer = sessionMenu.addItem(withTitle: "Copy Latest Answer", action: #selector(copyLatestAnswer), keyEquivalent: "c")
        copyAnswer.keyEquivalentModifierMask = [.command, .shift]
        copyAnswer.target = self
        sessionItem.submenu = sessionMenu
        mainMenu.insertItem(sessionItem, at: 3)

        NSApp.mainMenu = mainMenu
    }
    
    // MARK: - Status Bar Menu
    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "ear.and.waveform", accessibilityDescription: "MyCluely")
        }
        statusMenu.delegate = self
        item.menu = statusMenu
        self.statusItem = item
        updateStatusMenu()
    }
    
    // MARK: - NSMenuDelegate
    public func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === statusMenu {
            updateStatusMenu()
        } else {
            windowMenuToggleHUDItem?.title = (currentHUD?.isVisible == true) ? "Minimize HUD" : "Show Floating HUD"
        }
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard !isTerminating else { return false }
        if menuItem.action == #selector(togglePauseHearing) {
            return AuthManager.shared.isAuthenticated && session.phase != .starting && session.phase != .stopping
        }
        if menuItem.action == #selector(stopListening) {
            return session.phase != .stopped && session.phase != .stopping
        }
        if menuItem.action == #selector(copyLatestAnswer) {
            return AuthManager.shared.isAuthenticated && !(AppState.shared.activeQA?.answer.isEmpty ?? true)
        }
        if menuItem.action == #selector(closeKeyWindow) {
            return (NSApp.keyWindow is FloatingHUDWindow) || (NSApp.keyWindow?.styleMask.contains(.closable) == true)
        }
        if menuItem.action == #selector(minimizeKeyWindow) {
            return (NSApp.keyWindow is FloatingHUDWindow)
                || (NSApp.keyWindow?.styleMask.contains(.miniaturizable) == true)
                || (currentHUD?.isVisible == true && NSApp.keyWindow == nil)
        }
        return true
    }
    
    private func updateStatusMenu() {
        let isHUDVisible = (currentHUD?.isVisible == true)
        windowMenuToggleHUDItem?.title = isHUDVisible ? "Minimize HUD" : "Show Floating HUD"
        statusMenu.removeAllItems()
        
        let titleItem = NSMenuItem(title: "MyCluely", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        statusMenu.addItem(titleItem)
        let main = NSMenuItem(title: "Show Main Window", action: #selector(showMainWindow), keyEquivalent: "1")
        main.target = self
        statusMenu.addItem(main)
        
        // Locked / Unauthenticated State
        guard AuthManager.shared.isAuthenticated else {
            let lockedItem = NSMenuItem(title: "🔒 Application Locked", action: nil, keyEquivalent: "")
            lockedItem.isEnabled = false
            statusMenu.addItem(lockedItem)
            
            statusMenu.addItem(NSMenuItem.separator())
            
            let unlockItem = NSMenuItem(title: "Sign In / Unlock...", action: #selector(showUnlockHUD), keyEquivalent: "u")
            unlockItem.keyEquivalentModifierMask = [.command]
            unlockItem.target = self
            statusMenu.addItem(unlockItem)
            
            let toggleHUDItem = NSMenuItem(
                title: isHUDVisible ? "Minimize HUD" : "Show Floating HUD",
                action: #selector(toggleHUD),
                keyEquivalent: "h"
            )
            toggleHUDItem.keyEquivalentModifierMask = [.command, .shift]
            toggleHUDItem.target = self
            statusMenu.addItem(toggleHUDItem)

            statusMenu.addItem(NSMenuItem.separator())
            
            let quitItem = NSMenuItem(title: "Quit MyCluely", action: #selector(quitApp), keyEquivalent: "q")
            quitItem.target = self
            statusMenu.addItem(quitItem)
            return
        }
        
        // Authenticated State
        if let user = AuthManager.shared.currentUser {
            let providerTag = user.authProvider == .google ? "Google" : "Email"
            let userItem = NSMenuItem(title: "👤 \(user.displayName) (\(providerTag))", action: nil, keyEquivalent: "")
            userItem.isEnabled = false
            statusMenu.addItem(userItem)
        }
        
        let statusTitle: String
        switch session.phase {
        case .stopped: statusTitle = "Status: Stopped"
        case .starting: statusTitle = "Status: Starting"
        case .listening: statusTitle = "Status: Listening"
        case .paused: statusTitle = "Status: Paused"
        case .stopping: statusTitle = "Status: Stopping"
        }
        let statusItem = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        statusMenu.addItem(statusItem)
        
        statusMenu.addItem(NSMenuItem.separator())
        
        let togglePauseItem = NSMenuItem(
            title: !AppState.shared.isListening ? "Start Hearing" : (AppState.shared.isPaused ? "Resume Hearing" : "Pause Hearing"),
            action: #selector(togglePauseHearing),
            keyEquivalent: "p"
        )
        togglePauseItem.keyEquivalentModifierMask = [.command, .shift]
        togglePauseItem.target = self
        statusMenu.addItem(togglePauseItem)
        
        let toggleHUDItem = NSMenuItem(
            title: isHUDVisible ? "Minimize HUD" : "Show Floating HUD",
            action: #selector(toggleHUD),
            keyEquivalent: "h"
        )
        toggleHUDItem.keyEquivalentModifierMask = [.command, .shift]
        toggleHUDItem.target = self
        statusMenu.addItem(toggleHUDItem)
        
        let stop = NSMenuItem(title: "Stop Listening", action: #selector(stopListening), keyEquivalent: "")
        stop.target = self
        statusMenu.addItem(stop)

        statusMenu.addItem(NSMenuItem.separator())
        
        let settingsItem = NSMenuItem(title: "Settings...", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        statusMenu.addItem(settingsItem)
        
        let signOutItem = NSMenuItem(title: "Sign Out", action: #selector(handleSignOut), keyEquivalent: "")
        signOutItem.target = self
        statusMenu.addItem(signOutItem)
        
        statusMenu.addItem(NSMenuItem.separator())
        
        let quitItem = NSMenuItem(title: "Quit MyCluely", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        statusMenu.addItem(quitItem)
    }
    
    @objc private func showUnlockHUD() {
        windows.showMainWindow()
        updateStatusMenu()
    }

    @objc private func showMainWindow() {
        guard !isTerminating else { return }
        windows.showMainWindow()
    }
    
    @objc private func handleSignOut() {
        guard !AuthManager.shared.isDeletingAccount else { return }
        Task { @MainActor [weak self] in
            await AppState.shared.signOutAsync()
            self?.showUnlockHUD()
        }
    }
    
    @objc private func togglePauseHearing() {
        guard !isTerminating else { return }
        guard AuthManager.shared.isAuthenticated else { windows.showMainWindow(); return }
        switch session.phase {
        case .stopped: session.start()
        case .listening, .paused: session.togglePause()
        case .starting, .stopping: return
        }
        updateStatusMenu()
    }
    
    @objc private func toggleHUD() {
        guard !isTerminating else { return }
        if hudWindow == nil { hudWindow = FloatingHUDWindow(appState: .shared) }
        currentHUD?.toggleVisibility()
        updateStatusMenu()
    }

    @objc private func minimizeHUD() {
        currentHUD?.minimizeWindow()
        updateStatusMenu()
    }

    @objc private func minimizeKeyWindow() {
        if let hud = NSApp.keyWindow as? FloatingHUDWindow {
            hud.minimizeWindow()
        } else if let keyWindow = NSApp.keyWindow, keyWindow.styleMask.contains(.miniaturizable) {
            keyWindow.performMiniaturize(nil)
        } else if let hud = currentHUD, hud.isVisible {
            hud.minimizeWindow()
        }
        updateStatusMenu()
    }

    @objc private func closeKeyWindow() {
        if let hud = NSApp.keyWindow as? FloatingHUDWindow {
            hud.minimizeWindow()
            updateStatusMenu()
        } else if let keyWindow = NSApp.keyWindow, keyWindow.styleMask.contains(.closable) {
            keyWindow.performClose(nil)
        }
    }

    @objc private func stopListening() {
        session.stop()
        updateStatusMenu()
    }

    @objc private func copyLatestAnswer() {
        guard let answer = AppState.shared.activeQA?.answer, !answer.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(answer, forType: .string)
    }

    private func handleManualQuestion(_ prompt: String) {
        let state = AppState.shared
        guard state.isAuthenticated else { return }
        if !session.allowsManualAnswerGeneration {
            // Cloud Live owns the turn while connected: route typed follow-up directly over WebSocket.
            if session.phase == .listening || session.phase == .paused {
                let qaID = UUID()
                let sent: Bool
                let modelLabel: String
                switch state.aiProvider {
                case .gemini:
                    sent = GeminiLiveClient.shared.sendTextPrompt(prompt, qaID: qaID)
                    modelLabel = GeminiLiveClient.displayLabel(for: state.geminiLiveModel)
                case .openAI:
                    sent = OpenAILiveClient.shared.sendTextPrompt(prompt, qaID: qaID)
                    modelLabel = state.openAIModelName == "gpt-live-1.1" ? "OpenAI GPT Live 1.1" : state.openAIModelName
                case .openRouter:
                    sent = false
                    modelLabel = state.openRouterModelName
                }
                if sent {
                    if state.activeQA != nil {
                        state.dismissActiveQA()
                    }
                    state.activeQA = QAItem(
                        id: qaID,
                        question: prompt,
                        answer: "",
                        status: .generating,
                        providerLabel: modelLabel,
                        sourceLabel: "Manual Ask"
                    )
                    return
                }
                state.permissionMessage = "Cloud Live is still connecting. Wait a moment or pause/stop to ask via REST."
            }
            return
        }
        if state.activeQA != nil {
            state.dismissActiveQA()
        }
        let providerLabel: String = state.usesOpenRouterAnswers
            ? AnswerService.providerDisplayLabel(for: state.openRouterModelName, backend: .openRouter)
            : AnswerService.providerDisplayLabel(for: state.modelName, backend: .gemini)
        let item = QAItem(
            question: prompt,
            answer: "",
            status: .generating,
            providerLabel: providerLabel,
            sourceLabel: "Manual Ask"
        )
        state.activeQA = item
        AnswerService.shared.generateAnswer(for: item)
    }
    
    @objc private func openSettings() {
        guard !isTerminating else { return }
        guard AuthManager.shared.isAuthenticated else {
            showUnlockHUD()
            return
        }
        windows.showSettingsWindow()
        updateStatusMenu()
    }
    
    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
    
    // MARK: - Global & Local Keyboard Shortcuts
    fileprivate func handleGlobalHotKey(id: UInt32) {
        let now = ProcessInfo.processInfo.systemUptime
        switch id {
        case pauseHotKeyIdentifier:
            lastGlobalPauseHotKeyUptime = now
            togglePauseHearing()
        case hudHotKeyIdentifier:
            lastGlobalHUDHotKeyUptime = now
            toggleHUD()
        default:
            break
        }
    }

    private func registerGlobalHotKeys() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let callback: EventHandlerUPP = { _, event, _ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr, hotKeyID.signature == hotKeySignature else {
                return OSStatus(eventNotHandledErr)
            }
            let identifier = hotKeyID.id
            Task { @MainActor in
                (NSApp.delegate as? AppDelegate)?.handleGlobalHotKey(id: identifier)
            }
            return noErr
        }
        if InstallEventHandler(GetApplicationEventTarget(), callback, 1, &eventSpec, nil, &hotKeyEventHandler) == noErr {
            let modifiers = UInt32(cmdKey | shiftKey)
            let pauseID = EventHotKeyID(signature: hotKeySignature, id: pauseHotKeyIdentifier)
            _ = RegisterEventHotKey(UInt32(kVK_ANSI_P), modifiers, pauseID, GetApplicationEventTarget(), 0, &pauseHotKeyRef)
            let hudID = EventHotKeyID(signature: hotKeySignature, id: hudHotKeyIdentifier)
            _ = RegisterEventHotKey(UInt32(kVK_ANSI_H), modifiers, hudID, GetApplicationEventTarget(), 0, &hudHotKeyRef)
        }
    }

    private func registerKeyboardShortcuts() {
        removeKeyboardMonitor()
        registerGlobalHotKeys()
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let key = event.charactersIgnoringModifiers?.lowercased()
            let now = ProcessInfo.processInfo.systemUptime
            // Cmd + Shift + P: Toggle pause (skip if already handled by Carbon global hotkey)
            if modifiers == [.command, .shift] && key == "p" {
                if let self, now - self.lastGlobalPauseHotKeyUptime >= 0.15 {
                    self.togglePauseHearing()
                }
                return nil
            }
            // Cmd + Shift + H: Toggle HUD (skip if already handled by Carbon global hotkey)
            if modifiers == [.command, .shift] && key == "h" {
                if let self, now - self.lastGlobalHUDHotKeyUptime >= 0.15 {
                    self.toggleHUD()
                }
                return nil
            }
            // Cmd + Shift + C: Copy latest active AI answer to clipboard
            if modifiers == [.command, .shift] && key == "c",
               let answer = AppState.shared.activeQA?.answer, !answer.isEmpty {
                self?.copyLatestAnswer()
                return nil
            }
            // Cmd + M: Hide a HUD; standard windows use their native menu command.
            if modifiers == [.command] && key == "m" && NSApp.keyWindow is FloatingHUDWindow {
                self?.minimizeKeyWindow()
                return nil
            }
            // Cmd + W: Hide a HUD without closing the main window or stopping the active session.
            if modifiers == [.command] && key == "w" && NSApp.keyWindow is FloatingHUDWindow {
                self?.closeKeyWindow()
                return nil
            }
            return event
        }
    }

    private func removeKeyboardMonitor() {
        if let keyboardMonitor {
            NSEvent.removeMonitor(keyboardMonitor)
            self.keyboardMonitor = nil
        }
        if let pauseHotKeyRef {
            _ = UnregisterEventHotKey(pauseHotKeyRef)
            self.pauseHotKeyRef = nil
        }
        if let hudHotKeyRef {
            _ = UnregisterEventHotKey(hudHotKeyRef)
            self.hudHotKeyRef = nil
        }
        if let hotKeyEventHandler {
            _ = RemoveEventHandler(hotKeyEventHandler)
            self.hotKeyEventHandler = nil
        }
    }
}

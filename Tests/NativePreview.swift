import AppKit
import SwiftUI

private final class PreviewCredentials: CredentialStore, @unchecked Sendable {
    private var values: [String: Data] = [:]
    func read(_ key: String) throws -> Data? { values[key] }
    func write(_ key: String, data: Data) throws { values[key] = data }
    func remove(_ key: String) throws { values.removeValue(forKey: key) }
}

/// Uses in-memory credentials and fake capture. It never connects to a provider.
@MainActor
private final class NativePreviewDelegate: NSObject, NSApplicationDelegate {
    private let suiteName = "com.mycluely.preview." + UUID().uuidString
    private var state: AppState!
    private var session: ListeningSessionController!
    private var windows: AppWindowCoordinator!
    private var hud: FloatingHUDWindow?
    private let fixtureKey = ["preview", "fixture"].joined(separator: "-")

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            do { try await setup() }
            catch {
                FileHandle.standardError.write(Data("FAIL: Native preview setup.\n".utf8))
                NSApp.terminate(nil)
            }
        }
    }

    private func setup() async throws {
        let defaults = UserDefaults(suiteName: suiteName)!
        let manager = AuthManager(storage: AuthStorage(defaults: defaults, credentials: PreviewCredentials()), updatesAppState: false)
        state = AppState(authManager: manager, defaults: defaults)
        try seedAccount()
        session = ListeningSessionController(dependencies: .init(
            ownerSessionID: { [weak self] in
                guard let state = self?.state, state.isAuthenticated else { return nil }
                return state.authManager.sessionID
            },
            configuration: { [weak self] in
                guard let state = self?.state else { return .init() }
                return .init(audioSource: state.audioSource, answeringMode: state.answeringMode, aiProvider: state.aiProvider, geminiAPIKey: state.apiKey, openAIAPIKey: state.openAIApiKey, geminiLiveModel: state.geminiLiveModel, openAIModelName: state.openAIModelName, restModelName: state.modelName)
            },
            authorize: { _ in },
            startCapture: { _ in },
            stopCapture: {},
            startEngine: { [weak self] _ in self?.state.liveStreamingStatus = "Preview session" },
            stopEngines: {},
            setPaused: { _ in },
            stateChanged: { [weak self] phase, error in
                self?.state.isListening = phase == .listening || phase == .paused
                self?.state.isPaused = phase == .paused
                self?.state.permissionMessage = error
            }
        ))
        state.onSessionConfigurationChange = { [weak self] in self?.session.configurationChanged() }
        state.onSessionStopRequested = { [weak self] in self?.session.stop() }
        state.onListeningToggleRequested = { [weak self] in
            guard let self else { return }
            switch self.session.phase {
            case .stopped: self.session.start()
            case .listening, .paused: self.session.togglePause()
            case .starting, .stopping: break
            }
        }
        state.onSettingsRequested = { [weak self] in self?.windows.showSettingsWindow() }
        state.onManualQuestionRequested = { [weak self] prompt in
            guard let self else { return }
            let item = QAItem(question: prompt, answer: "", status: .generating, providerLabel: "Gemini 4 Live", sourceLabel: "Manual Ask")
            self.state.activeQA = item
            self.generatePreviewAnswer(item)
        }
        windows = AppWindowCoordinator(
            mainContent: { [weak self] in self?.mainView() ?? AnyView(EmptyView()) },
            settingsContent: { [weak self] in
                guard let self else { return AnyView(EmptyView()) }
                return AnyView(SettingsWindowView(appState: self.state, onClose: { [weak self] in self?.windows.closeSettingsWindow() }))
            },
            onMainClose: { [weak self] in self?.session.stop() }
        )
        installMenu()
        seedAnswers()
        windows.showMainWindow()
        if CommandLine.arguments.count > 1 {
            let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            session.start()
            await session.waitUntilSettled()
            try await snapshot(mainView(), size: NSSize(width: 1020, height: 720), name: "live-default", output: output)
            try await snapshot(mainView(), size: NSSize(width: 760, height: 520), name: "live-minimum", output: output)
            try await snapshot(mainView(destination: .recentAnswers), size: NSSize(width: 1020, height: 720), name: "recent-answers", output: output)
            try await snapshot(mainView(destination: .floatingHUD), size: NSSize(width: 1020, height: 720), name: "floating-hud-view", output: output)
            try await snapshot(mainView(destination: .settings), size: NSSize(width: 1020, height: 720), name: "main-settings", output: output)
            try await snapshot(AnyView(SettingsWindowView(appState: state, onClose: {})), size: NSSize(width: 420, height: 640), name: "settings", output: output)
            state.aiProvider = .openRouter
            try await snapshot(AnyView(SettingsWindowView(appState: state, onClose: {})), size: NSSize(width: 420, height: 640), name: "settings-openrouter", output: output)
            state.aiProvider = .gemini
            try await snapshotHUD(name: "hud-full", expectedWidth: 440, output: output)
            state.isPillMode = true
            try await snapshotHUD(name: "hud-pill", expectedWidth: 340, output: output)
            state.isPillMode = false
            session.stop()
            await session.waitUntilSettled()
            state.apiKey = ""
            try await snapshot(mainView(), size: NSSize(width: 1020, height: 720), name: "api-key", output: output)
            state.signOut()
            try await snapshot(mainView(), size: NSSize(width: 1020, height: 720), name: "sign-in", output: output)
            try seedAccount()
            seedAnswers()
            windows.showMainWindow()
            print("PASS: Native preview rendered live, minimum size, history, floating HUD view, main settings, Settings, HUD, key setup, and sign-in.")
            try Data("PASS\n".utf8).write(to: output.deletingLastPathComponent().appendingPathComponent("result.txt"), options: .atomic)
            if !CommandLine.arguments.contains("--interactive") { NSApp.terminate(nil) }
        }
    }

    private func seedAccount() throws {
        try state.authManager.authenticateWithGoogle(identity: GoogleUserIdentity(
            email: ["preview", "example.invalid"].joined(separator: "@"), displayName: "Preview Account", subjectId: "preview-subject"
        ))
        try state.authManager.saveGeminiApiKey(fixtureKey)
        try state.authManager.saveOpenAIApiKey(fixtureKey)
        state.apiKey = fixtureKey
        state.openAIApiKey = fixtureKey
    }

    private func seedAnswers() {
        state.audioLevel = 0.55
        state.sessionStartedAt = Date().addingTimeInterval(-134)
        state.liveTranscript = "We need one controller for the audio session. How can we stop pending work when the main window closes?"
        state.activeQA = QAItem(
            question: "How does this app stop audio safely?",
            answer: "One session controller owns the audio pipeline. Stop invalidates queued work before cleanup. Both interfaces use the same session.",
            status: .completed,
            providerLabel: "Gemini 4 Live",
            sourceLabel: "System + Mic"
        )
        state.history = [
            QAItem(
                question: "What happens when I close the main window?",
                answer: """
Audio capture stops and pending requests are invalidated via the session epoch. The app remains available in the Dock, and reopening the window does not restart capture.

```swift
func stopSession() {
    epoch.invalidate()
    audioManager.stopCapture()
    sessionController.stop()
}
```
""",
                status: .completed,
                isBookmarked: true,
                providerLabel: "Gemini 4 Live",
                sourceLabel: "System + Mic"
            ),
            QAItem(
                question: "Can I use the floating HUD?",
                answer: "The compact HUD provides access to the shared listening session while you work in another app.",
                status: .completed,
                providerLabel: "Gemini 3.8 Flash",
                sourceLabel: "Microphone"
            )
        ]
    }

    private func mainView(destination: MainWindowView.Destination? = nil) -> AnyView {
        AnyView(MainWindowView(
            appState: state, session: session,
            onShowHUD: { [weak self] in
                guard let self else { return }
                if self.hud == nil {
                    self.hud = FloatingHUDWindow(appState: self.state, onGenerateAnswer: { [weak self] item in self?.generatePreviewAnswer(item) })
                }
                (FloatingHUDWindow.shared ?? FloatingHUDWindow.current)?.toggleVisibility()
            },
            onOpenSettings: { [weak self] in self?.windows.showSettingsWindow() },
            onGenerateAnswer: { [weak self] item in self?.generatePreviewAnswer(item) },
            initialDestination: destination
        ))
    }

    private func generatePreviewAnswer(_ item: QAItem) {
        guard session.allowsManualAnswerGeneration else { return }
        var updated = item
        updated.answer = "This is a local preview response. No audio or provider request was used."
        updated.status = .completed
        state.activeQA = updated
    }

    private func snapshot(_ content: AnyView, size: NSSize, name: String, output: URL) async throws {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Preview: " + name
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(srgbRed: 17.0 / 255.0, green: 19.0 / 255.0, blue: 24.0 / 255.0, alpha: 1.0)
        let host = NSHostingView(rootView: content.environment(\.colorScheme, .dark).environment(\.controlActiveState, .active))
        host.sizingOptions = []
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(nanoseconds: 250_000_000)
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw CocoaError(.fileWriteUnknown) }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: output.appendingPathComponent(name + ".png"))
        window.close()
    }

    private func snapshotHUD(name: String, expectedWidth: CGFloat, output: URL) async throws {
        let window = FloatingHUDWindow(appState: state, onGenerateAnswer: { _ in })
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(nanoseconds: 500_000_000)
        guard window.frame.width == expectedWidth, window.frame.height >= 52, window.frame.height <= 680,
              let host = window.contentView,
              let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw CocoaError(.fileWriteUnknown) }
        if state.isPillMode && window.frame.height != 52 { throw CocoaError(.fileWriteUnknown) }
        if !state.isPillMode && window.frame.height <= 52 { throw CocoaError(.fileWriteUnknown) }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: output.appendingPathComponent(name + ".png"))
        window.orderOut(nil)
    }

    private func installMenu() {
        let menu = NSMenu()
        let item = NSMenuItem()
        let appMenu = NSMenu(title: "MyCluely Preview")
        appMenu.addItem(withTitle: "Quit Preview", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = appMenu
        menu.addItem(item)
        NSApp.mainMenu = menu
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        windows?.showMainWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
        if let identifier = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: identifier) }
    }
}

@main
private struct NativePreviewRunner {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = NativePreviewDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { _ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv) }
    }
}

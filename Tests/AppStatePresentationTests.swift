import Foundation
import Darwin

private final class PresentationCredentialStore: CredentialStore, @unchecked Sendable {
    private var values: [String: Data] = [:]
    var failWrites = false
    private(set) var writeCount = 0

    func read(_ key: String) throws -> Data? { values[key] }
    func write(_ key: String, data: Data) throws {
        if failWrites { throw CredentialStorageError.unavailable }
        values[key] = data
        writeCount += 1
    }
    func remove(_ key: String) throws { values.removeValue(forKey: key) }
}

@MainActor
private final class MockSensitiveClipboard: SensitiveClipboard {
    private(set) var changeCount: Int = 0
    private(set) var stringValue: String?
    private(set) var clearCount: Int = 0

    @discardableResult
    func writeString(_ text: String) -> Int {
        stringValue = text
        changeCount += 1
        return changeCount
    }

    func simulateExternalCopy(_ text: String) {
        stringValue = text
        changeCount += 1
    }

    func clear() {
        stringValue = nil
        changeCount += 1
        clearCount += 1
    }
}

@MainActor
private final class PresentationFixture {
    let suiteName = "com.mycluely.presentation-tests." + UUID().uuidString
    let defaults: UserDefaults
    let credentials = PresentationCredentialStore()
    let clipboard = MockSensitiveClipboard()
    let storage: AuthStorage
    let manager: AuthManager
    let state: AppState

    init(authenticated: Bool = true) throws {
        defaults = UserDefaults(suiteName: suiteName)!
        storage = AuthStorage(defaults: defaults, credentials: credentials)
        manager = AuthManager(storage: storage, updatesAppState: false)
        if authenticated {
            try manager.authenticateWithGoogle(identity: GoogleUserIdentity(
                email: ["presentation-fixture", "example.com"].joined(separator: "@"),
                displayName: "Presentation Fixture", subjectId: "presentation-fixture-subject"
            ))
        }
        state = AppState(authManager: manager, defaults: defaults, clipboard: clipboard)
        manager.onAuthStateChanged = { [weak state] _ in
            state?.synchronizeAuthentication()
        }
    }

    func removePreferences() {
        defaults.removePersistentDomain(forName: suiteName)
    }
}

@main
struct AppStatePresentationTestsRunner {
    private static let geminiFixtureKey = "fixture-gemini"
    private static let openAIFixtureKey = "fixture-openai"

    @MainActor
    static func check(_ condition: Bool, _ message: String) {
        guard condition else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    @MainActor
    static func main() {
        do {
            try testSessionKeyRequirements()
            try testSecureKeyEdits()
            try testConfigurationAndPreferences()
            try testHistoryAndSignOut()
            try testDismissedPendingAnswer()
            try testIndependentSettingsAndListeningActions()
            try testAccountReplacement()
            try testRestoredAccountKeyHydration()
            try testSignOutAndSignInSynchronization()
            try testAccountDeletionSynchronization()
            try testMultiAccountPreferenceIsolation()
            try testSameEmailDistinctUIDAndProviderPreferenceIsolation()
            try testClipboardChangeCountClearingAndExternalPreservation()
            try testLiveTranscriptShadowBufferClearing()
            testPermissionRoutingAndMarkdownFormatting()
            testMarkdownLinkStripping()
            testMarkdownBlockParsingPerformanceAndCap()
            testSanitizedMarkdownExport()
            try testExportSessionFencing()
            print("PASS: presentation key requirements, isolated secure edits/preferences, UID/provider scoping, clipboard clearing, shadow transcript reset, configuration hooks, history/sign-out, account deletion, permission routing, markdown security/performance, export sanitization/fencing")
        } catch {
            check(false, "Set up the offline presentation fixture")
        }
    }

    @MainActor
    private static func testSessionKeyRequirements() throws {
        let fixture = try PresentationFixture()
        defer { fixture.removePreferences() }
        let state = fixture.state
        state.answeringMode = .liveStreaming
        state.aiProvider = .gemini
        check(state.requiredAPIKeyProvider == .gemini && state.needsSessionAPIKey, "Gemini Live requires the current account's Gemini key")
        state.apiKey = geminiFixtureKey
        check(!state.needsSessionAPIKey, "Saving a Gemini key unlocks Gemini Live")
        state.aiProvider = .openAI
        check(state.requiredAPIKeyProvider == .openAI && state.needsSessionAPIKey, "OpenAI Live requires its own key")
        state.openAIApiKey = openAIFixtureKey
        check(!state.needsSessionAPIKey, "Saving an OpenAI key unlocks OpenAI Live")
        state.aiProvider = .openRouter
        check(state.requiredAPIKeyProvider == .openRouter && state.needsSessionAPIKey, "OpenRouter requires its own API key")
        state.openRouterApiKey = "fixture-openrouter"
        check(!state.needsSessionAPIKey && state.usesOpenRouterAnswers, "Saving an OpenRouter key unlocks OpenRouter answers")
        state.answeringMode = .localSTT
        check(state.requiredAPIKeyProvider == .openRouter && !state.needsSessionAPIKey, "OpenRouter stays active even when Local STT mode is selected")
        state.aiProvider = .gemini
        state.apiKey = ""
        state.answeringMode = .localSTT
        check(state.requiredAPIKeyProvider == .gemini && state.needsSessionAPIKey, "Local STT requires Gemini REST when Gemini or OpenAI is selected")
        state.apiKey = geminiFixtureKey
        state.openAIApiKey = ""
        check(!state.needsSessionAPIKey, "Local STT remains available without an OpenAI key")
        check(!state.isListening, "Key setup must not start listening")

        let locked = try PresentationFixture(authenticated: false)
        defer { locked.removePreferences() }
        check(!locked.state.isAuthenticated && !locked.state.needsSessionAPIKey, "Show authentication before provider key setup")
    }

    @MainActor
    private static func testSecureKeyEdits() throws {
        let fixture = try PresentationFixture()
        defer { fixture.removePreferences() }
        let state = fixture.state
        var configurationRequests = 0
        var listeningRequests = 0
        state.onSessionConfigurationChange = { configurationRequests += 1 }
        state.onListeningToggleRequested = { listeningRequests += 1 }
        let paddedGeminiFixtureKey = "  \(geminiFixtureKey)\n"
        let paddedOpenAIFixtureKey = "\n\(openAIFixtureKey)  "
        state.apiKey = paddedGeminiFixtureKey
        state.openAIApiKey = paddedOpenAIFixtureKey
        check(state.apiKey == geminiFixtureKey && state.openAIApiKey == openAIFixtureKey, "Normalize provider key whitespace")
        check(state.currentUser?.geminiApiKey == geminiFixtureKey && state.currentUser?.openaiApiKey == openAIFixtureKey, "Update the injected account after secure persistence")
        let email = fixture.manager.currentUser!.email
        let stored = try fixture.storage.getAccount(byEmail: email)
        check(stored?.geminiApiKey == geminiFixtureKey && stored?.openaiApiKey == openAIFixtureKey, "Persist keys through the injected credential store")
        check(configurationRequests == 2 && listeningRequests == 0 && !state.isListening, "Key edits request configuration changes without starting a session")
        let hasPlaintextKey = fixture.defaults.dictionaryRepresentation().values.contains {
            ($0 as? String) == geminiFixtureKey || ($0 as? String) == openAIFixtureKey
        }
        check(!hasPlaintextKey, "Provider keys must not enter preference storage")
        let unchangedGeminiFixtureKey = " \(geminiFixtureKey) "
        state.apiKey = unchangedGeminiFixtureKey
        state.openAIApiKey = openAIFixtureKey
        check(configurationRequests == 2, "Saving an unchanged normalized key must not restart configuration")

        fixture.credentials.failWrites = true
        let rejectedGeminiFixtureKey = "fixture-rejected-gemini"
        let rejectedOpenAIFixtureKey = "fixture-rejected-openai"
        state.apiKey = rejectedGeminiFixtureKey
        state.openAIApiKey = rejectedOpenAIFixtureKey
        check(state.apiKey == geminiFixtureKey && state.openAIApiKey == openAIFixtureKey, "Restore displayed keys after secure storage failure")
        check(state.currentUser?.geminiApiKey == geminiFixtureKey && state.currentUser?.openaiApiKey == openAIFixtureKey, "A failed key save must preserve the current account")
        check(configurationRequests == 2 && state.permissionMessage != nil, "Expose storage failure without applying configuration")
        fixture.credentials.failWrites = false
        let restored = AppState(authManager: fixture.manager, defaults: fixture.defaults)
        check(restored.apiKey == geminiFixtureKey && restored.openAIApiKey == openAIFixtureKey, "Restore persisted account keys in a new presentation model")
    }

    @MainActor
    private static func testConfigurationAndPreferences() throws {
        let fixture = try PresentationFixture()
        defer { fixture.removePreferences() }
        let state = fixture.state
        var configurationRequests = 0
        var listeningRequests = 0
        state.onSessionConfigurationChange = { configurationRequests += 1 }
        state.onListeningToggleRequested = { listeningRequests += 1 }
        let source = state.audioSource
        let provider = state.aiProvider
        let mode = state.answeringMode
        state.audioSource = source
        state.aiProvider = provider
        state.answeringMode = mode
        check(configurationRequests == 0, "Selecting current audio, provider, or mode must not request a restart")
        state.audioSource = source == .both ? .microphone : .both
        state.aiProvider = provider == .openAI ? .gemini : .openAI
        state.answeringMode = mode == .localSTT ? .liveStreaming : .localSTT
        check(configurationRequests == 3, "Each changed capture or engine selection requests one configuration update")
        state.geminiLiveModel = "fixture-live-model"
        state.openAIModelName = "fixture-openai-model"
        state.modelName = "fixture-rest-model"
        check(configurationRequests == 6, "Each changed model requests one configuration update")
        state.geminiLiveModel = "fixture-live-model"
        state.openAIModelName = "fixture-openai-model"
        state.modelName = "fixture-rest-model"
        check(configurationRequests == 6, "Repeated model selections must not request a restart")
        var speechPreferences: [Bool] = []
        state.onSpeechPreferenceChange = { speechPreferences.append($0) }
        let speakAnswers = !state.speakAnswersAloud
        state.speakAnswersAloud = speakAnswers
        state.speakAnswersAloud = speakAnswers
        check(speechPreferences == [speakAnswers], "Changed speech output delegates one preference update without provider access")
        check(listeningRequests == 0 && !state.isListening, "Settings edits must not start capture")
        check(configurationRequests == 6, "Speech output preference must not restart capture")
        let restored = AppState(authManager: fixture.manager, defaults: fixture.defaults)
        check(restored.audioSource == state.audioSource && restored.aiProvider == state.aiProvider && restored.answeringMode == state.answeringMode, "Restore audio, provider, and mode from injected preferences")
        check(restored.geminiLiveModel == state.geminiLiveModel && restored.openAIModelName == state.openAIModelName && restored.modelName == state.modelName, "Restore edited models from injected preferences")
        check(restored.speakAnswersAloud == speakAnswers, "Restore speech output from injected preferences")

        let legacyFixture = try PresentationFixture()
        defer { legacyFixture.removePreferences() }
        let legacyUser = legacyFixture.manager.currentUser!
        let legacyScope = AppState.preferenceScope(for: legacyUser)
        legacyFixture.defaults.set(
            "gemini-3.8-live",
            forKey: AppState.scopedPreferenceKey("mycluely_gemini_live_model", scope: legacyScope)
        )
        let upgraded = AppState(authManager: legacyFixture.manager, defaults: legacyFixture.defaults, clipboard: legacyFixture.clipboard)
        check(upgraded.geminiLiveModel == "gemini-4-live", "Migrate stored gemini-3.8-live preference automatically to gemini-4-live")
        check(AppState.normalizeGeminiLiveModel("gemini-3.8-live-extended-thinking") == "gemini-3.8-live-extended-thinking", "Preserve gemini-3.8-live-extended-thinking preference during normalization")
    }

    @MainActor
    private static func testHistoryAndSignOut() throws {
        let fixture = try PresentationFixture()
        defer { fixture.removePreferences() }
        let state = fixture.state
        var newestItem: QAItem?
        for index in 0..<35 {
            let item = QAItem(question: "Fixture question \(index)", answer: "Fixture answer", status: .completed)
            newestItem = item
            state.activeQA = item
            state.dismissActiveQA()
            check(state.activeQA == nil, "Dismissing an answer clears the active card")
        }
        check(state.history.count == 30 && state.history.first?.id == newestItem?.id, "Keep the 30 most recent answers in order")
        check(state.history.last?.question == "Fixture question 5", "Remove the oldest answers when history is full")
        state.activeQA = state.history.first
        state.dismissActiveQA()
        check(state.history.count == 30 && Set(state.history.map(\.id)).count == 30, "Dismissing a saved answer must not duplicate history")
        var regenerated = state.history[5]
        regenerated.answer = "Fixture regenerated answer"
        regenerated.status = .completed
        state.activeQA = regenerated
        state.dismissActiveQA()
        check(state.history.first?.id == regenerated.id && state.history.first?.answer == regenerated.answer, "Archive a regenerated answer with its updated text at the front")
        check(state.history.count == 30 && state.history.filter({ $0.id == regenerated.id }).count == 1, "Updating an archived answer preserves the history limit without duplicates")
        state.apiKey = geminiFixtureKey
        state.openAIApiKey = openAIFixtureKey
        state.liveTranscript = "Fixture transcript"
        state.activeQA = QAItem(question: "Fixture active question")
        state.isListening = true
        state.isPaused = true
        state.audioLevel = 0.5
        state.showHistory = true
        state.showSettings = true
        var stops = 0
        var stoppedBeforeAuthRevoked = false
        let manager = fixture.manager
        state.onSessionStopRequested = {
            stops += 1
            stoppedBeforeAuthRevoked = manager.isAuthenticated
        }
        state.signOut()
        check(stops == 1 && stoppedBeforeAuthRevoked, "Request session stop before revoking authentication")
        check(!state.isAuthenticated && state.currentUser == nil, "Sign-out clears the current user")
        check(state.liveTranscript.isEmpty && state.activeQA == nil && state.history.isEmpty, "Sign-out clears transcript and answers")
        check(!state.isListening && !state.isPaused && state.audioLevel == 0, "Sign-out clears listening and meter state")
        check(state.apiKey.isEmpty && state.openAIApiKey.isEmpty && !state.showHistory && !state.showSettings, "Sign-out clears account keys and inline presentation state")
        check(try fixture.storage.getActiveSessionEmail() == nil, "Sign-out removes the injected persisted session")
    }

    @MainActor
    private static func testIndependentSettingsAndListeningActions() throws {
        let fixture = try PresentationFixture()
        defer { fixture.removePreferences() }
        let state = fixture.state
        var settingsRequests = 0
        var listeningRequests = 0
        state.onSettingsRequested = { settingsRequests += 1 }
        state.onListeningToggleRequested = { listeningRequests += 1 }
        state.requestSettings()
        state.requestSettings()
        check(settingsRequests == 2 && !state.showSettings, "Open independent Settings through its window hook")
        check(listeningRequests == 0 && !state.isListening, "Opening Settings must not start listening")
        state.togglePause()
        check(listeningRequests == 1 && !state.isListening && !state.isPaused, "Listening controls delegate session state changes to its owner")
        let active = QAItem(question: "Fixture current question")
        state.activeQA = active
        let savedFirst = QAItem(question: "Fixture saved question 1")
        let savedSecond = QAItem(question: "Fixture saved question 2")
        state.history = [savedFirst, savedSecond]
        state.deleteHistoryItem(id: savedFirst.id)
        check(state.history.count == 1 && state.history.first?.id == savedSecond.id && state.activeQA?.id == active.id, "Deleting one history item preserves remaining history and activeQA")
        state.clearHistory()
        check(state.history.isEmpty && state.activeQA?.id == active.id, "Clearing Recent Answers must preserve the active session answer")

        var manualPrompts: [String] = []
        state.onManualQuestionRequested = { manualPrompts.append($0) }
        state.submitManualQuestion("   ")
        state.submitManualQuestion("  How does Raft handle split brain?  ")
        check(manualPrompts == ["How does Raft handle split brain?"], "Manual question submission trims whitespace and skips blank prompts")
    }

    @MainActor
    private static func testDismissedPendingAnswer() throws {
        let fixture = try PresentationFixture()
        defer { fixture.removePreferences() }
        let state = fixture.state
        for partialAnswer in ["", "Fixture partial answer"] {
            let priorHistoryCount = state.history.count
            let pending = QAItem(question: "Fixture pending question", answer: partialAnswer, status: .generating)
            state.activeQA = pending
            state.dismissActiveQA()
            check(state.activeQA == nil, "Dismiss removes the pending answer card")
            guard let archived = state.history.first else {
                check(false, "Archive the dismissed question")
                return
            }
            check(archived.id == pending.id && archived.question == pending.question && archived.answer == partialAnswer, "Keep the dismissed question and its partial answer")
            if case .error(let message) = archived.status {
                check(!message.isEmpty, "Explain why the dismissed answer did not finish")
            } else {
                check(false, "Dismiss must archive a terminal retryable error instead of a permanent spinner")
            }
            var retried = archived
            retried.answer = "Fixture completed retry"
            retried.status = .completed
            state.activeQA = retried
            state.dismissActiveQA()
            check(state.history.count == priorHistoryCount + 1 && state.history.filter({ $0.id == pending.id }).count == 1, "A completed retry updates the archived question without duplication")
            check(state.history.first?.answer == retried.answer && state.history.first?.status == .completed, "Show the completed retry after an interrupted answer")
        }
    }

    @MainActor
    private static func populateAccountPresentation(_ state: AppState) {
        state.liveTranscript = "Fixture old transcript"
        state.activeQA = QAItem(question: "Fixture old active question", answer: "Fixture old answer", status: .generating)
        state.history = [QAItem(question: "Fixture old saved question", answer: "Fixture old saved answer", status: .completed)]
        state.isListening = true
        state.isPaused = true
        state.sessionStartedAt = Date()
        state.liveStreamingStatus = "Fixture old active status"
        state.audioLevel = 0.6
        state.permissionMessage = "Fixture old permission message"
        state.showHistory = true
        state.showSettings = true
    }

    @MainActor
    private static func checkAccountPresentationCleared(_ state: AppState) {
        check(state.liveTranscript.isEmpty && state.activeQA == nil && state.history.isEmpty, "An account transition must remove the previous account's speech and answers")
        check(!state.isListening && !state.isPaused && state.audioLevel == 0 && state.sessionStartedAt == nil, "An account transition must clear listening, timer, and meter state")
        check(state.liveStreamingStatus != "Fixture old active status" && state.permissionMessage == nil, "An account transition must clear previous connection and permission messages")
        check(!state.showHistory && !state.showSettings, "An account transition must clear inline account presentation")
    }

    @MainActor
    private static func testAccountReplacement() throws {
        for replacementHasEqualKeys in [true, false] {
            let fixture = try PresentationFixture()
            defer { fixture.removePreferences() }
            let state = fixture.state
            state.apiKey = geminiFixtureKey
            state.openAIApiKey = openAIFixtureKey
            let oldOwner = fixture.manager.sessionID
            populateAccountPresentation(state)
            var stops = 0
            var starts = 0
            var configurationRequests = 0
            var transitions: [Bool] = []
            var hydrationWrites: [Int] = []
            state.onSessionStopRequested = { stops += 1 }
            state.onListeningToggleRequested = { starts += 1 }
            state.onSessionConfigurationChange = { configurationRequests += 1 }
            let credentials = fixture.credentials
            fixture.manager.onAuthStateChanged = { [weak state] _ in
                let writesBefore = credentials.writeCount
                transitions.append(state?.synchronizeAuthentication() ?? false)
                hydrationWrites.append(credentials.writeCount - writesBefore)
            }
            let alias = replacementHasEqualKeys ? "equal-key-replacement" : "keyless-replacement"
            let email = [alias, "example.com"].joined(separator: "@")
            let subject = "fixture-\(alias)-subject"
            try fixture.storage.saveAccount(StoredUserAccount(
                email: email, displayName: "Replacement Fixture", authProvider: .google,
                googleSubjectId: subject,
                geminiApiKey: replacementHasEqualKeys ? geminiFixtureKey : nil,
                openaiApiKey: replacementHasEqualKeys ? openAIFixtureKey : nil
            ))
            try fixture.manager.authenticateWithGoogle(identity: GoogleUserIdentity(
                email: email, displayName: "Replacement Fixture", subjectId: subject
            ))
            check(fixture.manager.sessionID != oldOwner && state.currentUser?.email == email, "Public authentication must replace the presentation owner")
            check(stops == 1 && transitions == [true], "Replacing an account must stop its previous session even when provider keys are equal")
            checkAccountPresentationCleared(state)
            check(starts == 0 && configurationRequests == 0 && hydrationWrites == [0], "Restoring an account must not start listening, restart configuration, or rewrite credentials")
            if replacementHasEqualKeys {
                check(state.apiKey == geminiFixtureKey && state.openAIApiKey == openAIFixtureKey, "Restore equal keys from the replacement profile")
            } else {
                check(state.apiKey.isEmpty && state.openAIApiKey.isEmpty && state.needsSessionAPIKey, "A keyless account must not fall back to the previous account's keys")
                let account = try fixture.storage.getAccount(byEmail: email)
                check(account?.geminiApiKey == nil && account?.openaiApiKey == nil, "Reading a keyless profile must leave its secure record unchanged")
            }

            // A routine refresh for the same owner must preserve their new work.
            let current = QAItem(question: "Fixture current-owner question", answer: "Fixture current-owner answer", status: .completed)
            state.activeQA = current
            state.history = [current]
            state.liveTranscript = "Fixture current-owner transcript"
            state.isListening = true
            let writesBeforeRefresh = credentials.writeCount
            check(!state.synchronizeAuthentication() && !state.synchronizeAuthentication(), "Repeated synchronization of one owner must be idempotent")
            check(stops == 1 && state.isListening && state.activeQA?.id == current.id && state.history.first?.id == current.id, "Same-owner synchronization must preserve the current session and answers")
            check(state.liveTranscript == "Fixture current-owner transcript" && credentials.writeCount == writesBeforeRefresh, "Same-owner synchronization must preserve speech and credential storage")
        }
    }

    @MainActor
    private static func testRestoredAccountKeyHydration() throws {
        let fixture = try PresentationFixture()
        defer { fixture.removePreferences() }
        let state = fixture.state
        state.apiKey = geminiFixtureKey
        state.openAIApiKey = openAIFixtureKey
        state.audioSource = .systemAudio
        state.answeringMode = .localSTT
        state.aiProvider = .openAI
        let email = ["distinct-key-replacement", "example.com"].joined(separator: "@")
        let subject = "fixture-distinct-key-subject"
        let newGeminiFixtureKey = "fixture-replacement-gemini"
        let newOpenAIFixtureKey = "fixture-replacement-openai"
        try fixture.storage.saveAccount(StoredUserAccount(
            email: email, displayName: "Distinct Keys Fixture", authProvider: .google,
            googleSubjectId: subject, geminiApiKey: " \(newGeminiFixtureKey)\n",
            openaiApiKey: "\n\(newOpenAIFixtureKey) "
        ))
        var stops = 0
        var starts = 0
        var configurationRequests = 0
        var hydrationWrites = -1
        state.onSessionStopRequested = { stops += 1 }
        state.onListeningToggleRequested = { starts += 1 }
        state.onSessionConfigurationChange = { configurationRequests += 1 }
        let credentials = fixture.credentials
        fixture.manager.onAuthStateChanged = { [weak state] _ in
            let writesBefore = credentials.writeCount
            state?.synchronizeAuthentication()
            hydrationWrites = credentials.writeCount - writesBefore
        }
        try fixture.manager.authenticateWithGoogle(identity: GoogleUserIdentity(
            email: email, displayName: "Distinct Keys Fixture", subjectId: subject
        ))
        check(state.apiKey == newGeminiFixtureKey && state.openAIApiKey == newOpenAIFixtureKey, "Load and normalize both keys from the newly authenticated profile")
        check(stops == 1 && starts == 0 && configurationRequests == 0 && hydrationWrites == 0, "Profile hydration must stop the old owner without starting or saving a session")
        check(state.audioSource == .microphone && state.answeringMode == .liveStreaming && state.aiProvider == .gemini, "Switching to another account must isolate previous account preferences and load clean defaults")
    }

    @MainActor
    private static func testSignOutAndSignInSynchronization() throws {
        let fixture = try PresentationFixture()
        defer { fixture.removePreferences() }
        let state = fixture.state
        state.apiKey = geminiFixtureKey
        state.openAIApiKey = openAIFixtureKey
        let account = try fixture.storage.getAccount(byEmail: fixture.manager.currentUser!.email)!
        let identity = GoogleUserIdentity(email: account.email, displayName: account.displayName, subjectId: account.googleSubjectId!)
        populateAccountPresentation(state)
        var stops = 0
        var starts = 0
        state.onSessionStopRequested = { stops += 1 }
        state.onListeningToggleRequested = { starts += 1 }
        state.signOut()
        check(stops == 1 && !state.isAuthenticated && state.apiKey.isEmpty && state.openAIApiKey.isEmpty, "Sign-out must stop once and clear keys with the synchronization callback installed")
        checkAccountPresentationCleared(state)
        check(!state.synchronizeAuthentication() && stops == 1, "A second signed-out refresh must not repeat cleanup")
        try fixture.manager.authenticateWithGoogle(identity: identity)
        check(stops == 2 && state.isAuthenticated && starts == 0 && !state.isListening, "Signing in again must restore an owner without automatically listening")
        check(state.apiKey == geminiFixtureKey && state.openAIApiKey == openAIFixtureKey, "Signing in again must load only the restored account's saved keys")
        checkAccountPresentationCleared(state)
        check(!state.synchronizeAuthentication() && stops == 2, "A restored owner refresh must not repeat cleanup")
        fixture.manager.signOut()
        check(stops == 3 && !state.isAuthenticated && state.apiKey.isEmpty && state.openAIApiKey.isEmpty, "Direct public auth sign-out must also synchronize presentation cleanup")
    }

    @MainActor
    private static func testAccountDeletionSynchronization() throws {
        let fixture = try PresentationFixture()
        defer { fixture.removePreferences() }
        let state = fixture.state
        let email = fixture.manager.currentUser!.email
        state.apiKey = geminiFixtureKey
        state.openAIApiKey = openAIFixtureKey
        populateAccountPresentation(state)
        var stops = 0
        var stoppedWhileAuthenticated = false
        let manager = fixture.manager
        state.onSessionStopRequested = {
            stops += 1
            stoppedWhileAuthenticated = manager.isAuthenticated
        }
        try state.deleteAccount()
        check(stops == 1 && stoppedWhileAuthenticated, "Deleting an account stops the session once before revoking authentication")
        check(!state.isAuthenticated && state.currentUser == nil, "Deleting an account signs out the current user")
        check(try fixture.storage.getAccount(byEmail: email) == nil && fixture.storage.getActiveSessionEmail() == nil, "Deleting an account removes stored credentials and active session")
        checkAccountPresentationCleared(state)
        check(state.apiKey.isEmpty && state.openAIApiKey.isEmpty, "Deleting an account clears hydrated API keys")
    }

    @MainActor
    private static func testMultiAccountPreferenceIsolation() throws {
        let fixture = try PresentationFixture(authenticated: false)
        defer { fixture.removePreferences() }
        let state = fixture.state
        let accountA = GoogleUserIdentity(
            email: ["multi-alpha", "example.com"].joined(separator: "@"),
            displayName: "Account Alpha",
            subjectId: "multi-alpha-sub"
        )
        let accountB = GoogleUserIdentity(
            email: ["multi-beta", "example.com"].joined(separator: "@"),
            displayName: "Account Beta",
            subjectId: "multi-beta-sub"
        )

        // Seed legacy unscoped preferences to verify no account claims or inherits them (especially HUD stealth).
        fixture.defaults.set(AudioSourceType.systemAudio.rawValue, forKey: "mycluely_audio_source")
        fixture.defaults.set(false, forKey: "mycluely_hud_exclude_screen_share")
        fixture.defaults.set(true, forKey: "audiohud_speak_answers_aloud")
        try fixture.manager.authenticateWithGoogle(identity: accountA)
        let profileA = fixture.manager.currentUser!
        check(
            state.audioSource == .microphone && state.hudExcludeFromScreenShare && !state.speakAnswersAloud,
            "First signer must start with clean defaults instead of claiming unscoped legacy preferences or disabling HUD stealth"
        )
        check(
            fixture.defaults.string(forKey: "mycluely_legacy_prefs_owner_scope_v1") == nil,
            "Do not bind legacy unscoped preference ownership to the first signer"
        )

        state.audioSource = .both
        state.aiProvider = .openRouter
        state.answeringMode = .localSTT
        state.openRouterModelName = "perplexity/sonar-pro"
        state.hudAnchorPosition = .topCenter
        state.hudBackdropOpacity = 0.62
        state.hudShowInAllSpaces = false
        state.hudExcludeFromScreenShare = false

        let storedKeys = fixture.defaults.dictionaryRepresentation().keys
        check(
            !storedKeys.contains(where: { $0.contains("multi-alpha") || $0.contains(profileA.id) }),
            "Scoped UserDefaults keys must hash immutable account identifiers instead of storing raw emails or UIDs"
        )

        state.signOut()
        check(
            state.audioSource == .microphone && state.aiProvider == .gemini && state.answeringMode == .liveStreaming
                && state.hudAnchorPosition == .topRight && state.hudShowInAllSpaces && state.hudExcludeFromScreenShare,
            "Signing out resets in-memory preferences to clean defaults"
        )

        try fixture.manager.authenticateWithGoogle(identity: accountB)
        check(
            state.audioSource == .microphone && state.aiProvider == .gemini && state.answeringMode == .liveStreaming
                && state.openRouterModelName == "openrouter/auto" && state.hudAnchorPosition == .topRight
                && abs(state.hudBackdropOpacity - 0.88) < 0.001 && state.hudShowInAllSpaces && state.hudExcludeFromScreenShare,
            "Second account must start with clean defaults instead of inheriting Account A or legacy preferences"
        )

        state.audioSource = .systemAudio
        state.hudAnchorPosition = .floatingFree
        state.signOut()

        try fixture.manager.authenticateWithGoogle(identity: accountA)
        check(
            state.audioSource == .both && state.aiProvider == .openRouter && state.openRouterModelName == "perplexity/sonar-pro"
                && state.hudAnchorPosition == .topCenter && abs(state.hudBackdropOpacity - 0.62) < 0.001
                && !state.hudShowInAllSpaces && !state.hudExcludeFromScreenShare,
            "Signing back into Account A restores its exact scoped preferences and HUD settings"
        )

        let scopeA = AppState.preferenceScope(for: profileA)
        try state.deleteAccount()
        let keysAfterDelete = fixture.defaults.dictionaryRepresentation().keys
        check(!keysAfterDelete.contains(where: { $0.contains(scopeA) }), "Deleting Account A wipes its scoped preferences from UserDefaults")

        try fixture.manager.authenticateWithGoogle(identity: accountB)
        check(
            state.audioSource == .systemAudio && state.hudAnchorPosition == .floatingFree && state.hudExcludeFromScreenShare,
            "Deleting Account A preserves Account B's scoped preferences and HUD stealth default"
        )
    }

    @MainActor
    private static func testSameEmailDistinctUIDAndProviderPreferenceIsolation() throws {
        let sharedEmail = ["shared-identity", "example.com"].joined(separator: "@")

        // Distinct providers with the same account ID or same email must resolve distinct preference scopes.
        let emailProviderScope = AppState.preferenceScope(accountID: "same-uid-123", authProvider: .emailPassword)
        let googleProviderScope = AppState.preferenceScope(accountID: "same-uid-123", authProvider: .google)
        let secondGoogleUIDScope = AppState.preferenceScope(accountID: "different-uid-456", authProvider: .google)
        check(
            emailProviderScope != googleProviderScope,
            "Accounts with different auth providers must never share a preference scope even with the same UID"
        )
        check(
            googleProviderScope != secondGoogleUIDScope,
            "Accounts with different immutable UIDs must never share a preference scope"
        )

        // End-to-end check: Account 1 disables HUD screen-share exclusion; Account 2 on the same email with a
        // different UID/provider must still load hudExcludeFromScreenShare == true.
        let fixture = try PresentationFixture(authenticated: false)
        defer { fixture.removePreferences() }
        let state = fixture.state

        let account1 = StoredUserAccount(
            id: "uid-email-1",
            email: sharedEmail,
            displayName: "Email User",
            authProvider: .emailPassword
        )
        let account2 = StoredUserAccount(
            id: "uid-google-2",
            email: sharedEmail,
            displayName: "Google User",
            authProvider: .google,
            googleSubjectId: "google-sub-2"
        )
        let scope1 = AppState.preferenceScope(accountID: account1.id, authProvider: account1.authProvider)
        fixture.defaults.set(false, forKey: AppState.scopedPreferenceKey("mycluely_hud_exclude_screen_share", scope: scope1))
        fixture.defaults.set(AudioSourceType.both.rawValue, forKey: AppState.scopedPreferenceKey("mycluely_audio_source", scope: scope1))

        try fixture.storage.saveAccount(account2)
        try fixture.manager.authenticateWithGoogle(identity: GoogleUserIdentity(
            email: sharedEmail,
            displayName: "Google User",
            subjectId: "google-sub-2"
        ))
        check(
            state.hudExcludeFromScreenShare && state.audioSource == .microphone,
            "Google account sharing an email with a different UID/provider must not inherit disabled HUD screen-share exclusion"
        )
    }

    @MainActor
    private static func testClipboardChangeCountClearingAndExternalPreservation() throws {
        let fixture = try PresentationFixture()
        defer { fixture.removePreferences() }
        let state = fixture.state

        state.copySensitiveTextToClipboard("Sensitive Q&A Answer 1")
        check(fixture.clipboard.stringValue == "Sensitive Q&A Answer 1", "Clipboard helper stores copied Q&A text")
        state.signOut()
        check(
            fixture.clipboard.stringValue == nil && fixture.clipboard.clearCount == 1,
            "Signing out clears clipboard when pasteboard changeCount still belongs to MyCluely"
        )

        let secondIdentity = GoogleUserIdentity(
            email: ["clipboard-second", "example.com"].joined(separator: "@"),
            displayName: "Clipboard Second",
            subjectId: "clipboard-second-sub"
        )
        try fixture.manager.authenticateWithGoogle(identity: secondIdentity)
        state.copySensitiveTextToClipboard("Sensitive Q&A Answer 2")
        fixture.clipboard.simulateExternalCopy("External app text")
        state.signOut()
        check(
            fixture.clipboard.stringValue == "External app text" && fixture.clipboard.clearCount == 1,
            "Signing out preserves clipboard when another app copied content afterward"
        )

        try fixture.manager.authenticateWithGoogle(identity: secondIdentity)
        state.copySensitiveTextToClipboard("Sensitive Q&A Answer 3")
        try state.deleteAccount()
        check(
            fixture.clipboard.stringValue == nil && fixture.clipboard.clearCount == 2,
            "Account deletion clears MyCluely-owned clipboard content"
        )

        try fixture.manager.authenticateWithGoogle(identity: secondIdentity)
        state.copySensitiveTextToClipboard("Sensitive Q&A Answer 4")
        try fixture.manager.authenticateWithGoogle(identity: GoogleUserIdentity(
            email: ["clipboard-third", "example.com"].joined(separator: "@"),
            displayName: "Clipboard Third",
            subjectId: "clipboard-third-sub"
        ))
        check(
            fixture.clipboard.stringValue == nil && fixture.clipboard.clearCount == 3,
            "Account switch clears previous account's MyCluely-owned clipboard content"
        )
    }

    @MainActor
    private static func testLiveTranscriptShadowBufferClearing() throws {
        let speech = SpeechTranscriber.makeForTesting()
        speech.seedShadowBuffersForTesting(
            completedPrefix: "erased prior sentence",
            latestSegment: "erased active segment",
            carryoverPrefix: "erased"
        )
        speech.clearTranscriptBuffer()
        speech.flushQueueForTesting()
        let speechSnap = speech.shadowBufferSnapshotForTesting()
        check(
            speechSnap.completedPrefix.isEmpty && speechSnap.latestSegment.isEmpty && speechSnap.carryoverPrefix.isEmpty,
            "SpeechTranscriber.clearTranscriptBuffer empties all shadow transcript buffers"
        )

        let gemini = GeminiLiveClient.makeForTesting()
        gemini.seedInputTranscriptForTesting("private spoken speech", activeQAId: nil)
        gemini.clearInputTranscriptBuffer()
        gemini.flushQueueForTesting()
        let geminiIdleSnap = gemini.inputTranscriptSnapshotForTesting()
        check(
            geminiIdleSnap.accumulator.isEmpty && geminiIdleSnap.spokenQuestion.isEmpty,
            "GeminiLiveClient.clearInputTranscriptBuffer clears input accumulator and unfinalized spoken question"
        )

        let activeTurnID = UUID()
        gemini.seedInputTranscriptForTesting("active streaming question", activeQAId: activeTurnID)
        gemini.clearInputTranscriptBuffer()
        gemini.flushQueueForTesting()
        let geminiActiveSnap = gemini.inputTranscriptSnapshotForTesting()
        check(
            geminiActiveSnap.accumulator.isEmpty && geminiActiveSnap.spokenQuestion == "active streaming question",
            "GeminiLiveClient.clearInputTranscriptBuffer clears input accumulator while preserving active turn question"
        )

        let fixture = try PresentationFixture()
        defer { fixture.removePreferences() }
        fixture.state.liveTranscript = "Sensitive call speech"
        SpeechTranscriber.shared.seedShadowBuffersForTesting(
            completedPrefix: "shared erased prefix",
            latestSegment: "shared erased segment",
            carryoverPrefix: "shared"
        )
        GeminiLiveClient.shared.seedInputTranscriptForTesting("shared gemini speech", activeQAId: nil)
        fixture.state.clearLiveTranscript()
        SpeechTranscriber.shared.flushQueueForTesting()
        GeminiLiveClient.shared.flushQueueForTesting()
        let sharedSpeechSnap = SpeechTranscriber.shared.shadowBufferSnapshotForTesting()
        let sharedGeminiSnap = GeminiLiveClient.shared.inputTranscriptSnapshotForTesting()
        check(
            fixture.state.liveTranscript.isEmpty
                && sharedSpeechSnap.completedPrefix.isEmpty
                && sharedSpeechSnap.latestSegment.isEmpty
                && sharedSpeechSnap.carryoverPrefix.isEmpty
                && sharedGeminiSnap.accumulator.isEmpty
                && sharedGeminiSnap.spokenQuestion.isEmpty,
            "AppState.clearLiveTranscript clears liveTranscript plus SpeechTranscriber and GeminiLiveClient shadow buffers"
        )
    }

    @MainActor
    private static func testPermissionRoutingAndMarkdownFormatting() {
        check(
            PermissionBannerAction.resolve(for: "Add the required API key in Settings before you start listening.") == .appSettings,
            "Route API key errors to app Settings"
        )
        check(
            PermissionBannerAction.resolve(for: "Secure storage is unavailable. Please sign in and try again.") == .appSettings,
            "Route secure storage errors to app Settings"
        )
        check(
            PermissionBannerAction.resolve(for: "Allow Microphone access in System Settings to use this audio source.") == .systemPrivacy(anchor: "Privacy_Microphone"),
            "Route Microphone errors to Privacy_Microphone"
        )
        check(
            PermissionBannerAction.resolve(for: "Allow Speech Recognition in System Settings to use Local STT.") == .systemPrivacy(anchor: "Privacy_SpeechRecognition"),
            "Route Speech errors to Privacy_SpeechRecognition"
        )
        check(
            PermissionBannerAction.resolve(for: "Allow Screen and System Audio Recording in System Settings.") == .systemPrivacy(anchor: "Privacy_ScreenCapture"),
            "Route Screen/System Audio errors to Privacy_ScreenCapture"
        )

        let markdownSample = "**Direct answer**: use `await`.\n- First **point**\n* Second `item`"
        guard let rendered = MarkdownAnswerView.buildAttributedString(from: markdownSample, fontSize: 13) else {
            check(false, "Build AttributedString from Markdown answer")
            return
        }
        let plainText = String(rendered.characters)
        check(!plainText.contains("**") && !plainText.contains("`"), "Strip raw Markdown delimiters when rendering inline formatting")
        check(plainText.contains("• First point") && plainText.contains("• Second item"), "Normalize unordered Markdown list prefixes into bullets")
        check(plainText.contains("Direct answer: use await."), "Preserve bold text at the start of a line without treating it as a bullet")
    }

    @MainActor
    private static func testMarkdownLinkStripping() {
        let hostileMarkdown = """
        [Open file](file:///etc/passwd)
        [Mount share](smb://host.invalid/share)
        [Run shortcut](shortcuts://run-shortcut?name=exfil)
        [Run script](javascript:alert(1))
        [Read docs](https://example.invalid/docs)
        <https://example.invalid/autolink>
        <file:///System/Applications/Calculator.app>
        ![Tracker](https://example.invalid/pixel.png)
        [`code-link`](file:///bin/sh)
        """
        guard let rendered = MarkdownAnswerView.buildAttributedString(from: hostileMarkdown, fontSize: 13) else {
            check(false, "Build AttributedString from Markdown containing links")
            return
        }
        let hasLinkRun = rendered.runs.contains { $0.link != nil }
        let hasImageURLRun = rendered.runs.contains { $0.imageURL != nil }
        check(!hasLinkRun, "Strip all .link attributes from MarkdownAnswerView runs across all URL schemes and autolinks")
        check(!hasImageURLRun, "Strip all .imageURL attributes from MarkdownAnswerView runs")

        let visibleText = String(rendered.characters)
        check(visibleText.contains("Open file"), "Preserve visible label text for stripped file:// links")
        check(visibleText.contains("Mount share"), "Preserve visible label text for stripped smb:// links")
        check(visibleText.contains("Run shortcut"), "Preserve visible label text for stripped shortcuts:// links")
        check(visibleText.contains("Run script"), "Preserve visible label text for stripped javascript: links")
        check(visibleText.contains("Read docs"), "Preserve visible label text for stripped https:// links")
        check(visibleText.contains("https://example.invalid/autolink"), "Preserve visible text for stripped autolinks")
        check(visibleText.contains("code-link"), "Preserve visible text for inline code inside stripped links")
    }

    @MainActor
    private static func testMarkdownBlockParsingPerformanceAndCap() {
        let blankLinePayload = "```swift\nlet x = 1\n```\n" + String(repeating: " \n", count: 25_000) + "tail"
        let startTime = Date()
        let parsedBlocks = MarkdownAnswerView.parseBlocks(from: blankLinePayload)
        let elapsed = Date().timeIntervalSince(startTime)
        check(elapsed < 1.0, "Trim 25,000 blank lines after a code fence in linear time (< 1s, took \(elapsed)s)")
        check(parsedBlocks.count == 2, "Produce code and prose blocks after trimming 25,000 blank lines")
        check(
            parsedBlocks.first == .code(id: 0, language: "swift", code: "let x = 1"),
            "Preserve code block before blank lines"
        )
        check(
            parsedBlocks.last == .prose(id: 1, text: "tail"),
            "Trim leading blank lines in prose block cleanly"
        )

        let oversizedProse = String(repeating: "a", count: MarkdownAnswerView.maxRenderedCharacterCount + 20_000)
        let cappedBlocks = MarkdownAnswerView.parseBlocks(from: oversizedProse)
        let totalChars = cappedBlocks.reduce(0) { partial, block in
            switch block {
            case .prose(_, let text):
                return partial + text.count
            case .code(_, _, let code):
                return partial + code.count
            }
        }
        check(
            totalChars <= MarkdownAnswerView.maxRenderedCharacterCount + MarkdownAnswerView.truncationNotice.count,
            "Enforce rendered character cap in MarkdownAnswerView.parseBlocks"
        )
        check(
            cappedBlocks.last == .prose(id: cappedBlocks.count - 1, text: MarkdownAnswerView.truncationNotice),
            "Append clean truncation notice when answer exceeds rendered character cap"
        )

        let oversizedCode = "```python\n" + String(repeating: "x", count: MarkdownAnswerView.maxRenderedCharacterCount + 5_000)
        let cappedCodeBlocks = MarkdownAnswerView.parseBlocks(from: oversizedCode)
        check(
            cappedCodeBlocks.count == 2
                && cappedCodeBlocks.last == .prose(id: 1, text: MarkdownAnswerView.truncationNotice),
            "Emit truncation notice as prose outside an unclosed oversized code fence"
        )
    }

    @MainActor
    private static func testSanitizedMarkdownExport() {
        let rawQuestion = "Line 1\r\nLine 2\n## Fake # Heading <script>alert(1)</script> & [click](file:///etc/passwd) `code`"
        let sanitizedQuestion = RecentAnswersView.sanitizeExportedQuestion(rawQuestion)
        check(!sanitizedQuestion.contains("\n") && !sanitizedQuestion.contains("\r"), "Collapse newlines and CRs in exported questions")
        check(!sanitizedQuestion.contains("<") && !sanitizedQuestion.contains(">"), "Escape HTML angle brackets in exported questions")
        check(sanitizedQuestion.contains("&amp;") && sanitizedQuestion.contains("&lt;script&gt;"), "Escape HTML entities in exported questions")
        check(
            sanitizedQuestion.contains("\\#\\# Fake \\# Heading")
                && sanitizedQuestion.contains("\\[click\\]\\(file:///etc/passwd\\)")
                && sanitizedQuestion.contains("\\`code\\`"),
            "Escape Markdown heading, link, and code metacharacters in exported questions"
        )

        let hostileAnswer = """
        Intro <script>alert(1)</script> and <img src="https://evil.invalid/px">
        Tracker ![](https://evil.invalid/track.png) Diagram ![Arch](https://evil.invalid/arch.png) Ref ![RefAlt][1] Recon ![!](https://evil.invalid/a)[Alt](https://evil.invalid/b)
        Links: [File](file:///etc/passwd) [SMB](smb://host.invalid/s) [JS](javascript:alert(1)) [AngleJS](<javascript:alert(1)>) [Shortcut](shortcuts://run) [HTTP](http://insecure.invalid) [Docs](https://docs.swift.org/swift-book)
        [Multiline
        ](javascript:alert(1))
        [SplitTarget](
        file:///etc/passwd
        )
        [1]: file:///etc/passwd
        ```html
        <div class="ok">![](https://example.invalid/code.png)</div>
        ```
        ```swift
        let ok = a < b && b > c
        """
        let item1 = QAItem(
            question: "How to parse?\n## Injected <img src=x>",
            answer: hostileAnswer,
            status: .completed,
            providerLabel: "Gemini 4 Live",
            sourceLabel: "Microphone"
        )
        let item2 = QAItem(
            question: "Second clean question",
            answer: "Follow-up\n~~~python\nprint('<hi>')",
            status: .completed,
            providerLabel: "OpenRouter",
            sourceLabel: "Quick Ask"
        )

        let exported = RecentAnswersView.buildSanitizedMarkdownExport(items: [item1, item2])
        let exportedLines = exported.components(separatedBy: "\n")
        let linksLine = exportedLines.first(where: { $0.hasPrefix("Links:") }) ?? ""
        check(
            exported.contains("## 1. How to parse? \\#\\# Injected &lt;img src=x&gt;"),
            "Sanitize headings and HTML in exported question sections"
        )
        check(
            exported.contains("Intro &lt;script&gt;alert(1)&lt;/script&gt; and &lt;img src=\"https://evil.invalid/px\"&gt;")
                && !exported.contains("<script>"),
            "Escape raw HTML tags outside fenced code blocks"
        )
        check(
            !exported.contains("![](https://evil.invalid/track.png)")
                && !exported.contains("![Arch]")
                && !exported.contains("evil.invalid/track.png")
                && !exported.contains("evil.invalid/arch.png")
                && !exported.contains("evil.invalid/a")
                && !exported.contains("evil.invalid/b")
                && exported.contains("Diagram Arch")
                && exported.contains("Ref RefAlt"),
            "Neutralize remote, reference, and reconstructed Markdown images outside fenced code blocks"
        )
        check(
            linksLine == "Links: File SMB JS AngleJS Shortcut HTTP [Docs](https://docs.swift.org/swift-book)",
            "Neutralize non-https inline links to plain labels while preserving safe https links (got: \(linksLine))"
        )
        check(
            exported.contains("\\[Multiline\n](javascript:alert(1))")
                && exported.contains("\\[SplitTarget](\nfile:///etc/passwd\n)")
                && !exported.contains("[1]: file://")
                && exported.contains("\\[1\\]:"),
            "Escape multiline link smuggling attempts and neutralize non-https reference link definitions"
        )
        check(
            exported.contains("```html\n<div class=\"ok\">![](https://example.invalid/code.png)</div>\n```"),
            "Preserve raw HTML and literal Markdown syntax inside fenced code blocks"
        )
        check(
            exported.contains("```swift\nlet ok = a < b && b > c\n```\n\n---\n\n## 2. Second clean question"),
            "Close dangling backtick code fences so subsequent exported items cannot be swallowed"
        )
        check(
            exported.contains("~~~python\nprint('<hi>')\n~~~"),
            "Preserve and close dangling tilde code fences"
        )
    }

    @MainActor
    private static func testExportSessionFencing() throws {
        let sessionA = UUID()
        let sessionB = UUID()
        check(
            RecentAnswersView.canCommitExport(isAuthenticated: true, currentSessionID: sessionA, capturedSessionID: sessionA),
            "Allow Markdown export when authenticated session is unchanged"
        )
        check(
            !RecentAnswersView.canCommitExport(isAuthenticated: false, currentSessionID: sessionA, capturedSessionID: sessionA),
            "Deny Markdown export when signed out during NSSavePanel"
        )
        check(
            !RecentAnswersView.canCommitExport(isAuthenticated: true, currentSessionID: sessionB, capturedSessionID: sessionA),
            "Deny Markdown export when sessionID rotated during NSSavePanel"
        )
        check(
            !RecentAnswersView.canCommitExport(
                isAuthenticated: true,
                currentSessionID: sessionA,
                capturedSessionID: sessionA,
                isDeletingAccount: true
            ),
            "Deny Markdown export while account deletion is in progress"
        )

        let fixture = try PresentationFixture()
        defer { fixture.removePreferences() }
        let captured = fixture.manager.sessionID
        check(
            RecentAnswersView.canCommitExport(
                isAuthenticated: fixture.state.isAuthenticated,
                currentSessionID: fixture.manager.sessionID,
                capturedSessionID: captured
            ),
            "Permit export while captured fixture session remains active"
        )
        fixture.state.signOut()
        check(
            !RecentAnswersView.canCommitExport(
                isAuthenticated: fixture.state.isAuthenticated,
                currentSessionID: fixture.manager.sessionID,
                capturedSessionID: captured
            ),
            "Reject export after sign-out completes during modal save panel"
        )
        try fixture.manager.authenticateWithGoogle(identity: GoogleUserIdentity(
            email: ["export-fence-second", "example.com"].joined(separator: "@"),
            displayName: "Second Account",
            subjectId: "export-fence-second-subject"
        ))
        check(
            fixture.state.isAuthenticated
                && !RecentAnswersView.canCommitExport(
                    isAuthenticated: fixture.state.isAuthenticated,
                    currentSessionID: fixture.manager.sessionID,
                    capturedSessionID: captured
                ),
            "Reject export after a second account signs in with a rotated sessionID"
        )
    }
}

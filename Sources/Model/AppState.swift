import Foundation
import SwiftUI
import Combine

public enum AudioSourceType: String, CaseIterable, Identifiable, Sendable {
    case systemAudio = "System Audio"
    case microphone = "Microphone"
    case both = "System + Mic"
    
    public var id: String { rawValue }
    
    public var iconName: String {
        switch self {
        case .systemAudio: return "speaker.wave.2.fill"
        case .microphone: return "mic.fill"
        case .both: return "waveform.and.mic"
        }
    }
}

public enum AIProvider: String, CaseIterable, Identifiable, Sendable {
    case gemini = "Google Gemini Live"
    case openAI = "OpenAI Live (gpt-live-1.1)"
    case openRouter = "OpenRouter"
    
    public var id: String { rawValue }
    
    public var shortName: String {
        switch self {
        case .gemini: return "Gemini"
        case .openAI: return "OpenAI"
        case .openRouter: return "OpenRouter"
        }
    }
    
    public var iconName: String {
        switch self {
        case .gemini: return "bolt.fill"
        case .openAI: return "waveform.circle.fill"
        case .openRouter: return "point.3.connected.trianglepath.dotted"
        }
    }
}

public enum AnsweringMode: String, CaseIterable, Identifiable, Sendable {
    case liveStreaming = "24/7 Cloud Live"
    case localSTT = "Local STT + Fast REST"
    
    public var id: String { rawValue }
    
    public var shortName: String {
        switch self {
        case .liveStreaming: return "Cloud Live"
        case .localSTT: return "Local STT"
        }
    }
}

@MainActor
public final class AppState: ObservableObject {
    public static let shared = AppState()
    
    // Authentication
    public let authManager: AuthManager
    private let defaults: UserDefaults
    private var isUpdatingGeminiKey = false
    private var isUpdatingOpenAIKey = false
    private var isUpdatingOpenRouterKey = false
    private var isApplyingSyncedSettings = false
    private var presentationSessionID: UUID?
    private var isSigningOut = false
    private var cancellables = Set<AnyCancellable>()
    public var onSessionConfigurationChange: (() -> Void)?
    public var onListeningToggleRequested: (() -> Void)?
    public var onSessionStopRequested: (() -> Void)?
    public var onSettingsRequested: (() -> Void)?
    public var onSpeechPreferenceChange: ((Bool) -> Void)?
    
    public var isAuthenticated: Bool {
        authManager.isAuthenticated
    }
    
    public var currentUser: UserProfile? {
        authManager.currentUser
    }

    public var requiredAPIKeyProvider: AIProvider {
        if aiProvider == .openRouter { return .openRouter }
        return answeringMode == .localSTT ? .gemini : aiProvider
    }

    public var usesOpenRouterAnswers: Bool {
        requiredAPIKeyProvider == .openRouter
    }

    public var needsSessionAPIKey: Bool {
        authManager.needsApiKey(for: requiredAPIKeyProvider)
    }

    public func requestSettings() { onSettingsRequested?() }
    
    // Hearing State
    @Published public var isListening: Bool = false
    @Published public var isPaused: Bool = false
    @Published public var audioSource: AudioSourceType {
        didSet {
            defaults.set(audioSource.rawValue, forKey: "mycluely_audio_source")
            if audioSource != oldValue {
                onSessionConfigurationChange?()
                notifySettingsChanged()
            }
        }
    }
    @Published public var audioLevel: Float = 0.0
    @Published public var permissionGranted: Bool = true
    @Published public var permissionMessage: String? = nil
    
    // Answering Engine Mode & Provider
    @Published public var aiProvider: AIProvider {
        didSet {
            defaults.set(aiProvider.rawValue, forKey: "mycluely_ai_provider")
            if aiProvider != oldValue {
                handleProviderChange(aiProvider)
                notifySettingsChanged()
            }
        }
    }
    @Published public var answeringMode: AnsweringMode {
        didSet {
            defaults.set(answeringMode.rawValue, forKey: "mycluely_answering_mode")
            if answeringMode != oldValue {
                handleModeChange(answeringMode)
                notifySettingsChanged()
            }
        }
    }
    @Published public var speakAnswersAloud: Bool {
        didSet {
            defaults.set(speakAnswersAloud, forKey: "mycluely_speak_answers_aloud")
            if speakAnswersAloud != oldValue {
                onSpeechPreferenceChange?(speakAnswersAloud)
                notifySettingsChanged()
            }
        }
    }
    @Published public var liveStreamingStatus: String = "Inactive"
    
    // Speech & QA
    @Published public var liveTranscript: String = ""
    @Published public var activeQA: QAItem? = nil
    @Published public var history: [QAItem] = []
    
    // UI Layout State
    @Published public var isPillMode: Bool = false
    @Published public var showSettings: Bool = false
    @Published public var showHistory: Bool = false
    
    // Configuration
    @Published public var apiKey: String {
        didSet {
            guard !isUpdatingGeminiKey else { return }
            isUpdatingGeminiKey = true
            defer { isUpdatingGeminiKey = false }
            let normalized = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if apiKey != normalized { apiKey = normalized }
            let currentSaved = authManager.currentUser?.geminiApiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if authManager.currentUser != nil, currentSaved != apiKey {
                do { try authManager.saveGeminiApiKey(apiKey) }
                catch {
                    apiKey = oldValue
                    permissionMessage = CredentialStorageError.unavailable.localizedDescription
                    return
                }
            }
            if apiKey != oldValue.trimmingCharacters(in: .whitespacesAndNewlines) { onSessionConfigurationChange?() }
        }
    }
    @Published public var openAIApiKey: String {
        didSet {
            guard !isUpdatingOpenAIKey else { return }
            isUpdatingOpenAIKey = true
            defer { isUpdatingOpenAIKey = false }
            let normalized = openAIApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if openAIApiKey != normalized { openAIApiKey = normalized }
            let currentSaved = authManager.currentUser?.openaiApiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if authManager.currentUser != nil, currentSaved != openAIApiKey {
                do { try authManager.saveOpenAIApiKey(openAIApiKey) }
                catch {
                    openAIApiKey = oldValue
                    permissionMessage = CredentialStorageError.unavailable.localizedDescription
                    return
                }
            }
            if openAIApiKey != oldValue.trimmingCharacters(in: .whitespacesAndNewlines) { onSessionConfigurationChange?() }
        }
    }
    @Published public var openRouterApiKey: String {
        didSet {
            guard !isUpdatingOpenRouterKey else { return }
            isUpdatingOpenRouterKey = true
            defer { isUpdatingOpenRouterKey = false }
            let normalized = openRouterApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if openRouterApiKey != normalized { openRouterApiKey = normalized }
            let currentSaved = authManager.currentUser?.openRouterApiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if authManager.currentUser != nil, currentSaved != openRouterApiKey {
                do { try authManager.saveOpenRouterApiKey(openRouterApiKey) }
                catch {
                    openRouterApiKey = oldValue
                    permissionMessage = CredentialStorageError.unavailable.localizedDescription
                    return
                }
            }
            if openRouterApiKey != oldValue.trimmingCharacters(in: .whitespacesAndNewlines) { onSessionConfigurationChange?() }
        }
    }
    @Published public var geminiLiveModel: String {
        didSet {
            defaults.set(geminiLiveModel, forKey: "mycluely_gemini_live_model")
            if geminiLiveModel != oldValue {
                onSessionConfigurationChange?()
                notifySettingsChanged()
            }
        }
    }
    @Published public var modelName: String {
        didSet {
            defaults.set(modelName, forKey: "mycluely_model_name")
            if modelName != oldValue {
                onSessionConfigurationChange?()
                notifySettingsChanged()
            }
        }
    }
    @Published public var openAIModelName: String {
        didSet {
            defaults.set(openAIModelName, forKey: "mycluely_openai_model_name")
            if openAIModelName != oldValue {
                onSessionConfigurationChange?()
                notifySettingsChanged()
            }
        }
    }
    @Published public var openRouterModelName: String {
        didSet {
            defaults.set(openRouterModelName, forKey: "mycluely_openrouter_model_name")
            if openRouterModelName != oldValue {
                onSessionConfigurationChange?()
                notifySettingsChanged()
            }
        }
    }
    @Published public var autoAnswer: Bool {
        didSet {
            defaults.set(autoAnswer, forKey: "mycluely_auto_answer")
            if autoAnswer != oldValue {
                notifySettingsChanged()
            }
        }
    }
    
    public convenience init() {
        self.init(authManager: .shared, defaults: .standard)
    }

    public init(authManager: AuthManager, defaults: UserDefaults = .standard) {
        self.authManager = authManager
        self.defaults = defaults
        self.presentationSessionID = authManager.isAuthenticated ? authManager.sessionID : nil
        let storedProvider = defaults.string(forKey: "mycluely_ai_provider")
        let storedKey = authManager.currentUser?.geminiApiKey ?? ""
        let storedOpenAIKey = authManager.currentUser?.openaiApiKey ?? ""
        let storedOpenRouterKey = authManager.currentUser?.openRouterApiKey ?? ""

        // Gemini Live Model (gemini-3.8-live or gemini-3.8-live-extended-thinking)
        let storedGeminiLive = defaults.string(forKey: "mycluely_gemini_live_model") ?? "gemini-3.8-live"
        let effectiveGeminiLive: String
        if storedGeminiLive.contains("3.1") || storedGeminiLive.contains("2.0") || storedGeminiLive.isEmpty {
            effectiveGeminiLive = "gemini-3.8-live"
        } else {
            effectiveGeminiLive = storedGeminiLive
        }

        // Gemini 3.8 Series Catalog REST Model (default gemini-3.8-flash)
        let storedModel = defaults.string(forKey: "mycluely_model_name")
            ?? defaults.string(forKey: "audiohud_model_name") ?? "gemini-3.8-flash"
        let effectiveModel: String
        if storedModel.contains("2.5") || storedModel.contains("3.1") || storedModel.isEmpty {
            effectiveModel = "gemini-3.8-flash"
        } else {
            effectiveModel = storedModel
        }

        // OpenAI Model (default gpt-live-1.1, realtime gpt-realtime-2.1)
        let storedOpenAIModel = defaults.string(forKey: "mycluely_openai_model_name") ?? "gpt-live-1.1"
        let effectiveOpenAIModel: String
        if storedOpenAIModel == "gpt-realtime" || storedOpenAIModel.contains("gpt-4o-realtime-preview") {
            effectiveOpenAIModel = "gpt-realtime-2.1"
        } else if storedOpenAIModel.contains("gpt-live") {
            effectiveOpenAIModel = "gpt-live-1.1"
        } else if storedOpenAIModel.contains("realtime") {
            effectiveOpenAIModel = "gpt-realtime-2.1"
        } else if storedOpenAIModel.isEmpty {
            effectiveOpenAIModel = "gpt-live-1.1"
        } else {
            effectiveOpenAIModel = storedOpenAIModel
        }
        
        let storedOpenRouterModel = defaults.string(forKey: "mycluely_openrouter_model_name")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let effectiveOpenRouterModel = storedOpenRouterModel.isEmpty ? "openrouter/auto" : storedOpenRouterModel
        
        let storedAuto = (defaults.object(forKey: "mycluely_auto_answer")
            ?? defaults.object(forKey: "audiohud_auto_answer")) as? Bool ?? true
        let storedSource = defaults.string(forKey: "mycluely_audio_source")
            ?? defaults.string(forKey: "audiohud_audio_source")
        let storedMode = defaults.string(forKey: "mycluely_answering_mode")
            ?? defaults.string(forKey: "audiohud_answering_mode")
        let storedSpeak = defaults.object(forKey: "mycluely_speak_answers_aloud") as? Bool
            ?? defaults.bool(forKey: "audiohud_speak_answers_aloud")
        
        self.aiProvider = storedProvider.flatMap { stored in
            if stored.caseInsensitiveCompare("openrouter") == .orderedSame {
                return .openRouter
            }
            if stored.contains("OpenAI") || stored.contains("gpt-live") || stored.contains("gpt-realtime") {
                return .openAI
            }
            return AIProvider(rawValue: stored)
        } ?? .gemini
        self.apiKey = storedKey
        self.openAIApiKey = storedOpenAIKey
        self.openRouterApiKey = storedOpenRouterKey
        self.geminiLiveModel = effectiveGeminiLive
        self.modelName = effectiveModel
        self.openAIModelName = effectiveOpenAIModel
        self.openRouterModelName = effectiveOpenRouterModel
        self.autoAnswer = storedAuto
        // Default to Microphone
        self.audioSource = storedSource.flatMap { AudioSourceType(rawValue: $0) } ?? .microphone
        // Default to 24/7 Cloud Live Streaming
        self.answeringMode = storedMode.flatMap { AnsweringMode(rawValue: $0) } ?? .liveStreaming
        self.speakAnswersAloud = storedSpeak
        authManager.bindAppState(self)
        
        // Forward AuthManager updates to trigger UI refresh
        authManager.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        if authManager.isAuthenticated && authManager.isFirebaseConfigured {
            Task { @MainActor [weak self] in
                await self?.authManager.refreshFromCloudOnLaunch()
            }
        }
    }
    
    /// Stop the old session even when the new account uses the same provider keys.
    @discardableResult
    public func synchronizeAuthentication(using source: AuthManager? = nil) -> Bool {
        let manager = source ?? authManager
        let owner = manager.isAuthenticated ? manager.sessionID : nil
        guard presentationSessionID != owner else { return false }
        presentationSessionID = owner
        if !isSigningOut { onSessionStopRequested?() }
        clearAccountPresentation()
        hydrateAccountKeys(from: manager.currentUser)
        return true
    }

    public func hydrateProviderKey(_ trimmedKey: String, for provider: AIProvider) {
        switch provider {
        case .gemini:
            let previous = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let wasUpdating = isUpdatingGeminiKey
            isUpdatingGeminiKey = true
            apiKey = trimmedKey
            isUpdatingGeminiKey = wasUpdating
            if trimmedKey != previous { onSessionConfigurationChange?() }
        case .openAI:
            let previous = openAIApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let wasUpdating = isUpdatingOpenAIKey
            isUpdatingOpenAIKey = true
            openAIApiKey = trimmedKey
            isUpdatingOpenAIKey = wasUpdating
            if trimmedKey != previous { onSessionConfigurationChange?() }
        case .openRouter:
            let previous = openRouterApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let wasUpdating = isUpdatingOpenRouterKey
            isUpdatingOpenRouterKey = true
            openRouterApiKey = trimmedKey
            isUpdatingOpenRouterKey = wasUpdating
            if trimmedKey != previous { onSessionConfigurationChange?() }
        }
    }

    public func signOut() {
        onSessionStopRequested?()
        isSigningOut = true
        defer { isSigningOut = false }
        authManager.signOut()
        presentationSessionID = nil
        clearAccountPresentation()
        hydrateAccountKeys(from: nil)
    }

    public func deleteAccount() throws {
        onSessionStopRequested?()
        isSigningOut = true
        defer { isSigningOut = false }
        try authManager.deleteCurrentAccount()
        presentationSessionID = nil
        clearAccountPresentation()
        hydrateAccountKeys(from: nil)
    }

    public func deleteAccountAsync() async throws {
        onSessionStopRequested?()
        isSigningOut = true
        defer { isSigningOut = false }
        try await authManager.deleteCurrentAccountAsync()
        presentationSessionID = nil
        clearAccountPresentation()
        hydrateAccountKeys(from: nil)
    }

    public func currentSyncedSettings() -> SyncedUserSettings {
        SyncedUserSettings(
            audioSource: audioSource.rawValue,
            aiProvider: aiProvider.rawValue,
            answeringMode: answeringMode.rawValue,
            geminiLiveModel: geminiLiveModel,
            modelName: modelName,
            openAIModelName: openAIModelName,
            openRouterModelName: openRouterModelName,
            autoAnswer: autoAnswer,
            speakAnswersAloud: speakAnswersAloud
        )
    }

    public func applySyncedSettings(_ settings: SyncedUserSettings) {
        let previous = isApplyingSyncedSettings
        isApplyingSyncedSettings = true
        defer { isApplyingSyncedSettings = previous }

        if let parsedSource = AudioSourceType(rawValue: settings.audioSource), audioSource != parsedSource {
            audioSource = parsedSource
        }
        let parsedProvider: AIProvider? = {
            if let exact = AIProvider(rawValue: settings.aiProvider) { return exact }
            if settings.aiProvider.caseInsensitiveCompare("openrouter") == .orderedSame { return .openRouter }
            if settings.aiProvider.contains("OpenAI") || settings.aiProvider.contains("gpt-live") { return .openAI }
            return nil
        }()
        if let parsedProvider, aiProvider != parsedProvider {
            aiProvider = parsedProvider
        }
        if let parsedMode = AnsweringMode(rawValue: settings.answeringMode), answeringMode != parsedMode {
            answeringMode = parsedMode
        }
        if !settings.geminiLiveModel.isEmpty, geminiLiveModel != settings.geminiLiveModel {
            geminiLiveModel = settings.geminiLiveModel
        }
        if !settings.modelName.isEmpty, modelName != settings.modelName {
            modelName = settings.modelName
        }
        if !settings.openAIModelName.isEmpty {
            let normalizedOpenAIModel = settings.openAIModelName.contains("gpt-live")
                ? "gpt-live-1.1"
                : settings.openAIModelName
            if openAIModelName != normalizedOpenAIModel {
                openAIModelName = normalizedOpenAIModel
            }
        }
        if !settings.openRouterModelName.isEmpty, openRouterModelName != settings.openRouterModelName {
            openRouterModelName = settings.openRouterModelName
        }
        if autoAnswer != settings.autoAnswer {
            autoAnswer = settings.autoAnswer
        }
        if speakAnswersAloud != settings.speakAnswersAloud {
            speakAnswersAloud = settings.speakAnswersAloud
        }
    }

    private func notifySettingsChanged() {
        guard !isApplyingSyncedSettings, isAuthenticated else { return }
        authManager.scheduleCloudSettingsSync(currentSyncedSettings())
    }

    private func clearAccountPresentation() {
        liveTranscript = ""
        activeQA = nil
        history.removeAll()
        showSettings = false
        showHistory = false
        isListening = false
        isPaused = false
        liveStreamingStatus = "Inactive"
        audioLevel = 0
        permissionMessage = nil
    }

    private func hydrateAccountKeys(from profile: UserProfile?) {
        // Reading a restored profile must never persist credentials from the old UI.
        let previousGeminiUpdate = isUpdatingGeminiKey
        let previousOpenAIUpdate = isUpdatingOpenAIKey
        let previousOpenRouterUpdate = isUpdatingOpenRouterKey
        isUpdatingGeminiKey = true
        isUpdatingOpenAIKey = true
        isUpdatingOpenRouterKey = true
        defer {
            isUpdatingGeminiKey = previousGeminiUpdate
            isUpdatingOpenAIKey = previousOpenAIUpdate
            isUpdatingOpenRouterKey = previousOpenRouterUpdate
        }
        apiKey = profile?.geminiApiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        openAIApiKey = profile?.openaiApiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        openRouterApiKey = profile?.openRouterApiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    
    public func handleModeChange(_ mode: AnsweringMode) {
        onSessionConfigurationChange?()
    }
    
    public func handleProviderChange(_ provider: AIProvider) {
        onSessionConfigurationChange?()
    }
    
    public func togglePause() {
        onListeningToggleRequested?()
    }
    
    public func dismissActiveQA() {
        if var current = activeQA {
            if current.status == .generating {
                current.status = .error("The answer was dismissed before it completed.")
            }
            history.removeAll { $0.id == current.id }
            history.insert(current, at: 0)
            if history.count > 30 { history.removeLast() }
        }
        activeQA = nil
    }
    
    public func clearHistory() {
        history.removeAll()
    }
}

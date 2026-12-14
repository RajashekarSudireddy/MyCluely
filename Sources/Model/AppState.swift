import AppKit
import Foundation
import SwiftUI
import Combine
import CryptoKit

@MainActor
public protocol SensitiveClipboard: AnyObject {
    var changeCount: Int { get }
    @discardableResult
    func writeString(_ text: String) -> Int
    func clear()
}

@MainActor
public final class SystemSensitiveClipboard: SensitiveClipboard {
    public static let shared = SystemSensitiveClipboard()
    private let pasteboard: NSPasteboard

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    public var changeCount: Int {
        pasteboard.changeCount
    }

    @discardableResult
    public func writeString(_ text: String) -> Int {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        return pasteboard.changeCount
    }

    public func clear() {
        pasteboard.clearContents()
    }
}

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

public enum HUDAnchorPosition: String, CaseIterable, Identifiable, Sendable {
    case topRight = "Top Right"
    case topCenter = "Top Center"
    case floatingFree = "Floating Free"

    public var id: String { rawValue }

    public var subtitle: String {
        switch self {
        case .topRight: return "Recommended"
        case .topCenter: return "Notch Friendly"
        case .floatingFree: return "Draggable"
        }
    }

    public var iconName: String {
        switch self {
        case .topRight: return "arrow.up.to.line"
        case .topCenter: return "rectangle.topthird.inset.filled"
        case .floatingFree: return "hand.raised"
        }
    }
}

@MainActor
public final class AppState: ObservableObject {
    public static let shared = AppState()
    
    // Authentication
    public let authManager: AuthManager
    private let defaults: UserDefaults
    private let clipboard: any SensitiveClipboard
    private var lastCopiedPasteboardChangeCount: Int?
    private var isUpdatingGeminiKey = false
    private var isUpdatingOpenAIKey = false
    private var isUpdatingOpenRouterKey = false
    private var isApplyingSyncedSettings = false
    private var isLoadingAccountPreferences = false
    private var activePreferenceScope: String?
    private var presentationSessionID: UUID?
    private var isSigningOut = false
    private var cancellables = Set<AnyCancellable>()
    public var onSessionConfigurationChange: (() -> Void)?
    public var onListeningToggleRequested: (() -> Void)?
    public var onSessionStopRequested: (() -> Void)?
    public var onSettingsRequested: (() -> Void)?
    public var onSpeechPreferenceChange: ((Bool) -> Void)?
    public var onManualQuestionRequested: ((String) -> Void)?
    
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
    @Published public var sessionStartedAt: Date? = nil
    @Published public var audioSource: AudioSourceType {
        didSet {
            guard !isLoadingAccountPreferences else { return }
            persistPreference(audioSource.rawValue, baseKey: "mycluely_audio_source")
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
            guard !isLoadingAccountPreferences else { return }
            persistPreference(aiProvider.rawValue, baseKey: "mycluely_ai_provider")
            if aiProvider != oldValue {
                handleProviderChange(aiProvider)
                notifySettingsChanged()
            }
        }
    }
    @Published public var answeringMode: AnsweringMode {
        didSet {
            guard !isLoadingAccountPreferences else { return }
            persistPreference(answeringMode.rawValue, baseKey: "mycluely_answering_mode")
            if answeringMode != oldValue {
                handleModeChange(answeringMode)
                notifySettingsChanged()
            }
        }
    }
    @Published public var speakAnswersAloud: Bool {
        didSet {
            guard !isLoadingAccountPreferences else { return }
            persistPreference(speakAnswersAloud, baseKey: "mycluely_speak_answers_aloud")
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
    @Published public var hudAnchorPosition: HUDAnchorPosition {
        didSet {
            guard !isLoadingAccountPreferences else { return }
            persistPreference(hudAnchorPosition.rawValue, baseKey: "mycluely_hud_anchor_position")
        }
    }
    @Published public var hudBackdropOpacity: Double {
        didSet {
            let clamped = min(0.98, max(0.40, hudBackdropOpacity))
            if hudBackdropOpacity != clamped {
                hudBackdropOpacity = clamped
                return
            }
            guard !isLoadingAccountPreferences else { return }
            persistPreference(clamped, baseKey: "mycluely_hud_backdrop_opacity")
        }
    }
    @Published public var hudShowInAllSpaces: Bool {
        didSet {
            guard !isLoadingAccountPreferences else { return }
            persistPreference(hudShowInAllSpaces, baseKey: "mycluely_hud_show_all_spaces")
        }
    }
    @Published public var hudExcludeFromScreenShare: Bool {
        didSet {
            guard !isLoadingAccountPreferences else { return }
            persistPreference(hudExcludeFromScreenShare, baseKey: "mycluely_hud_exclude_screen_share")
        }
    }
    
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
            guard !isLoadingAccountPreferences else { return }
            persistPreference(geminiLiveModel, baseKey: "mycluely_gemini_live_model")
            if geminiLiveModel != oldValue {
                onSessionConfigurationChange?()
                notifySettingsChanged()
            }
        }
    }
    @Published public var modelName: String {
        didSet {
            guard !isLoadingAccountPreferences else { return }
            persistPreference(modelName, baseKey: "mycluely_model_name")
            if modelName != oldValue {
                onSessionConfigurationChange?()
                notifySettingsChanged()
            }
        }
    }
    @Published public var openAIModelName: String {
        didSet {
            guard !isLoadingAccountPreferences else { return }
            persistPreference(openAIModelName, baseKey: "mycluely_openai_model_name")
            if openAIModelName != oldValue {
                onSessionConfigurationChange?()
                notifySettingsChanged()
            }
        }
    }
    @Published public var openRouterModelName: String {
        didSet {
            guard !isLoadingAccountPreferences else { return }
            persistPreference(openRouterModelName, baseKey: "mycluely_openrouter_model_name")
            if openRouterModelName != oldValue {
                onSessionConfigurationChange?()
                notifySettingsChanged()
            }
        }
    }
    @Published public var autoAnswer: Bool {
        didSet {
            guard !isLoadingAccountPreferences else { return }
            persistPreference(autoAnswer, baseKey: "mycluely_auto_answer")
            if autoAnswer != oldValue {
                notifySettingsChanged()
            }
        }
    }

    private struct ResolvedPreferences {
        var audioSource: AudioSourceType = .microphone
        var aiProvider: AIProvider = .gemini
        var answeringMode: AnsweringMode = .liveStreaming
        var speakAnswersAloud: Bool = false
        var hudAnchorPosition: HUDAnchorPosition = .topRight
        var hudBackdropOpacity: Double = 0.88
        var hudShowInAllSpaces: Bool = true
        var hudExcludeFromScreenShare: Bool = true
        var geminiLiveModel: String = "gemini-4-live"
        var modelName: String = "gemini-3.8-flash"
        var openAIModelName: String = "gpt-live-1.1"
        var openRouterModelName: String = "openrouter/auto"
        var autoAnswer: Bool = true
    }

    private static let preferenceBaseKeys: [String] = [
        "mycluely_audio_source",
        "mycluely_ai_provider",
        "mycluely_answering_mode",
        "mycluely_speak_answers_aloud",
        "mycluely_hud_anchor_position",
        "mycluely_hud_backdrop_opacity",
        "mycluely_hud_show_all_spaces",
        "mycluely_hud_exclude_screen_share",
        "mycluely_gemini_live_model",
        "mycluely_model_name",
        "mycluely_openai_model_name",
        "mycluely_openrouter_model_name",
        "mycluely_auto_answer"
    ]

    public static func preferenceScope(accountID: String, authProvider: AuthProvider) -> String {
        let normalizedID = accountID.trimmingCharacters(in: .whitespacesAndNewlines)
        let material = "\(authProvider.rawValue)|\(normalizedID)"
        let digest = SHA256.hash(data: Data(material.utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    public static func preferenceScope(for user: UserProfile) -> String {
        preferenceScope(accountID: user.id, authProvider: user.authProvider)
    }

    internal static func scopedPreferenceKey(_ baseKey: String, scope: String) -> String {
        "mycluely_acct_\(scope)_\(baseKey)"
    }

    private func persistPreference(_ value: Any, baseKey: String) {
        guard let scope = activePreferenceScope else { return }
        defaults.set(value, forKey: Self.scopedPreferenceKey(baseKey, scope: scope))
    }

    private static func readPreferences(for user: UserProfile?, defaults: UserDefaults) -> ResolvedPreferences {
        guard let user else { return ResolvedPreferences() }
        return readPreferences(accountID: user.id, authProvider: user.authProvider, defaults: defaults)
    }

    private static func readPreferences(
        accountID: String,
        authProvider: AuthProvider,
        defaults: UserDefaults
    ) -> ResolvedPreferences {
        let trimmedID = accountID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else {
            return ResolvedPreferences()
        }
        let scope = preferenceScope(accountID: trimmedID, authProvider: authProvider)

        func stringValue(_ baseKey: String) -> String? {
            defaults.string(forKey: scopedPreferenceKey(baseKey, scope: scope))
        }

        func objectValue(_ baseKey: String) -> Any? {
            defaults.object(forKey: scopedPreferenceKey(baseKey, scope: scope))
        }

        let storedProvider = stringValue("mycluely_ai_provider")
        let storedGeminiLive = stringValue("mycluely_gemini_live_model") ?? "gemini-4-live"
        let effectiveGeminiLive = normalizeGeminiLiveModel(storedGeminiLive)

        let storedModel = stringValue("mycluely_model_name") ?? "gemini-3.8-flash"
        let effectiveModel: String = (storedModel.contains("2.5") || storedModel.contains("3.1") || storedModel.isEmpty)
            ? "gemini-3.8-flash"
            : storedModel

        let storedOpenAIModel = stringValue("mycluely_openai_model_name") ?? "gpt-live-1.1"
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

        let storedOpenRouterModel = stringValue("mycluely_openrouter_model_name")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let effectiveOpenRouterModel = storedOpenRouterModel.isEmpty ? "openrouter/auto" : storedOpenRouterModel

        let storedAuto = objectValue("mycluely_auto_answer") as? Bool ?? true
        let storedSource = stringValue("mycluely_audio_source")
        let storedMode = stringValue("mycluely_answering_mode")
        let storedSpeak = objectValue("mycluely_speak_answers_aloud") as? Bool ?? false

        let storedHUDAnchor = stringValue("mycluely_hud_anchor_position")
        let storedHUDOpacity = objectValue("mycluely_hud_backdrop_opacity") as? Double ?? 0.88
        let storedHUDAllSpaces = objectValue("mycluely_hud_show_all_spaces") as? Bool ?? true
        let storedHUDStealth = objectValue("mycluely_hud_exclude_screen_share") as? Bool ?? true

        let parsedProvider: AIProvider = storedProvider.flatMap { stored in
            if stored.caseInsensitiveCompare("openrouter") == .orderedSame {
                return .openRouter
            }
            if stored.contains("OpenAI") || stored.contains("gpt-live") || stored.contains("gpt-realtime") {
                return .openAI
            }
            return AIProvider(rawValue: stored)
        } ?? .gemini

        return ResolvedPreferences(
            audioSource: storedSource.flatMap { AudioSourceType(rawValue: $0) } ?? .microphone,
            aiProvider: parsedProvider,
            answeringMode: storedMode.flatMap { AnsweringMode(rawValue: $0) } ?? .liveStreaming,
            speakAnswersAloud: storedSpeak,
            hudAnchorPosition: storedHUDAnchor.flatMap { HUDAnchorPosition(rawValue: $0) } ?? .topRight,
            hudBackdropOpacity: min(0.98, max(0.40, storedHUDOpacity)),
            hudShowInAllSpaces: storedHUDAllSpaces,
            hudExcludeFromScreenShare: storedHUDStealth,
            geminiLiveModel: effectiveGeminiLive,
            modelName: effectiveModel,
            openAIModelName: effectiveOpenAIModel,
            openRouterModelName: effectiveOpenRouterModel,
            autoAnswer: storedAuto
        )
    }

    private func applyLoadedPreferences(_ prefs: ResolvedPreferences) {
        let previous = isLoadingAccountPreferences
        isLoadingAccountPreferences = true
        defer { isLoadingAccountPreferences = previous }

        hudAnchorPosition = prefs.hudAnchorPosition
        hudBackdropOpacity = prefs.hudBackdropOpacity
        hudShowInAllSpaces = prefs.hudShowInAllSpaces
        hudExcludeFromScreenShare = prefs.hudExcludeFromScreenShare
        aiProvider = prefs.aiProvider
        geminiLiveModel = prefs.geminiLiveModel
        modelName = prefs.modelName
        openAIModelName = prefs.openAIModelName
        openRouterModelName = prefs.openRouterModelName
        autoAnswer = prefs.autoAnswer
        audioSource = prefs.audioSource
        answeringMode = prefs.answeringMode
        speakAnswersAloud = prefs.speakAnswersAloud
    }

    public func clearScopedPreferences(accountID: String, authProvider: AuthProvider) {
        let trimmed = accountID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let scope = Self.preferenceScope(accountID: trimmed, authProvider: authProvider)
        for baseKey in Self.preferenceBaseKeys {
            defaults.removeObject(forKey: Self.scopedPreferenceKey(baseKey, scope: scope))
        }
    }

    public func clearScopedPreferences(for user: UserProfile) {
        clearScopedPreferences(accountID: user.id, authProvider: user.authProvider)
    }

    public func savedSyncedSettings(accountID: String, authProvider: AuthProvider) -> SyncedUserSettings {
        let prefs = Self.readPreferences(accountID: accountID, authProvider: authProvider, defaults: defaults)
        return SyncedUserSettings(
            audioSource: prefs.audioSource.rawValue,
            aiProvider: prefs.aiProvider.rawValue,
            answeringMode: prefs.answeringMode.rawValue,
            geminiLiveModel: prefs.geminiLiveModel,
            modelName: prefs.modelName,
            openAIModelName: prefs.openAIModelName,
            openRouterModelName: prefs.openRouterModelName,
            autoAnswer: prefs.autoAnswer,
            speakAnswersAloud: prefs.speakAnswersAloud
        )
    }
    
    public convenience init() {
        self.init(authManager: .shared, defaults: .standard, clipboard: SystemSensitiveClipboard.shared)
    }

    public init(
        authManager: AuthManager,
        defaults: UserDefaults = .standard,
        clipboard: (any SensitiveClipboard)? = nil
    ) {
        self.authManager = authManager
        self.defaults = defaults
        self.clipboard = clipboard ?? SystemSensitiveClipboard.shared
        self.presentationSessionID = authManager.isAuthenticated ? authManager.sessionID : nil
        let initialUser = authManager.isAuthenticated ? authManager.currentUser : nil
        self.activePreferenceScope = initialUser.map(Self.preferenceScope(for:))
        let prefs = Self.readPreferences(for: initialUser, defaults: defaults)
        let storedKey = authManager.currentUser?.geminiApiKey ?? ""
        let storedOpenAIKey = authManager.currentUser?.openaiApiKey ?? ""
        let storedOpenRouterKey = authManager.currentUser?.openRouterApiKey ?? ""

        self.hudAnchorPosition = prefs.hudAnchorPosition
        self.hudBackdropOpacity = prefs.hudBackdropOpacity
        self.hudShowInAllSpaces = prefs.hudShowInAllSpaces
        self.hudExcludeFromScreenShare = prefs.hudExcludeFromScreenShare
        self.aiProvider = prefs.aiProvider
        self.apiKey = storedKey
        self.openAIApiKey = storedOpenAIKey
        self.openRouterApiKey = storedOpenRouterKey
        self.geminiLiveModel = prefs.geminiLiveModel
        self.modelName = prefs.modelName
        self.openAIModelName = prefs.openAIModelName
        self.openRouterModelName = prefs.openRouterModelName
        self.autoAnswer = prefs.autoAnswer
        self.audioSource = prefs.audioSource
        self.answeringMode = prefs.answeringMode
        self.speakAnswersAloud = prefs.speakAnswersAloud
        authManager.bindAppState(self)
        
        // Forward AuthManager updates to trigger UI refresh
        authManager.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        if authManager.isAuthenticated && authManager.isFirebaseConfigured {
            authManager.scheduleLaunchCloudRefresh()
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
        let activeUser = manager.isAuthenticated ? manager.currentUser : nil
        activePreferenceScope = activeUser.map(Self.preferenceScope(for:))
        clearAccountPresentation()
        applyLoadedPreferences(Self.readPreferences(for: activeUser, defaults: defaults))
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
        activePreferenceScope = nil
        clearAccountPresentation()
        applyLoadedPreferences(ResolvedPreferences())
        hydrateAccountKeys(from: nil)
    }

    public func signOutAsync() async {
        let capturedSessionID = authManager.sessionID
        onSessionStopRequested?()
        clearAccountPresentation()
        await authManager.signOutAsync()
        guard !authManager.isAuthenticated || authManager.sessionID == capturedSessionID else { return }
        isSigningOut = true
        defer { isSigningOut = false }
        presentationSessionID = nil
        activePreferenceScope = nil
        clearAccountPresentation()
        applyLoadedPreferences(ResolvedPreferences())
        hydrateAccountKeys(from: nil)
    }

    public func deleteAccount() throws {
        onSessionStopRequested?()
        isSigningOut = true
        defer { isSigningOut = false }
        let deletedUser = authManager.currentUser
        try authManager.deleteCurrentAccount()
        if let deletedUser { clearScopedPreferences(for: deletedUser) }
        presentationSessionID = nil
        activePreferenceScope = nil
        clearAccountPresentation()
        applyLoadedPreferences(ResolvedPreferences())
        hydrateAccountKeys(from: nil)
    }

    public func deleteAccountAsync() async throws {
        let capturedSessionID = authManager.sessionID
        let deletedUser = authManager.currentUser
        onSessionStopRequested?()
        try await authManager.deleteCurrentAccountAsync()
        if let deletedUser,
           (!authManager.isAuthenticated
                || authManager.currentUser?.id != deletedUser.id
                || authManager.currentUser?.authProvider != deletedUser.authProvider) {
            clearScopedPreferences(for: deletedUser)
        }
        guard !authManager.isAuthenticated || authManager.sessionID == capturedSessionID else { return }
        isSigningOut = true
        defer { isSigningOut = false }
        presentationSessionID = nil
        activePreferenceScope = nil
        clearAccountPresentation()
        applyLoadedPreferences(ResolvedPreferences())
        hydrateAccountKeys(from: nil)
    }

    public static func normalizeGeminiLiveModel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty
            || trimmed == "gemini-3.8-live"
            || trimmed.contains("3.1")
            || trimmed.contains("2.0") {
            return "gemini-4-live"
        }
        return trimmed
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
        if !settings.geminiLiveModel.isEmpty {
            let normalizedGeminiLive = Self.normalizeGeminiLiveModel(settings.geminiLiveModel)
            if geminiLiveModel != normalizedGeminiLive {
                geminiLiveModel = normalizedGeminiLive
            }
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

    public func copySensitiveTextToClipboard(_ text: String) {
        guard !text.isEmpty else { return }
        lastCopiedPasteboardChangeCount = clipboard.writeString(text)
    }

    public func clearOwnedClipboardIfUnchanged() {
        guard let recordedCount = lastCopiedPasteboardChangeCount else { return }
        lastCopiedPasteboardChangeCount = nil
        if clipboard.changeCount == recordedCount {
            clipboard.clear()
        }
    }

    public func clearLiveTranscript() {
        liveTranscript = ""
        SpeechTranscriber.shared.clearTranscriptBuffer()
        GeminiLiveClient.shared.clearInputTranscriptBuffer()
    }

    private func clearAccountPresentation() {
        clearLiveTranscript()
        clearOwnedClipboardIfUnchanged()
        activeQA = nil
        history.removeAll()
        showSettings = false
        showHistory = false
        isListening = false
        isPaused = false
        sessionStartedAt = nil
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

    public func deleteHistoryItem(id: UUID) {
        history.removeAll { $0.id == id }
    }

    public func toggleBookmark(for id: UUID) {
        if let index = history.firstIndex(where: { $0.id == id }) {
            history[index].isBookmarked.toggle()
        }
        if var active = activeQA, active.id == id {
            active.isBookmarked.toggle()
            activeQA = active
        }
    }

    public func submitManualQuestion(_ rawQuestion: String) {
        let trimmed = rawQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isAuthenticated else { return }
        if let handler = onManualQuestionRequested {
            handler(trimmed)
            return
        }
        if activeQA != nil {
            dismissActiveQA()
        }
        let providerLabel: String = usesOpenRouterAnswers
            ? AnswerService.providerDisplayLabel(for: openRouterModelName, backend: .openRouter)
            : AnswerService.providerDisplayLabel(for: modelName, backend: .gemini)
        let item = QAItem(
            question: trimmed,
            answer: "",
            status: .generating,
            providerLabel: providerLabel,
            sourceLabel: "Manual Ask"
        )
        activeQA = item
        AnswerService.shared.generateAnswer(for: item)
    }
}

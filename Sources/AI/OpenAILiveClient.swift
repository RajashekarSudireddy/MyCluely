import Foundation
import AVFoundation
import AppKit

public final class OpenAILiveClient: @unchecked Sendable {
    public static let shared = OpenAILiveClient()

    static let primaryModelName = "gpt-live-1.1"
    static let fallbackModelName = "gpt-realtime-2.1"
    static let maxReconnectAttempts = 3
    static let maxPlaybackChunkBytes = 96_000
    static let maxPlaybackBase64Bytes = ((maxPlaybackChunkBytes + 2) / 3) * 4
    static let maxPendingPlaybackBuffers = 64

    enum FailureAction: Equatable {
        case fallbackToRealtimeModel(String)
        case stopAuthFailure(String)
        case stopConfigurationError(String)
        case reconnect(attempt: Int, backoffSeconds: Double)
        case stopReconnectExhausted(String)
    }

    struct TurnState {
        static let maxPendingTranscriptCount = 40
        static let maxTranscriptCharacters = 800
        static let maxSpokenQuestionCharacters = 1_000
        static let maxAnswerCharacters = 32_000

        private(set) var latestUserItemID: String? = nil
        private(set) var currentSpokenQuestion: String = ""
        private(set) var currentAnswerAccumulator: String = ""
        private(set) var activeResponseQAID: UUID? = nil
        private(set) var activeResponseUserItemID: String? = nil
        private(set) var isAudioMutedForInterruption: Bool = false

        private var answerCharacterCount: Int = 0
        private var qaIDByUserItemID: [String: UUID] = [:]
        private var preboundQAIDByUserItemID: [String: UUID] = [:]
        private var userItemIDOrder: [String] = []
        private var pendingTranscriptByUserItemID: [String: String] = [:]
        private var pendingTranscriptOrder: [String] = []
        private var lastUnlabeledQAID: UUID? = nil

        internal var pendingTranscriptCount: Int { pendingTranscriptByUserItemID.count }
        internal func pendingTranscript(for itemID: String) -> String? { pendingTranscriptByUserItemID[itemID] }

        private static func rollingTail(_ text: String, maxCharacters: Int) -> String {
            guard maxCharacters > 0, text.count > maxCharacters else { return text }
            let startIdx = text.index(text.endIndex, offsetBy: -maxCharacters)
            return String(text[startIdx...])
        }

        private static func boundedPrefix(_ text: String, maxCharacters: Int) -> String {
            guard maxCharacters > 0,
                  let cutoff = text.index(text.startIndex, offsetBy: maxCharacters, limitedBy: text.endIndex),
                  cutoff < text.endIndex else {
                return text
            }
            return String(text[..<cutoff])
        }

        mutating func prepareManualTurn(qaID: UUID, itemID: String, question: String) {
            let boundedQuestion = Self.boundedPrefix(question, maxCharacters: Self.maxSpokenQuestionCharacters)
            latestUserItemID = itemID
            currentSpokenQuestion = boundedQuestion
            currentAnswerAccumulator = ""
            answerCharacterCount = 0
            activeResponseQAID = qaID
            activeResponseUserItemID = itemID
            isAudioMutedForInterruption = false
            preboundQAIDByUserItemID[itemID] = qaID
            recordMapping(userItemID: itemID, qaID: qaID)
            recordPendingTranscript(boundedQuestion, for: itemID)
            lastUnlabeledQAID = nil
        }

        mutating func onSpeechStarted(itemID: String?) -> (interruptedQAID: UUID?, partialAnswer: String) {
            let interruptedID = activeResponseQAID
            let partial = currentAnswerAccumulator
            activeResponseQAID = nil
            activeResponseUserItemID = nil
            currentAnswerAccumulator = ""
            answerCharacterCount = 0
            currentSpokenQuestion = ""
            isAudioMutedForInterruption = true
            if let itemID, !itemID.isEmpty {
                latestUserItemID = itemID
                if let early = pendingTranscriptByUserItemID[itemID] {
                    currentSpokenQuestion = Self.boundedPrefix(early, maxCharacters: Self.maxSpokenQuestionCharacters)
                }
            } else {
                latestUserItemID = nil
            }
            return (interruptedID, partial)
        }

        mutating func onUserItemCommittedOrCreated(itemID: String?) {
            guard let itemID, !itemID.isEmpty else { return }
            if latestUserItemID != itemID {
                latestUserItemID = itemID
                let stored = pendingTranscriptByUserItemID[itemID] ?? ""
                currentSpokenQuestion = Self.boundedPrefix(stored, maxCharacters: Self.maxSpokenQuestionCharacters)
            }
        }

        mutating func onResponseCreated() {
            currentAnswerAccumulator = ""
            answerCharacterCount = 0
            activeResponseQAID = nil
            isAudioMutedForInterruption = false
            activeResponseUserItemID = latestUserItemID
            if let userItemID = activeResponseUserItemID {
                let stored = pendingTranscriptByUserItemID[userItemID] ?? ""
                currentSpokenQuestion = Self.boundedPrefix(stored, maxCharacters: Self.maxSpokenQuestionCharacters)
            }
        }

        mutating func onAnswerDelta(_ delta: String) -> (qaID: UUID, question: String, fullAnswer: String, didAppend: Bool) {
            isAudioMutedForInterruption = false
            var didAppend = false
            if answerCharacterCount < Self.maxAnswerCharacters, !delta.isEmpty {
                let remaining = Self.maxAnswerCharacters - answerCharacterCount
                let toAppend = Self.boundedPrefix(delta, maxCharacters: remaining)
                if !toAppend.isEmpty {
                    currentAnswerAccumulator += toAppend
                    answerCharacterCount += toAppend.count
                    didAppend = true
                }
            }
            let qaID: UUID
            if let existing = activeResponseQAID {
                qaID = existing
            } else {
                let userItemID = activeResponseUserItemID ?? latestUserItemID
                activeResponseUserItemID = userItemID
                let fresh: UUID
                if let userItemID, let prebound = preboundQAIDByUserItemID.removeValue(forKey: userItemID) {
                    fresh = prebound
                } else {
                    fresh = UUID()
                }
                activeResponseQAID = fresh
                qaID = fresh
                didAppend = true
                if let userItemID, !userItemID.isEmpty {
                    recordMapping(userItemID: userItemID, qaID: fresh)
                    if let earlyTranscript = pendingTranscriptByUserItemID[userItemID], !earlyTranscript.isEmpty {
                        currentSpokenQuestion = Self.boundedPrefix(earlyTranscript, maxCharacters: Self.maxSpokenQuestionCharacters)
                    }
                }
                if currentSpokenQuestion.isEmpty {
                    lastUnlabeledQAID = fresh
                } else {
                    lastUnlabeledQAID = nil
                }
            }
            let question = !currentSpokenQuestion.isEmpty ? currentSpokenQuestion : "Live Question"
            return (qaID, question, currentAnswerAccumulator, didAppend)
        }

        mutating func onInputTranscriptionCompleted(itemID: String?, transcript: String) -> (cleanedTranscript: String, targetQAID: UUID?)? {
            let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let cleaned = Self.rollingTail(trimmed, maxCharacters: Self.maxTranscriptCharacters)

            if let itemID, !itemID.isEmpty {
                recordPendingTranscript(cleaned, for: itemID)
                if itemID == activeResponseUserItemID
                    || (activeResponseQAID == nil && (latestUserItemID == nil || latestUserItemID == itemID)) {
                    currentSpokenQuestion = Self.boundedPrefix(cleaned, maxCharacters: Self.maxSpokenQuestionCharacters)
                    if latestUserItemID == nil {
                        latestUserItemID = itemID
                    }
                }
                let targetID = qaIDByUserItemID[itemID] ?? (itemID == activeResponseUserItemID ? activeResponseQAID : nil)
                if targetID == lastUnlabeledQAID {
                    lastUnlabeledQAID = nil
                }
                return (cleaned, targetID)
            } else {
                if let activeID = activeResponseQAID {
                    currentSpokenQuestion = Self.boundedPrefix(cleaned, maxCharacters: Self.maxSpokenQuestionCharacters)
                    if lastUnlabeledQAID == activeID {
                        lastUnlabeledQAID = nil
                    }
                    return (cleaned, activeID)
                } else if let unlabeledID = lastUnlabeledQAID {
                    lastUnlabeledQAID = nil
                    return (cleaned, unlabeledID)
                } else {
                    currentSpokenQuestion = Self.boundedPrefix(cleaned, maxCharacters: Self.maxSpokenQuestionCharacters)
                    return (cleaned, nil)
                }
            }
        }

        mutating func onResponseDone(fallbackTranscript: String?) -> (qaID: UUID?, question: String, finalAnswer: String) {
            if currentAnswerAccumulator.isEmpty,
               let fallback = fallbackTranscript, !fallback.isEmpty {
                let boundedFallback = Self.boundedPrefix(fallback, maxCharacters: Self.maxAnswerCharacters)
                currentAnswerAccumulator = boundedFallback
                answerCharacterCount = boundedFallback.count
                if activeResponseQAID == nil {
                    let fresh = UUID()
                    activeResponseQAID = fresh
                    if let userItemID = activeResponseUserItemID ?? latestUserItemID, !userItemID.isEmpty {
                        recordMapping(userItemID: userItemID, qaID: fresh)
                        if let early = pendingTranscriptByUserItemID[userItemID], !early.isEmpty {
                            currentSpokenQuestion = Self.boundedPrefix(early, maxCharacters: Self.maxSpokenQuestionCharacters)
                        }
                    }
                    if currentSpokenQuestion.isEmpty {
                        lastUnlabeledQAID = fresh
                    }
                }
            }

            let qaID = activeResponseQAID
            let finalAnswer = currentAnswerAccumulator
            let resolvedQuestion = !currentSpokenQuestion.isEmpty ? currentSpokenQuestion : "Live Question"
            let completedUserItemID = activeResponseUserItemID

            // Clear turn-scoped question & answer state so Turn 1 never leaks onto Turn 2+
            currentAnswerAccumulator = ""
            answerCharacterCount = 0
            currentSpokenQuestion = ""
            activeResponseQAID = nil
            activeResponseUserItemID = nil
            if let completedUserItemID {
                removePendingTranscript(for: completedUserItemID)
                if latestUserItemID == completedUserItemID {
                    latestUserItemID = nil
                }
            } else if qaID != nil {
                latestUserItemID = nil
            }
            return (qaID, resolvedQuestion, finalAnswer)
        }

        mutating func clearInFlightResponse() -> UUID? {
            let qaID = activeResponseQAID
            currentAnswerAccumulator = ""
            answerCharacterCount = 0
            currentSpokenQuestion = ""
            activeResponseQAID = nil
            activeResponseUserItemID = nil
            return qaID
        }

        mutating func reset() {
            latestUserItemID = nil
            currentSpokenQuestion = ""
            currentAnswerAccumulator = ""
            answerCharacterCount = 0
            activeResponseQAID = nil
            activeResponseUserItemID = nil
            isAudioMutedForInterruption = false
            qaIDByUserItemID.removeAll()
            preboundQAIDByUserItemID.removeAll()
            userItemIDOrder.removeAll()
            pendingTranscriptByUserItemID.removeAll()
            pendingTranscriptOrder.removeAll()
            lastUnlabeledQAID = nil
        }

        private mutating func recordPendingTranscript(_ transcript: String, for itemID: String) {
            if pendingTranscriptByUserItemID[itemID] == nil {
                pendingTranscriptOrder.append(itemID)
            }
            pendingTranscriptByUserItemID[itemID] = transcript
            while pendingTranscriptByUserItemID.count > Self.maxPendingTranscriptCount,
                  !pendingTranscriptOrder.isEmpty {
                let oldest = pendingTranscriptOrder.removeFirst()
                pendingTranscriptByUserItemID.removeValue(forKey: oldest)
            }
        }

        private mutating func removePendingTranscript(for itemID: String) {
            if pendingTranscriptByUserItemID.removeValue(forKey: itemID) != nil {
                pendingTranscriptOrder.removeAll { $0 == itemID }
            }
        }

        private mutating func recordMapping(userItemID: String, qaID: UUID) {
            if qaIDByUserItemID[userItemID] == nil {
                userItemIDOrder.append(userItemID)
                if userItemIDOrder.count > 30 {
                    let evicted = userItemIDOrder.removeFirst()
                    qaIDByUserItemID.removeValue(forKey: evicted)
                    removePendingTranscript(for: evicted)
                }
            }
            qaIDByUserItemID[userItemID] = qaID
        }
    }

    private let queue = DispatchQueue(label: "com.mycluely.openailive", qos: .userInitiated)
    private let lifecycle = AsyncOperationEpoch()
    private var runID: UUID?
    private var webSocketTask: URLSessionWebSocketTask?
    private var session: URLSession?

    private var ownerSessionID: UUID?
    private var configuredAPIKey: String?
    private var configuredModel: String?
    private var configuredSourceLabel: String = AudioSourceType.microphone.rawValue
    private var isRunning: Bool = false
    private var isSessionConfigured: Bool = false
    private var hasEstablishedSessionOnce: Bool = false
    private var isReconnecting: Bool = false
    private var reconnectAttempts: Int = 0
    private var preferredModel: String = OpenAILiveClient.primaryModelName
    private var activeFallbackModel: String? = nil
    private var currentModel: String = OpenAILiveClient.primaryModelName

    // Accumulation buffer for 24kHz 16-bit PCM audio (chunked every ~100ms = 4800 bytes)
    // 2400 samples * 2 bytes = 4800 bytes per 100ms at 24kHz
    private var pendingAudioData = Data()
    private let targetChunkSizeBytes = 4800

    // State tracking for Q&A
    private var turnState = TurnState()
    private var wasPaused: Bool = false

    // Audio playback & callback synchronization
    private let lock = NSLock()
    private var _shouldSpeakAnswers: Bool = false
    private var _isReadyForInput: Bool = false
    private var _pendingPlaybackBufferCount: Int = 0
    private var _playbackQueueEpoch: UInt64 = 0
    private var _onPermanentFailure: ((Error) -> Void)?
    public var isReadyForInput: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isReadyForInput
    }
    private func setReadyForInput(_ ready: Bool) {
        lock.lock()
        _isReadyForInput = ready
        lock.unlock()
    }
    public var onPermanentFailure: ((Error) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onPermanentFailure
        }
        set {
            lock.lock()
            _onPermanentFailure = newValue
            lock.unlock()
        }
    }
    public var shouldSpeakAnswers: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _shouldSpeakAnswers
        }
        set {
            lock.lock()
            _shouldSpeakAnswers = newValue
            lock.unlock()
            if !newValue {
                queue.async { [weak self] in
                    self?.stopAudioPlayback()
                }
            }
        }
    }

    private var audioEngine: AVAudioEngine?
    private var audioPlayerNode: AVAudioPlayerNode?
    private var audioOutputFormat: AVAudioFormat?

    public var isActive: Bool {
        return lifecycle.activeToken != nil
    }

    private init() {
        self._shouldSpeakAnswers = UserDefaults.standard.object(forKey: "mycluely_speak_answers_aloud") as? Bool
            ?? UserDefaults.standard.bool(forKey: "audiohud_speak_answers_aloud")
    }

    // MARK: - Lifecycle

    public func start() {
        guard let runID = lifecycle.begin() else { return }
        Task { @MainActor [weak self] in
            guard let self, self.lifecycle.isActive(runID) else { return }
            let owner = AuthManager.shared.isAuthenticated ? AuthManager.shared.sessionID : nil
            let apiKey = AppState.shared.openAIApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let model = AppState.shared.openAIModelName
            let sourceLabel = AppState.shared.audioSource.rawValue
            self.queue.async { [weak self] in
                self?.start(runID: runID, owner: owner, apiKey: apiKey, model: model, sourceLabel: sourceLabel)
            }
        }
    }

    public func start(configuration: ListeningSessionConfiguration, ownerSessionID: UUID) {
        guard let runID = lifecycle.begin() else { return }
        let apiKey = configuration.openAIAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = configuration.openAIModelName
        let sourceLabel = configuration.audioSource.rawValue
        queue.async { [weak self] in
            self?.start(runID: runID, owner: ownerSessionID, apiKey: apiKey, model: model, sourceLabel: sourceLabel)
        }
    }

    private func start(runID: UUID, owner: UUID?, apiKey: String, model: String, sourceLabel: String) {
        guard lifecycle.isActive(runID) else { return }
        disconnectWebSocket()
        pendingAudioData.removeAll()
        turnState.reset()
        wasPaused = false
        hasEstablishedSessionOnce = false
        activeFallbackModel = nil
        shutdownAudioPlayback()
        self.runID = runID
        self.ownerSessionID = owner
        self.configuredAPIKey = apiKey
        self.configuredModel = model
        self.configuredSourceLabel = sourceLabel
        isRunning = true
        isReconnecting = false
        reconnectAttempts = 0
        connectWebSocket()
    }

    public func stop() {
        let stoppedEpoch = lifecycle.invalidate()
        queue.async { [weak self] in
            self?.cleanupStoppedRun(statusEpoch: stoppedEpoch)
        }
    }

    private func cleanupStoppedRun(statusEpoch: UUID?) {
        // A newer start can already be running. Do not stop that run.
        if let runID, lifecycle.isActive(runID) { return }
        isRunning = false
        isSessionConfigured = false
        hasEstablishedSessionOnce = false
        activeFallbackModel = nil
        configuredAPIKey = nil
        configuredModel = nil
        isReconnecting = false
        disconnectWebSocket()
        pendingAudioData.removeAll()
        turnState.reset()
        wasPaused = false
        shutdownAudioPlayback()

        if let statusEpoch {
            Task { @MainActor in
                guard self.lifecycle.isCurrent(statusEpoch),
                      AppState.shared.aiProvider == .openAI else { return }
                AppState.shared.liveStreamingStatus = "Inactive"
            }
        }
    }

    @discardableResult
    public func sendTextPrompt(_ text: String, qaID: UUID = UUID()) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let activeRunID = lifecycle.activeToken, isReadyForInput else { return false }
        queue.async { [weak self] in
            guard let self, self.isRunning, self.isSessionConfigured,
                  self.runID == activeRunID, self.lifecycle.isActive(activeRunID),
                  let task = self.webSocketTask else { return }
            self.stopAudioPlayback()
            let itemID = "manual_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(20))"
            self.turnState.prepareManualTurn(qaID: qaID, itemID: itemID, question: trimmed)
            let payloads = Self.makeClientTextPromptPayloads(text: trimmed, itemID: itemID)
            for payload in payloads {
                guard let data = try? JSONSerialization.data(withJSONObject: payload, options: []),
                      let jsonString = String(data: data, encoding: .utf8) else { continue }
                task.send(.string(jsonString)) { [weak self] error in
                    if let error {
                        print("[OpenAILiveClient] Text prompt send error (details omitted)")
                        self?.handleSendFailure(for: task, runID: activeRunID, error: error)
                    }
                }
            }
        }
        return true
    }

    public func setPaused(_ paused: Bool) {
        guard let activeRunID = lifecycle.activeToken else { return }
        queue.async { [weak self] in
            guard let self = self, self.isRunning,
                  self.runID == activeRunID, self.lifecycle.isActive(activeRunID) else { return }
            if paused {
                guard !self.wasPaused else { return }
                self.wasPaused = true
                self.pendingAudioData.removeAll()
                if self.isSessionConfigured, self.webSocketTask != nil {
                    self.sendAudioClear()
                }
                self.stopAudioPlayback()
                Task { @MainActor [owner = self.ownerSessionID, runID = activeRunID] in
                    guard self.lifecycle.isActive(runID),
                          AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                          AppState.shared.aiProvider == .openAI else { return }
                    AppState.shared.liveStreamingStatus = "Paused"
                }
            } else {
                guard self.wasPaused else { return }
                self.wasPaused = false
                let isReady = self.isSessionConfigured
                let model = self.currentModel
                Task { @MainActor [owner = self.ownerSessionID, runID = activeRunID] in
                    guard self.lifecycle.isActive(runID),
                          AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                          AppState.shared.aiProvider == .openAI else { return }
                    AppState.shared.liveStreamingStatus = isReady
                        ? "OpenAI Realtime (\(model)) Active"
                        : "Connecting to OpenAI Live (\(model))..."
                }
            }
        }
    }

    // MARK: - Audio Ingestion & 16kHz -> 24kHz Resampling

    static func resample16kHzTo24kHzPCM16(_ pcmBuffer: AVAudioPCMBuffer) -> Data? {
        let frameCount = Int(pcmBuffer.frameLength)
        guard frameCount > 0, let floatChannel = pcmBuffer.floatChannelData?[0] else { return nil }

        // Resample from 16kHz to 24kHz (1.5x output samples) using linear interpolation
        let outputSampleCount = Int(Double(frameCount) * 1.5)
        var pcm16Data = Data(capacity: outputSampleCount * 2)

        for j in 0..<outputSampleCount {
            let pos = Double(j) * (2.0 / 3.0)
            let idx0 = min(Int(pos), frameCount - 1)
            let idx1 = min(idx0 + 1, frameCount - 1)
            let alpha = Float(pos - Double(idx0))

            let s0 = floatChannel[idx0]
            let s1 = floatChannel[idx1]
            let sample = (1.0 - alpha) * s0 + alpha * s1
            let clamped = max(-1.0, min(1.0, sample))

            var int16Sample = Int16(clamped * 32767.0).littleEndian
            withUnsafeBytes(of: &int16Sample) { bytes in
                pcm16Data.append(contentsOf: bytes)
            }
        }
        return pcm16Data
    }

    public func appendAudioBuffer(_ pcmBuffer: AVAudioPCMBuffer) {
        guard let runID = lifecycle.activeToken else { return }
        queue.async { [weak self] in
            guard let self = self, self.isRunning,
                  self.runID == runID, self.lifecycle.isActive(runID) else { return }

            let isPaused = self.wasPaused || AudioManager.shared.isPaused
            if isPaused {
                if !self.wasPaused {
                    self.wasPaused = true
                    self.pendingAudioData.removeAll()
                    self.sendAudioClear()
                    self.stopAudioPlayback()
                }
                return
            }

            guard let pcm16Data = Self.resample16kHzTo24kHzPCM16(pcmBuffer) else { return }
            self.pendingAudioData.append(pcm16Data)

            // Only stream if session setup has completed on server
            guard self.isSessionConfigured, self.webSocketTask != nil else {
                // Keep last 1 second of audio (48,000 bytes) in buffer while connecting
                if self.pendingAudioData.count > 48000 {
                    self.pendingAudioData = Data(self.pendingAudioData.suffix(48000))
                }
                return
            }

            self.flushPendingAudio()
        }
    }

    private func flushPendingAudio() {
        while self.pendingAudioData.count >= self.targetChunkSizeBytes {
            let chunk = self.pendingAudioData.prefix(self.targetChunkSizeBytes)
            self.pendingAudioData.removeFirst(self.targetChunkSizeBytes)
            self.sendAudioChunk(Data(chunk))
        }
    }

    // MARK: - WebSocket Connection

    static func normalizeModelName(_ rawModel: String) -> String {
        let model = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if model.isEmpty {
            return primaryModelName
        } else if model == "gpt-realtime" || model.contains("gpt-4o-realtime-preview") {
            return fallbackModelName
        } else if model.contains("gpt-live") {
            return primaryModelName
        } else if model.contains("realtime") {
            return fallbackModelName
        }
        return model
    }

    private func connectWebSocket() {
        guard let runID, lifecycle.isActive(runID), isRunning else { return }
        disconnectWebSocket()
        guard ownerSessionID != nil else {
            isRunning = false
            lifecycle.invalidate(ifCurrent: runID)
            return
        }

        let apiKey = (configuredAPIKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if apiKey.isEmpty {
            let stoppedEpoch = lifecycle.invalidate(ifCurrent: runID)
            isRunning = false
            let message = "Enter your OpenAI API key in Settings to enable OpenAI Live (gpt-live-1.1) streaming."
            let failureCallback = self.onPermanentFailure
            Task { @MainActor [owner = self.ownerSessionID] in
                guard let stoppedEpoch, self.lifecycle.isCurrent(stoppedEpoch),
                      AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                      AppState.shared.aiProvider == .openAI else { return }
                AppState.shared.liveStreamingStatus = "OpenAI API Key Required"
                AppState.shared.permissionMessage = message
                failureCallback?(NSError(domain: "MyCluely.OpenAILive", code: 401, userInfo: [NSLocalizedDescriptionKey: message]))
            }
            return
        }

        let configuredRaw = configuredModel ?? Self.primaryModelName
        let normalizedPreferred = Self.normalizeModelName(configuredRaw)
        if normalizedPreferred != self.preferredModel {
            self.preferredModel = normalizedPreferred
            self.activeFallbackModel = nil
        }
        let model = self.activeFallbackModel ?? self.preferredModel
        self.currentModel = model

        let currentlyPaused = self.wasPaused
        let isUsingFallback = (self.activeFallbackModel != nil)
        Task { @MainActor [owner = self.ownerSessionID, runID = self.runID] in
            guard let runID, self.lifecycle.isActive(runID),
                  AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                  AppState.shared.aiProvider == .openAI else { return }
            if currentlyPaused {
                AppState.shared.liveStreamingStatus = "Paused"
            } else if isUsingFallback {
                AppState.shared.liveStreamingStatus = "Connecting to OpenAI Fallback (\(model))..."
            } else {
                AppState.shared.liveStreamingStatus = "Connecting to OpenAI Live (\(model))..."
            }
        }

        guard let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "wss://api.openai.com/v1/realtime?model=\(encodedModel)") else {
            print("[OpenAILiveClient] Invalid WebSocket URL")
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 30.0
        request.addValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        // Note: OpenAI GA Realtime API does NOT use the deprecated "OpenAI-Beta: realtime=v1" header

        let config = URLSessionConfiguration.ephemeral
        self.session = URLSession(configuration: config)
        guard lifecycle.isActive(runID) else { return }
        let task = session!.webSocketTask(with: request)
        self.webSocketTask = task
        task.resume()

        print("[OpenAILiveClient] WebSocket connecting to OpenAI Live (\(model))...")
        listenForMessages()
    }

    private func disconnectWebSocket() {
        isSessionConfigured = false
        setReadyForInput(false)
        resetPlaybackBufferTracking()
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        session?.invalidateAndCancel()
        session = nil
    }

    // MARK: - Protocol Messages (Sent strictly as UTF-8 text frames)

    static func makeSessionUpdatePayload() -> [String: Any] {
        return [
            "type": "session.update",
            "session": [
                "type": "realtime",
                "instructions": AnswerService.buildSystemPrompt(isLiveAudioStream: true),
                "output_modalities": ["audio"],
                "audio": [
                    "input": [
                        "format": [
                            "type": "audio/pcm",
                            "rate": 24000
                        ],
                        "transcription": [
                            "model": "whisper-1"
                        ],
                        "turn_detection": [
                            "type": "server_vad",
                            "threshold": 0.5,
                            "prefix_padding_ms": 300,
                            "silence_duration_ms": 500,
                            "create_response": true,
                            "interrupt_response": true
                        ]
                    ],
                    "output": [
                        "format": [
                            "type": "audio/pcm",
                            "rate": 24000
                        ],
                        "voice": "alloy"
                    ]
                ]
            ]
        ]
    }

    static func makeClientTextPromptPayloads(text: String, itemID: String) -> [[String: Any]] {
        [
            [
                "type": "conversation.item.create",
                "item": [
                    "id": itemID,
                    "type": "message",
                    "role": "user",
                    "content": [
                        [
                            "type": "input_text",
                            "text": text
                        ]
                    ]
                ]
            ],
            [
                "type": "response.create"
            ]
        ]
    }

    private func sendSessionUpdate() {
        let sessionPayload = Self.makeSessionUpdatePayload()

        guard let jsonData = try? JSONSerialization.data(withJSONObject: sessionPayload, options: []),
              let jsonString = String(data: jsonData, encoding: .utf8) else { return }

        guard let task = webSocketTask, let runID, lifecycle.isActive(runID) else { return }
        task.send(.string(jsonString)) { [weak self] error in
            if let error {
                print("[OpenAILiveClient] Session update send error (details omitted)")
                self?.handleSendFailure(for: task, runID: runID, error: error)
            } else {
                print("[OpenAILiveClient] GA session.update text message sent to OpenAI Realtime API")
            }
        }
    }

    private func sendAudioChunk(_ pcmData: Data) {
        let base64String = pcmData.base64EncodedString()
        let audioMessage: [String: Any] = [
            "type": "input_audio_buffer.append",
            "audio": base64String
        ]

        guard let jsonData = try? JSONSerialization.data(withJSONObject: audioMessage),
              let jsonString = String(data: jsonData, encoding: .utf8) else { return }

        guard let task = webSocketTask, let runID, lifecycle.isActive(runID) else { return }
        task.send(.string(jsonString)) { [weak self] error in
            if let error {
                print("[OpenAILiveClient] Audio chunk send error (details omitted)")
                self?.handleSendFailure(for: task, runID: runID, error: error)
            }
        }
    }

    private func sendAudioClear() {
        let clearMessage: [String: Any] = [
            "type": "input_audio_buffer.clear"
        ]
        guard let jsonData = try? JSONSerialization.data(withJSONObject: clearMessage),
              let jsonString = String(data: jsonData, encoding: .utf8) else { return }
        guard let task = webSocketTask, let runID, lifecycle.isActive(runID) else { return }
        task.send(.string(jsonString)) { _ in }
    }

    private func handleSendFailure(for task: URLSessionWebSocketTask, runID: UUID, error: Error) {
        queue.async { [weak self] in
            guard let self, self.lifecycle.isActive(runID),
                  self.webSocketTask === task else { return }
            self.handleConnectionFailure(task: task, serverError: nil, transportError: error)
        }
    }

    // MARK: - Message Receiver Loop

    private func listenForMessages() {
        guard let task = webSocketTask, let runID, lifecycle.isActive(runID) else { return }
        task.receive { [weak self] result in
            guard let self = self else { return }
            self.queue.async {
                guard self.isRunning, self.webSocketTask === task,
                      self.lifecycle.isActive(runID) else { return }
                switch result {
                case .success(let message):
                    self.processWebSocketMessage(message)
                    if self.isRunning, self.webSocketTask === task, self.lifecycle.isActive(runID) {
                        self.listenForMessages()
                    }
                case .failure(let error):
                    print("[OpenAILiveClient] WebSocket receive failed (details omitted)")
                    self.handleConnectionFailure(task: task, serverError: nil, transportError: error)
                }
            }
        }
    }

    static func extractInputTranscription(from json: [String: Any]) -> (itemID: String?, transcript: String?) {
        let itemDict = json["item"] as? [String: Any]
        let itemID = (json["item_id"] as? String) ?? (itemDict?["id"] as? String)
        if let transcript = json["transcript"] as? String {
            return (itemID, transcript)
        }
        if let content = itemDict?["content"] as? [[String: Any]],
           let first = content.first,
           let transcript = first["transcript"] as? String {
            return (itemID, transcript)
        }
        return (itemID, nil)
    }

    static func extractFallbackResponseTranscript(from json: [String: Any]) -> String? {
        guard let resp = json["response"] as? [String: Any],
              let output = resp["output"] as? [[String: Any]],
              let firstOut = output.first,
              let content = firstOut["content"] as? [[String: Any]],
              let firstContent = content.first,
              let transcript = firstContent["transcript"] as? String,
              !transcript.isEmpty else {
            return nil
        }
        return transcript
    }

    private func processWebSocketMessage(_ message: URLSessionWebSocketTask.Message) {
        guard let runID, lifecycle.isActive(runID) else { return }
        var rawData: Data?
        switch message {
        case .string(let text):
            rawData = text.data(using: .utf8)
        case .data(let data):
            rawData = data
        @unknown default:
            break
        }

        guard let data = rawData,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }

        guard let type = json["type"] as? String else { return }

        switch type {
        case "session.created":
            print("[OpenAILiveClient] session.created received from OpenAI Realtime.")
            sendSessionUpdate()

        case "session.updated":
            print("[OpenAILiveClient] Session active")
            isSessionConfigured = true
            setReadyForInput(true)
            hasEstablishedSessionOnce = true
            reconnectAttempts = 0
            if !wasPaused {
                flushPendingAudio()
            }
            let model = currentModel
            let currentlyPaused = wasPaused
            Task { @MainActor [owner = self.ownerSessionID, runID = self.runID] in
                guard let runID, self.lifecycle.isActive(runID),
                      AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                      AppState.shared.aiProvider == .openAI else { return }
                AppState.shared.liveStreamingStatus = currentlyPaused
                    ? "Paused"
                    : "OpenAI Realtime (\(model)) Active"
                AppState.shared.permissionMessage = nil
            }

        case "input_audio_buffer.speech_started":
            print("[OpenAILiveClient] User speech started - stopping speech playback")
            stopAudioPlayback()
            let itemID = json["item_id"] as? String
            let (interruptedID, partialAnswer) = turnState.onSpeechStarted(itemID: itemID)
            if let interruptedID {
                Task { @MainActor [owner = self.ownerSessionID, runID = self.runID] in
                    guard let runID, self.lifecycle.isActive(runID),
                          AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                          AppState.shared.aiProvider == .openAI else { return }
                    if var current = AppState.shared.activeQA,
                       current.id == interruptedID,
                       current.status == .generating {
                        let trimmed = partialAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            current.answer = partialAnswer
                            current.status = .completed
                        } else {
                            current.answer = "Response interrupted."
                            current.status = .error("Response interrupted.")
                        }
                        AppState.shared.activeQA = current
                    }
                }
            }

        case "input_audio_buffer.committed":
            turnState.onUserItemCommittedOrCreated(itemID: json["item_id"] as? String)

        case "conversation.item.created", "conversation.item.added":
            if let item = json["item"] as? [String: Any],
               (item["role"] as? String) == "user" {
                turnState.onUserItemCommittedOrCreated(itemID: item["id"] as? String)
            }

        case "conversation.item.input_audio_transcription.completed":
            let (itemID, rawTranscript) = Self.extractInputTranscription(from: json)
            if let rawTranscript,
               let resolved = turnState.onInputTranscriptionCompleted(itemID: itemID, transcript: rawTranscript) {
                let cleaned = resolved.cleanedTranscript
                let targetQAID = resolved.targetQAID
                Task { @MainActor [owner = self.ownerSessionID, runID = self.runID] in
                    guard let runID, self.lifecycle.isActive(runID),
                          AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                          AppState.shared.aiProvider == .openAI else { return }
                    AppState.shared.liveTranscript = cleaned
                    if let targetQAID {
                        if var active = AppState.shared.activeQA, active.id == targetQAID {
                            active.question = cleaned
                            AppState.shared.activeQA = active
                        } else if let histIndex = AppState.shared.history.firstIndex(where: { $0.id == targetQAID }) {
                            AppState.shared.history[histIndex].question = cleaned
                        }
                    }
                }
            }

        case "response.output_audio_transcript.delta", "response.audio_transcript.delta":
            if let delta = json["delta"] as? String, !delta.isEmpty {
                handleStreamingAnswerChunk(delta)
            }

        case "response.output_text.delta", "response.text.delta":
            if let delta = json["delta"] as? String, !delta.isEmpty {
                handleStreamingAnswerChunk(delta)
            }

        case "response.output_audio.delta", "response.audio.delta":
            guard !turnState.isAudioMutedForInterruption else { break }
            if let base64 = json["delta"] as? String,
               base64.utf8.count <= Self.maxPlaybackBase64Bytes,
               let pcmData = Data(base64Encoded: base64) {
                playAudioPcmData(pcmData)
            }

        case "response.created":
            turnState.onResponseCreated()

        case "response.done":
            let fallback = Self.extractFallbackResponseTranscript(from: json)
            finalizeCurrentAnswer(fallbackTranscript: fallback)

        case "error":
            print("[OpenAILiveClient] Provider returned an error (details omitted)")
            let errDict = (json["error"] as? [String: Any]) ?? json
            handleServerErrorEvent(errDict)

        default:
            break
        }
    }

    // MARK: - Answer Streaming to HUD

    private static func displayLabel(for model: String) -> String {
        switch model {
        case "gpt-live-1.1": return "OpenAI GPT Live 1.1"
        case "gpt-realtime-2.1": return "OpenAI Realtime 2.1"
        default: return "OpenAI \(model)"
        }
    }

    private func handleStreamingAnswerChunk(_ chunk: String) {
        let update = turnState.onAnswerDelta(chunk)
        guard update.didAppend else { return }
        let providerLabel = Self.displayLabel(for: currentModel)
        let sourceLabel = configuredSourceLabel

        Task { @MainActor [owner = self.ownerSessionID, runID = self.runID] in
            guard let runID, self.lifecycle.isActive(runID),
                  AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                  AppState.shared.aiProvider == .openAI else { return }
            if var current = AppState.shared.activeQA, current.id == update.qaID {
                current.answer = update.fullAnswer
                if update.question != "Live Question" {
                    current.question = update.question
                }
                if current.providerLabel == nil {
                    current.providerLabel = providerLabel
                }
                if current.sourceLabel == nil {
                    current.sourceLabel = sourceLabel
                }
                AppState.shared.activeQA = current
            } else if AppState.shared.history.contains(where: { $0.id == update.qaID }) {
                return
            } else {
                if AppState.shared.activeQA != nil {
                    AppState.shared.dismissActiveQA()
                }
                let item = QAItem(
                    id: update.qaID,
                    question: update.question,
                    answer: update.fullAnswer,
                    status: .generating,
                    providerLabel: providerLabel,
                    sourceLabel: sourceLabel
                )
                AppState.shared.activeQA = item
            }
        }
    }

    private func finalizeCurrentAnswer(fallbackTranscript: String?) {
        let (qaID, resolvedQuestion, finalAnswer) = turnState.onResponseDone(fallbackTranscript: fallbackTranscript)
        guard !finalAnswer.isEmpty else { return }
        let providerLabel = Self.displayLabel(for: currentModel)
        let sourceLabel = configuredSourceLabel

        Task { @MainActor [owner = self.ownerSessionID, runID = self.runID] in
            guard let runID, self.lifecycle.isActive(runID),
                  AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                  AppState.shared.aiProvider == .openAI else { return }
            if let qaID, var current = AppState.shared.activeQA, current.id == qaID {
                current.answer = finalAnswer
                if resolvedQuestion != "Live Question" {
                    current.question = resolvedQuestion
                }
                if current.providerLabel == nil {
                    current.providerLabel = providerLabel
                }
                if current.sourceLabel == nil {
                    current.sourceLabel = sourceLabel
                }
                current.status = .completed
                AppState.shared.activeQA = current
            } else if let qaID, !AppState.shared.history.contains(where: { $0.id == qaID }) {
                if AppState.shared.activeQA != nil {
                    AppState.shared.dismissActiveQA()
                }
                AppState.shared.activeQA = QAItem(
                    id: qaID,
                    question: resolvedQuestion,
                    answer: finalAnswer,
                    status: .completed,
                    providerLabel: providerLabel,
                    sourceLabel: sourceLabel
                )
            }
        }
    }

    // MARK: - Model Fallback (`gpt-live-1.1` -> `gpt-realtime-2.1`), Auth Fast-Fail & Bounded Reconnect

    static func evaluateFailure(
        httpStatus: Int?,
        closeCode: Int?,
        closeReason: String?,
        serverError: [String: Any]?,
        errorDescription: String?,
        currentModel: String,
        activeFallbackModel: String?,
        hasEstablishedSessionOnce: Bool,
        isSessionConfigured: Bool,
        currentReconnectAttempts: Int,
        maxReconnectAttempts: Int = OpenAILiveClient.maxReconnectAttempts
    ) -> FailureAction {
        let errCode = (serverError?["code"] as? String)?.lowercased() ?? ""
        let errType = (serverError?["type"] as? String)?.lowercased() ?? ""
        let errMessage = serverError?["message"] as? String ?? ""
        let combined = [closeReason, errMessage, errorDescription]
            .compactMap { $0 }
            .joined(separator: " ")
            .lowercased()

        // 1. Immediate stop on 401/403 or invalid API key / authentication failure
        let isAuthError = httpStatus == 401
            || httpStatus == 403
            || errCode == "invalid_api_key"
            || errCode == "unauthorized"
            || errType == "authentication_error"
            || (closeCode == 1008 && (combined.isEmpty || combined.contains("key") || combined.contains("auth")))
            || combined.contains("invalid_api_key")
            || combined.contains("incorrect api key")
            || combined.contains("invalid api key")
            || combined.contains("unauthorized")
            || combined.contains("authentication")

        if isAuthError {
            return .stopAuthFailure("OpenAI API key rejected. Verify your OpenAI API key in Settings.")
        }

        // 2. Automatic fallback from primary `gpt-live-1.1` to `gpt-realtime-2.1`
        // before counting toward max reconnect exhaustion!
        let canFallback = (currentModel == primaryModelName && activeFallbackModel == nil)
        let isModelOrSessionError = serverError != nil && (
            !isSessionConfigured
            || !hasEstablishedSessionOnce
            || errCode.contains("model")
            || errCode.contains("not_found")
            || errCode.contains("unsupported")
            || errCode.contains("session")
            || errType == "invalid_request_error"
            || combined.contains("model")
            || combined.contains("gpt-live-1.1")
            || combined.contains("gpt-live-1")
            || combined.contains("does not exist")
            || combined.contains("not supported")
            || combined.contains("access")
        )
        let isInitialHandshakeFailure = (serverError == nil && !hasEstablishedSessionOnce)

        if canFallback && (isModelOrSessionError || isInitialHandshakeFailure) {
            return .fallbackToRealtimeModel(fallbackModelName)
        }

        // 3. Non-retryable model / request rejection when fallback is already active or N/A
        let isInvalidModelOrRequest = httpStatus == 400
            || httpStatus == 404
            || errCode.contains("model_not_found")
            || errCode == "invalid_model"
            || (!isSessionConfigured && errType == "invalid_request_error")
            || closeCode == 1007

        if isInvalidModelOrRequest {
            return .stopConfigurationError("OpenAI Realtime rejected model \(currentModel). Check your OpenAI model access and API key in Settings.")
        }

        // 4. Bounded reconnect (max 3 retries)
        let nextAttempt = currentReconnectAttempts + 1
        if nextAttempt > maxReconnectAttempts {
            return .stopReconnectExhausted("Lost connection to OpenAI Live after \(maxReconnectAttempts) retry attempts. Check your network connection and restart listening.")
        }
        let backoff = min(8.0, Double(nextAttempt) * 1.5)
        return .reconnect(attempt: nextAttempt, backoffSeconds: backoff)
    }

    private func handleServerErrorEvent(_ errDict: [String: Any]) {
        guard let runID, lifecycle.isActive(runID), isRunning else { return }

        let action = Self.evaluateFailure(
            httpStatus: nil,
            closeCode: nil,
            closeReason: nil,
            serverError: errDict,
            errorDescription: nil,
            currentModel: currentModel,
            activeFallbackModel: activeFallbackModel,
            hasEstablishedSessionOnce: hasEstablishedSessionOnce,
            isSessionConfigured: isSessionConfigured,
            currentReconnectAttempts: reconnectAttempts
        )

        switch action {
        case .stopAuthFailure(let message):
            stopPermanentFailure(status: "Authentication Failed", message: message)

        case .fallbackToRealtimeModel(let fallbackModel):
            print("[OpenAILiveClient] Falling back from \(currentModel) to \(fallbackModel)...")
            activeFallbackModel = fallbackModel
            isSessionConfigured = false
            isReconnecting = false
            connectWebSocket()

        case .stopConfigurationError(let message):
            stopPermanentFailure(status: "Configuration Error", message: message)

        case .reconnect, .stopReconnectExhausted:
            if !isSessionConfigured {
                applyFailureAction(action, runID: runID)
            } else {
                // Turn-level error on an otherwise established session: fail any generating card cleanly
                let inFlightQAID = turnState.clearInFlightResponse()
                let errMsg = "OpenAI request failed. Check your quota, model, and network connection."
                Task { @MainActor [owner = self.ownerSessionID, runID = self.runID] in
                    guard let runID, self.lifecycle.isActive(runID),
                          AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                          AppState.shared.aiProvider == .openAI else { return }
                    AppState.shared.liveStreamingStatus = "OpenAI request failed"
                    AppState.shared.permissionMessage = errMsg
                    if let inFlightQAID,
                       var current = AppState.shared.activeQA,
                       current.id == inFlightQAID,
                       current.status == .generating {
                        if current.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            current.answer = errMsg
                        }
                        current.status = .error(errMsg)
                        AppState.shared.activeQA = current
                    }
                }
            }
        }
    }

    private func handleConnectionFailure(
        task: URLSessionWebSocketTask?,
        serverError: [String: Any]?,
        transportError: Error?
    ) {
        guard let runID, lifecycle.isActive(runID), isRunning, !isReconnecting else { return }

        let httpStatus = (task?.response as? HTTPURLResponse)?.statusCode
        let rawCloseCode = task?.closeCode.rawValue ?? 0
        let closeCode: Int? = rawCloseCode == 0 ? nil : rawCloseCode
        let closeReason = task?.closeReason.flatMap { String(data: $0, encoding: .utf8) }
        let errorDesc: String?
        if let transportError {
            let nsErr = transportError as NSError
            if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorUserAuthenticationRequired {
                errorDesc = "unauthorized"
            } else {
                errorDesc = transportError.localizedDescription
            }
        } else {
            errorDesc = nil
        }

        let action = Self.evaluateFailure(
            httpStatus: httpStatus,
            closeCode: closeCode,
            closeReason: closeReason,
            serverError: serverError,
            errorDescription: errorDesc,
            currentModel: currentModel,
            activeFallbackModel: activeFallbackModel,
            hasEstablishedSessionOnce: hasEstablishedSessionOnce,
            isSessionConfigured: isSessionConfigured,
            currentReconnectAttempts: reconnectAttempts
        )

        applyFailureAction(action, runID: runID)
    }

    private func applyFailureAction(_ action: FailureAction, runID: UUID) {
        switch action {
        case .fallbackToRealtimeModel(let fallbackModel):
            print("[OpenAILiveClient] Handshake/session failed on \(currentModel); falling back to \(fallbackModel)...")
            activeFallbackModel = fallbackModel
            isSessionConfigured = false
            isReconnecting = false
            connectWebSocket()

        case .stopAuthFailure(let message):
            stopPermanentFailure(status: "Authentication Failed", message: message)

        case .stopConfigurationError(let message):
            stopPermanentFailure(status: "Configuration Error", message: message)

        case .stopReconnectExhausted(let message):
            stopPermanentFailure(status: "Connection Failed", message: message)

        case .reconnect(let attempt, let backoff):
            isReconnecting = true
            isSessionConfigured = false
            setReadyForInput(false)
            reconnectAttempts = attempt
            stopAudioPlayback()
            let inFlightQAID = turnState.clearInFlightResponse()

            Task { @MainActor [owner = self.ownerSessionID, runID = self.runID] in
                guard let runID, self.lifecycle.isActive(runID),
                      AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                      AppState.shared.aiProvider == .openAI else { return }
                if let inFlightQAID,
                   var current = AppState.shared.activeQA,
                   current.id == inFlightQAID,
                   current.status == .generating {
                    let msg = "Connection interrupted while streaming answer."
                    if current.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        current.answer = msg
                    }
                    current.status = .error(msg)
                    AppState.shared.activeQA = current
                }
                AppState.shared.liveStreamingStatus = "Reconnecting in \(Int(backoff))s..."
            }

            queue.asyncAfter(deadline: .now() + backoff) { [weak self] in
                guard let self = self, self.isRunning, self.runID == runID,
                      self.lifecycle.isActive(runID) else { return }
                self.isReconnecting = false
                print("[OpenAILiveClient] Attempting auto-reconnect (\(self.reconnectAttempts)/\(Self.maxReconnectAttempts))...")
                self.connectWebSocket()
            }
        }
    }

    private func stopPermanentFailure(status: String, message: String) {
        guard let activeRunID = self.runID else { return }
        let stoppedEpoch = lifecycle.invalidate(ifCurrent: activeRunID)
        let inFlightQAID = turnState.clearInFlightResponse()
        let providerLabel = Self.displayLabel(for: currentModel)
        let sourceLabel = configuredSourceLabel
        let failureCallback = self.onPermanentFailure
        isRunning = false
        isSessionConfigured = false
        isReconnecting = false
        disconnectWebSocket()
        pendingAudioData.removeAll()
        turnState.reset()
        shutdownAudioPlayback()

        Task { @MainActor [owner = self.ownerSessionID] in
            guard let stoppedEpoch, self.lifecycle.isCurrent(stoppedEpoch),
                  AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                  AppState.shared.aiProvider == .openAI else { return }
            AppState.shared.liveStreamingStatus = status
            AppState.shared.permissionMessage = message
            if let inFlightQAID,
               var current = AppState.shared.activeQA,
               current.id == inFlightQAID,
               current.status == .generating {
                if current.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    current.answer = message
                }
                current.status = .error(message)
                AppState.shared.activeQA = current
            } else {
                if AppState.shared.activeQA != nil {
                    AppState.shared.dismissActiveQA()
                }
                AppState.shared.activeQA = QAItem(
                    question: "OpenAI Live Error",
                    answer: message,
                    status: .error(message),
                    providerLabel: providerLabel,
                    sourceLabel: sourceLabel
                )
            }
            failureCallback?(NSError(domain: "MyCluely.OpenAILive", code: 1, userInfo: [NSLocalizedDescriptionKey: message]))
        }
    }

    // MARK: - Optional Audio Playback

    private func setupAudioPlayer() {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)

        // 24kHz 1-channel Float32 format for AVAudioEngine playback
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!
        engine.connect(player, to: engine.mainMixerNode, format: format)

        do {
            try engine.start()
        } catch {
            engine.stop()
            return
        }

        self.audioOutputFormat = format
        self.audioEngine = engine
        self.audioPlayerNode = player
    }

    internal static func makeForTesting() -> OpenAILiveClient {
        OpenAILiveClient()
    }

    internal func tryReservePlaybackBufferSlot(byteCount: Int) -> UInt64? {
        guard byteCount >= 2, byteCount <= Self.maxPlaybackChunkBytes else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard _pendingPlaybackBufferCount < Self.maxPendingPlaybackBuffers else { return nil }
        _pendingPlaybackBufferCount += 1
        return _playbackQueueEpoch
    }

    internal func releasePlaybackBufferSlot(epoch: UInt64) {
        lock.lock()
        if _playbackQueueEpoch == epoch && _pendingPlaybackBufferCount > 0 {
            _pendingPlaybackBufferCount -= 1
        }
        lock.unlock()
    }

    internal func resetPlaybackBufferTracking() {
        lock.lock()
        _playbackQueueEpoch &+= 1
        _pendingPlaybackBufferCount = 0
        lock.unlock()
    }

    internal var pendingPlaybackBufferCountForTesting: Int {
        lock.lock()
        defer { lock.unlock() }
        return _pendingPlaybackBufferCount
    }

    private func playAudioPcmData(_ pcm16Data: Data) {
        guard let runID, lifecycle.isActive(runID), shouldSpeakAnswers, !wasPaused else { return }
        guard let playbackEpoch = tryReservePlaybackBufferSlot(byteCount: pcm16Data.count) else { return }

        if audioEngine == nil {
            setupAudioPlayer()
        }
        guard let engine = audioEngine, let format = audioOutputFormat, let player = audioPlayerNode else {
            releasePlaybackBufferSlot(epoch: playbackEpoch)
            return
        }

        if !engine.isRunning {
            do {
                try engine.start()
            } catch {
                shutdownAudioPlayback()
                return
            }
        }
        if !player.isPlaying {
            player.play()
        }

        let sampleCount = pcm16Data.count / 2
        guard sampleCount > 0, let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sampleCount)) else {
            releasePlaybackBufferSlot(epoch: playbackEpoch)
            return
        }
        pcmBuffer.frameLength = AVAudioFrameCount(sampleCount)

        guard let channelData = pcmBuffer.floatChannelData?[0] else {
            releasePlaybackBufferSlot(epoch: playbackEpoch)
            return
        }
        pcm16Data.withUnsafeBytes { rawBuffer in
            let int16Ptr = rawBuffer.bindMemory(to: Int16.self)
            for i in 0..<sampleCount {
                let val = Int16(littleEndian: int16Ptr[i])
                channelData[i] = Float(val) / 32767.0
            }
        }

        player.scheduleBuffer(pcmBuffer, at: nil, options: []) { [weak self] in
            self?.releasePlaybackBufferSlot(epoch: playbackEpoch)
        }
    }

    private func stopAudioPlayback() {
        resetPlaybackBufferTracking()
        audioPlayerNode?.stop()
    }

    private func shutdownAudioPlayback() {
        resetPlaybackBufferTracking()
        audioPlayerNode?.stop()
        audioEngine?.stop()
        audioPlayerNode = nil
        audioEngine = nil
        audioOutputFormat = nil
    }
}

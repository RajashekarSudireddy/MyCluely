import Foundation
import AVFoundation
import AppKit

public final class GeminiLiveClient: @unchecked Sendable {
    public static let shared = GeminiLiveClient()

    public static let defaultModel = "gemini-4-live"
    public static let fallbackModel = "gemini-3.8-live"
    static let maxReconnectAttempts = 3
    static let maxGoAwayReconnects = 3
    static let goAwayWindowResetSeconds: TimeInterval = 60.0
    static let maxPlaybackChunkBytes = 96_000
    static let maxPlaybackBase64Bytes = ((maxPlaybackChunkBytes + 2) / 3) * 4
    static let maxPendingPlaybackBuffers = 64

    enum GoAwayAction: Equatable {
        case reconnect(attempt: Int, backoffSeconds: Double)
        case stopReconnectExhausted(String)
    }

    enum FailureAction: Equatable {
        case retryWithoutThinkingConfig
        case retryWithoutGoogleSearch
        case fallbackModel(String)
        case stopAuthFailure(String)
        case stopInvalidRequest(String)
        case reconnect(attempt: Int, backoffSeconds: Double)
        case stopReconnectExhausted(String)
    }

    struct TurnState {
        static let maxInputTranscriptCharacters = 800
        static let maxSpokenQuestionCharacters = 1_000
        static let maxAnswerCharacters = 32_000

        private(set) var currentInputTranscriptAccumulator: String = ""
        private(set) var currentSpokenQuestion: String = ""
        private(set) var currentAnswerAccumulator: String = ""
        private(set) var currentQAId: UUID? = nil
        private var answerCharacterCount: Int = 0

        static func rollingTail(_ text: String, maxCharacters: Int) -> String {
            guard maxCharacters > 0, text.count > maxCharacters else { return text }
            let startIdx = text.index(text.endIndex, offsetBy: -maxCharacters)
            return String(text[startIdx...])
        }

        static func boundedPrefix(_ text: String, maxCharacters: Int) -> String {
            guard maxCharacters > 0,
                  let cutoff = text.index(text.startIndex, offsetBy: maxCharacters, limitedBy: text.endIndex),
                  cutoff < text.endIndex else {
                return text
            }
            return String(text[..<cutoff])
        }

        static func appendTranscriptFragment(_ fragment: String, to accumulator: inout String) -> String {
            guard !fragment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return accumulator.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let boundedFragment = rollingTail(fragment, maxCharacters: maxInputTranscriptCharacters)
            if accumulator.isEmpty {
                accumulator = boundedFragment
            } else if accumulator.last?.isWhitespace == true || boundedFragment.first?.isWhitespace == true {
                accumulator += boundedFragment
            } else if let first = boundedFragment.first, (first.isLetter || first.isNumber) {
                accumulator += " " + boundedFragment
            } else {
                accumulator += boundedFragment
            }
            accumulator = rollingTail(accumulator, maxCharacters: maxInputTranscriptCharacters)
            return accumulator.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        static func nonThoughtText(from part: [String: Any]) -> String? {
            if (part["thought"] as? Bool) == true {
                return nil
            }
            guard let text = part["text"] as? String, !text.isEmpty else {
                return nil
            }
            return text
        }

        mutating func appendInputTranscription(_ text: String) -> String? {
            let cleaned = Self.appendTranscriptFragment(text, to: &currentInputTranscriptAccumulator)
            guard !cleaned.isEmpty else { return nil }
            currentSpokenQuestion = Self.rollingTail(cleaned, maxCharacters: Self.maxSpokenQuestionCharacters)
            return cleaned
        }

        mutating func previewInterimInputTranscription(_ text: String) -> String? {
            var preview = currentInputTranscriptAccumulator
            let cleaned = Self.appendTranscriptFragment(text, to: &preview)
            guard !cleaned.isEmpty else { return nil }
            currentSpokenQuestion = Self.rollingTail(cleaned, maxCharacters: Self.maxSpokenQuestionCharacters)
            return cleaned
        }

        mutating func appendAnswerChunk(_ chunk: String) -> (qaID: UUID, question: String, fullAnswer: String, didAppend: Bool) {
            var didAppend = false
            if answerCharacterCount < Self.maxAnswerCharacters, !chunk.isEmpty {
                let remaining = Self.maxAnswerCharacters - answerCharacterCount
                let toAppend = Self.boundedPrefix(chunk, maxCharacters: remaining)
                if !toAppend.isEmpty {
                    currentAnswerAccumulator += toAppend
                    answerCharacterCount += toAppend.count
                    didAppend = true
                }
            }
            let qaID: UUID
            if let existing = currentQAId {
                qaID = existing
            } else {
                let fresh = UUID()
                currentQAId = fresh
                qaID = fresh
                didAppend = true
            }
            let question = !currentSpokenQuestion.isEmpty ? currentSpokenQuestion : "Live Question"
            return (qaID, question, currentAnswerAccumulator, didAppend)
        }

        mutating func handleInterruption() -> (qaID: UUID?, partialAnswer: String) {
            let qaID = currentQAId
            let partial = currentAnswerAccumulator
            currentAnswerAccumulator = ""
            answerCharacterCount = 0
            currentQAId = nil
            currentInputTranscriptAccumulator = ""
            currentSpokenQuestion = ""
            return (qaID, partial)
        }

        mutating func finalizeTurn() -> (qaID: UUID?, finalAnswer: String) {
            let qaID = currentQAId
            let final = currentAnswerAccumulator
            currentAnswerAccumulator = ""
            answerCharacterCount = 0
            currentQAId = nil
            currentInputTranscriptAccumulator = ""
            currentSpokenQuestion = ""
            return (qaID, final)
        }

        mutating func clearInFlightAnswer() -> UUID? {
            let qaID = currentQAId
            currentAnswerAccumulator = ""
            answerCharacterCount = 0
            currentQAId = nil
            return qaID
        }

        mutating func prepareManualTurn(qaID: UUID, question: String) {
            reset()
            currentInputTranscriptAccumulator = Self.rollingTail(question, maxCharacters: Self.maxInputTranscriptCharacters)
            currentSpokenQuestion = Self.boundedPrefix(question, maxCharacters: Self.maxSpokenQuestionCharacters)
            currentQAId = qaID
        }

        mutating func clearInputTranscriptBuffer() {
            currentInputTranscriptAccumulator = ""
            if currentQAId == nil {
                currentSpokenQuestion = ""
            }
        }

        mutating func reset() {
            currentInputTranscriptAccumulator = ""
            currentSpokenQuestion = ""
            currentAnswerAccumulator = ""
            answerCharacterCount = 0
            currentQAId = nil
        }
    }

    private let queue = DispatchQueue(label: "com.mycluely.geminilive", qos: .userInitiated)
    private let lifecycle = AsyncOperationEpoch()
    private var runID: UUID?
    private var webSocketTask: URLSessionWebSocketTask?
    private var session: URLSession?

    private var ownerSessionID: UUID?
    private var configuredAPIKey: String?
    private var configuredModel: String?
    private var configuredSourceLabel: String = AudioSourceType.microphone.rawValue
    private var isRunning: Bool = false
    private var isSetupComplete: Bool = false
    private var isReconnecting: Bool = false
    private var reconnectAttempts: Int = 0
    private var goAwayReconnectAttempts: Int = 0
    private var lastGoAwayUptime: TimeInterval? = nil
    internal var onGoAwayScheduleReconnectForTesting: ((Int, Double) -> Void)? = nil
    private var currentModel: String = GeminiLiveClient.defaultModel
    private var didFallbackToPreviousModel: Bool = false
    private var omitThinkingConfigForStandardModel: Bool = false
    private var omitGoogleSearchForCurrentModel: Bool = false
    private var hasOutputTranscriptionInTurn: Bool = false

    // Accumulation buffer for 16kHz 16-bit PCM audio (chunked every ~100ms = 3200 bytes)
    private var pendingAudioData = Data()
    private let targetChunkSizeBytes = 3200 // 1600 samples * 2 bytes = 100ms at 16kHz

    // State tracking for Q&A
    private var turnState = TurnState()
    private var wasPaused: Bool = false

    // Audio playback & callback synchronization
    private let lock = NSLock()
    private var _shouldSpeakAnswers: Bool = false
    private var _isReadyForInput: Bool = false
    private var _transcriptClearEpoch: UInt64 = 0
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

    internal init() {
        self._shouldSpeakAnswers = false
    }

    internal static func makeForTesting() -> GeminiLiveClient {
        GeminiLiveClient()
    }

    private func bumpTranscriptClearEpoch() {
        lock.lock()
        _transcriptClearEpoch &+= 1
        lock.unlock()
    }

    private func currentTranscriptClearEpoch() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return _transcriptClearEpoch
    }

    private func isTranscriptClearEpochCurrent(_ candidate: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return _transcriptClearEpoch == candidate
    }

    public func clearInputTranscriptBuffer() {
        bumpTranscriptClearEpoch()
        queue.async { [weak self] in
            self?.turnState.clearInputTranscriptBuffer()
        }
    }

    internal func seedInputTranscriptForTesting(_ text: String, activeQAId: UUID? = nil) {
        queue.sync {
            _ = turnState.appendInputTranscription(text)
            if let activeQAId {
                turnState.prepareManualTurn(qaID: activeQAId, question: text)
            }
        }
    }

    internal func inputTranscriptSnapshotForTesting() -> (accumulator: String, spokenQuestion: String) {
        queue.sync {
            (turnState.currentInputTranscriptAccumulator, turnState.currentSpokenQuestion)
        }
    }

    internal func flushQueueForTesting() {
        queue.sync {}
    }

    // MARK: - Lifecycle

    public func start() {
        guard let runID = lifecycle.begin() else { return }
        Task { @MainActor [weak self] in
            guard let self, self.lifecycle.isActive(runID) else { return }
            let owner = AuthManager.shared.isAuthenticated ? AuthManager.shared.sessionID : nil
            let apiKey = AppState.shared.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let model = AppState.shared.geminiLiveModel.trimmingCharacters(in: .whitespacesAndNewlines)
            let sourceLabel = AppState.shared.audioSource.rawValue
            self.queue.async { [weak self] in
                self?.start(runID: runID, owner: owner, apiKey: apiKey, model: model, sourceLabel: sourceLabel)
            }
        }
    }

    public func start(configuration: ListeningSessionConfiguration, ownerSessionID: UUID) {
        guard let runID = lifecycle.begin() else { return }
        let apiKey = configuration.geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = configuration.geminiLiveModel.trimmingCharacters(in: .whitespacesAndNewlines)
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
        hasOutputTranscriptionInTurn = false
        wasPaused = false
        didFallbackToPreviousModel = false
        omitThinkingConfigForStandardModel = false
        omitGoogleSearchForCurrentModel = false
        shutdownAudioPlayback()
        self.runID = runID
        self.ownerSessionID = owner
        self.configuredAPIKey = apiKey
        self.configuredModel = model
        self.configuredSourceLabel = sourceLabel
        isRunning = true
        isReconnecting = false
        reconnectAttempts = 0
        goAwayReconnectAttempts = 0
        lastGoAwayUptime = nil
        connectWebSocket()
    }

    public func stop() {
        bumpTranscriptClearEpoch()
        let stoppedEpoch = lifecycle.invalidate()
        queue.async { [weak self] in
            self?.cleanupStoppedRun(statusEpoch: stoppedEpoch)
        }
    }

    private func cleanupStoppedRun(statusEpoch: UUID?) {
        // A newer start can already be running. Do not stop that run.
        if let runID, lifecycle.isActive(runID) { return }
        isRunning = false
        isSetupComplete = false
        isReconnecting = false
        goAwayReconnectAttempts = 0
        lastGoAwayUptime = nil
        didFallbackToPreviousModel = false
        omitThinkingConfigForStandardModel = false
        omitGoogleSearchForCurrentModel = false
        hasOutputTranscriptionInTurn = false
        configuredAPIKey = nil
        configuredModel = nil
        disconnectWebSocket()
        pendingAudioData.removeAll()
        turnState.reset()
        wasPaused = false
        shutdownAudioPlayback()

        if let statusEpoch {
            Task { @MainActor in
                guard self.lifecycle.isCurrent(statusEpoch),
                      AppState.shared.aiProvider == .gemini else { return }
                AppState.shared.liveStreamingStatus = "Inactive"
            }
        }
    }

    @discardableResult
    public func sendTextPrompt(_ text: String, qaID: UUID = UUID()) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let activeRunID = lifecycle.activeToken, isReadyForInput else { return false }
        queue.async { [weak self] in
            guard let self, self.isRunning, self.isSetupComplete,
                  self.runID == activeRunID, self.lifecycle.isActive(activeRunID),
                  let task = self.webSocketTask else { return }
            self.stopAudioPlayback()
            self.hasOutputTranscriptionInTurn = false
            self.turnState.prepareManualTurn(qaID: qaID, question: trimmed)
            let payload = Self.makeClientTextTurnPayload(text: trimmed)
            guard let jsonData = try? JSONSerialization.data(withJSONObject: payload, options: []),
                  let jsonString = String(data: jsonData, encoding: .utf8) else { return }
            task.send(.string(jsonString)) { [weak self] error in
                if let error {
                    print("[GeminiLiveClient] Text prompt send error (details omitted)")
                    self?.handleSendFailure(for: task, runID: activeRunID, error: error)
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
                if self.isSetupComplete, self.webSocketTask != nil {
                    if !self.pendingAudioData.isEmpty {
                        let trailing = self.pendingAudioData
                        self.pendingAudioData.removeAll()
                        self.sendAudioChunk(trailing)
                    }
                    self.sendAudioStreamEnd()
                } else {
                    self.pendingAudioData.removeAll()
                }
                self.stopAudioPlayback()
                Task { @MainActor [owner = self.ownerSessionID, runID = activeRunID] in
                    guard self.lifecycle.isActive(runID),
                          AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                          AppState.shared.aiProvider == .gemini else { return }
                    AppState.shared.liveStreamingStatus = "Paused"
                }
            } else {
                guard self.wasPaused else { return }
                self.wasPaused = false
                let isReady = self.isSetupComplete
                let model = self.currentModel
                Task { @MainActor [owner = self.ownerSessionID, runID = activeRunID] in
                    guard self.lifecycle.isActive(runID),
                          AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                          AppState.shared.aiProvider == .gemini else { return }
                    AppState.shared.liveStreamingStatus = isReady
                        ? "Live Cloud Streaming Active"
                        : "Connecting to Gemini Live (\(model))..."
                }
            }
        }
    }

    // MARK: - Audio Ingestion

    public func appendAudioBuffer(_ pcmBuffer: AVAudioPCMBuffer) {
        guard let runID = lifecycle.activeToken else { return }
        queue.async { [weak self] in
            guard let self = self, self.isRunning,
                  self.runID == runID, self.lifecycle.isActive(runID) else { return }

            let isPaused = self.wasPaused || AudioManager.shared.isPaused
            if isPaused {
                if !self.wasPaused {
                    self.wasPaused = true
                    self.sendAudioStreamEnd()
                    self.stopAudioPlayback()
                }
                return
            }

            // Convert Float32 16kHz samples to 16-bit signed PCM little-endian
            let frameCount = Int(pcmBuffer.frameLength)
            guard frameCount > 0, let floatChannel = pcmBuffer.floatChannelData?[0] else { return }

            var pcm16Data = Data(capacity: frameCount * 2)
            for i in 0..<frameCount {
                let sample = max(-1.0, min(1.0, floatChannel[i]))
                var int16Sample = Int16(sample * 32767.0).littleEndian
                withUnsafeBytes(of: &int16Sample) { bytes in
                    pcm16Data.append(contentsOf: bytes)
                }
            }

            self.pendingAudioData.append(pcm16Data)

            // Only stream if setup has completed on server
            guard self.isSetupComplete, self.webSocketTask != nil else {
                // Keep last 1 second of audio in buffer while connecting
                if self.pendingAudioData.count > 32000 {
                    self.pendingAudioData = Data(self.pendingAudioData.suffix(32000))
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
            let message = "Enter your Google Gemini API key to enable 24/7 Live Cloud Streaming."
            let failureCallback = self.onPermanentFailure
            Task { @MainActor [owner = self.ownerSessionID] in
                guard let stoppedEpoch, self.lifecycle.isCurrent(stoppedEpoch),
                      AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                      AppState.shared.aiProvider == .gemini else { return }
                AppState.shared.liveStreamingStatus = "API Key Required"
                AppState.shared.permissionMessage = message
                failureCallback?(NSError(domain: "MyCluely.GeminiLive", code: 401, userInfo: [NSLocalizedDescriptionKey: message]))
            }
            return
        }

        let model: String
        if didFallbackToPreviousModel {
            model = self.currentModel
        } else {
            var resolved = (configuredModel ?? Self.defaultModel).trimmingCharacters(in: .whitespacesAndNewlines)
            if resolved.isEmpty || resolved.contains("3.1") || resolved.contains("2.0") {
                resolved = Self.defaultModel
            }
            model = resolved
        }
        if model != self.currentModel {
            self.omitThinkingConfigForStandardModel = false
            self.omitGoogleSearchForCurrentModel = false
        }
        self.currentModel = model

        let currentlyPaused = self.wasPaused
        Task { @MainActor [owner = self.ownerSessionID, runID = self.runID] in
            guard let runID, self.lifecycle.isActive(runID),
                  AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                  AppState.shared.aiProvider == .gemini else { return }
            AppState.shared.liveStreamingStatus = currentlyPaused
                ? "Paused"
                : "Connecting to Gemini Live (\(model))..."
        }

        let urlString = "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
        guard let url = URL(string: urlString) else {
            print("[GeminiLiveClient] Invalid WebSocket URL")
            return
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30.0
        self.session = URLSession(configuration: config)
        var request = URLRequest(url: url)
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        guard lifecycle.isActive(runID) else { return }
        let task = session!.webSocketTask(with: request)
        self.webSocketTask = task
        task.resume()

        print("[GeminiLiveClient] WebSocket connecting to Gemini Live API (\(model))...")
        sendSetupMessage()
        listenForMessages()
    }

    private func disconnectWebSocket() {
        isSetupComplete = false
        setReadyForInput(false)
        resetPlaybackBufferTracking()
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        session?.invalidateAndCancel()
        session = nil
    }

    // MARK: - Protocol Messages

    static func makeSetupPayload(
        model: String,
        omitThinkingForStandardModel: Bool,
        includeGoogleSearch: Bool = true
    ) -> [String: Any] {
        let formattedModel = model.hasPrefix("models/") ? model : "models/\(model)"

        var generationConfig: [String: Any] = [
            "responseModalities": ["AUDIO"],
            "speechConfig": [
                "voiceConfig": [
                    "prebuiltVoiceConfig": [
                        "voiceName": "Puck"
                    ]
                ]
            ]
        ]

        // Configure thinking budget for Gemini Live: 2048 on Thinking tier, 0 on standard Live when supported
        if model.contains("extended-thinking") || model.contains("thinking") {
            generationConfig["thinkingConfig"] = [
                "thinkingBudget": 2048
            ]
        } else if !omitThinkingForStandardModel {
            generationConfig["thinkingConfig"] = [
                "thinkingBudget": 0
            ]
        }

        var setup: [String: Any] = [
            "model": formattedModel,
            "generationConfig": generationConfig,
            "inputAudioTranscription": [String: Any](),
            "outputAudioTranscription": [String: Any](),
            "systemInstruction": [
                "parts": [
                    [
                        "text": AnswerService.buildSystemPrompt(isLiveAudioStream: true)
                    ]
                ]
            ]
        ]

        if includeGoogleSearch {
            setup["tools"] = [
                ["googleSearch": [String: Any]()]
            ]
        }

        return [
            "setup": setup
        ]
    }

    static func makeClientTextTurnPayload(text: String) -> [String: Any] {
        [
            "clientContent": [
                "turns": [
                    [
                        "role": "user",
                        "parts": [
                            ["text": text]
                        ]
                    ]
                ],
                "turnComplete": true
            ]
        ]
    }

    private func sendSetupMessage() {
        let model = self.currentModel
        let formattedModel = model.hasPrefix("models/") ? model : "models/\(model)"
        let setupPayload = Self.makeSetupPayload(
            model: model,
            omitThinkingForStandardModel: omitThinkingConfigForStandardModel,
            includeGoogleSearch: !omitGoogleSearchForCurrentModel
        )

        guard let jsonData = try? JSONSerialization.data(withJSONObject: setupPayload, options: []),
              let jsonString = String(data: jsonData, encoding: .utf8) else { return }
        guard let task = webSocketTask, let runID, lifecycle.isActive(runID) else { return }
        task.send(.string(jsonString)) { [weak self] error in
            if let error {
                print("[GeminiLiveClient] Setup send error (details omitted)")
                self?.handleSendFailure(for: task, runID: runID, error: error)
            } else {
                print("[GeminiLiveClient] Setup message sent to Gemini Live API (\(formattedModel))")
            }
        }
    }

    private func sendAudioChunk(_ pcmData: Data) {
        let base64String = pcmData.base64EncodedString()
        let audioMessage: [String: Any] = [
            "realtimeInput": [
                "audio": [
                    "mimeType": "audio/pcm;rate=16000",
                    "data": base64String
                ]
            ]
        ]

        guard let jsonData = try? JSONSerialization.data(withJSONObject: audioMessage),
              let jsonString = String(data: jsonData, encoding: .utf8) else { return }
        guard let task = webSocketTask, let runID, lifecycle.isActive(runID) else { return }
        task.send(.string(jsonString)) { [weak self] error in
            if let error {
                print("[GeminiLiveClient] Audio chunk send error (details omitted)")
                self?.handleSendFailure(for: task, runID: runID, error: error)
            }
        }
    }

    private func sendAudioStreamEnd() {
        let endMessage: [String: Any] = [
            "realtimeInput": [
                "audioStreamEnd": true
            ]
        ]
        guard let jsonData = try? JSONSerialization.data(withJSONObject: endMessage),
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
                    self.processWebSocketMessage(message, from: task)
                    if self.isRunning, self.webSocketTask === task, self.lifecycle.isActive(runID) {
                        self.listenForMessages()
                    }
                case .failure(let error):
                    print("[GeminiLiveClient] WebSocket receive failed (details omitted)")
                    self.handleConnectionFailure(task: task, serverError: nil, transportError: error)
                }
            }
        }
    }

    private func processWebSocketMessage(_ message: URLSessionWebSocketTask.Message, from task: URLSessionWebSocketTask) {
        guard let runID, lifecycle.isActive(runID), webSocketTask === task else { return }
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

        // 0. Server Error Payload
        if let errorDict = json["error"] as? [String: Any] {
            print("[GeminiLiveClient] Server returned error payload (details omitted)")
            handleConnectionFailure(task: webSocketTask, serverError: errorDict, transportError: nil)
            return
        }

        // 1. Setup Complete
        if json["setupComplete"] != nil {
            print("[GeminiLiveClient] Setup Complete received! Live session active.")
            isSetupComplete = true
            setReadyForInput(true)
            reconnectAttempts = 0
            if !wasPaused {
                flushPendingAudio()
            }
            let currentlyPaused = wasPaused
            Task { @MainActor [owner = self.ownerSessionID, runID = self.runID] in
                guard let runID, self.lifecycle.isActive(runID),
                      AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                      AppState.shared.aiProvider == .gemini else { return }
                AppState.shared.liveStreamingStatus = currentlyPaused
                    ? "Paused"
                    : "Live Cloud Streaming Active"
                AppState.shared.permissionMessage = nil
            }
            return
        }

        // 2. Server Content
        if let serverContent = json["serverContent"] as? [String: Any] {
            // Interrupted Signal (User started speaking while model was outputting)
            if let interrupted = serverContent["interrupted"] as? Bool, interrupted {
                print("[GeminiLiveClient] Model response interrupted by user speech")
                stopAudioPlayback()
                hasOutputTranscriptionInTurn = false
                let (interruptedID, partialAnswer) = turnState.handleInterruption()
                if let interruptedID {
                    Task { @MainActor [owner = self.ownerSessionID, runID = self.runID] in
                        guard let runID, self.lifecycle.isActive(runID),
                              AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                              AppState.shared.aiProvider == .gemini else { return }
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
            }

            // Input Audio Transcription (Accumulated within current user turn)
            if let inTrans = serverContent["inputTranscription"] as? [String: Any],
               let text = inTrans["text"] as? String,
               let cleaned = turnState.appendInputTranscription(text) {
                let activeID = turnState.currentQAId
                let clearEpoch = currentTranscriptClearEpoch()
                Task { @MainActor [owner = self.ownerSessionID, runID = self.runID] in
                    guard let runID, self.lifecycle.isActive(runID),
                          self.isTranscriptClearEpochCurrent(clearEpoch),
                          AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                          AppState.shared.aiProvider == .gemini else { return }
                    AppState.shared.liveTranscript = cleaned
                    if let activeID, var current = AppState.shared.activeQA, current.id == activeID {
                        current.question = cleaned
                        AppState.shared.activeQA = current
                    }
                }
            }

            // Interim Input Audio Transcription (Preview without permanently mutating committed turn prefix)
            if let interim = serverContent["interimInputTranscription"] as? [String: Any],
               let text = interim["text"] as? String,
               let cleaned = turnState.previewInterimInputTranscription(text) {
                let activeID = turnState.currentQAId
                let clearEpoch = currentTranscriptClearEpoch()
                Task { @MainActor [owner = self.ownerSessionID, runID = self.runID] in
                    guard let runID, self.lifecycle.isActive(runID),
                          self.isTranscriptClearEpochCurrent(clearEpoch),
                          AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                          AppState.shared.aiProvider == .gemini else { return }
                    AppState.shared.liveTranscript = cleaned
                    if let activeID, var current = AppState.shared.activeQA, current.id == activeID {
                        current.question = cleaned
                        AppState.shared.activeQA = current
                    }
                }
            }

            // Output Audio Transcription (Model Answer Text Stream)
            if let outTrans = serverContent["outputTranscription"] as? [String: Any],
               let text = outTrans["text"] as? String, !text.isEmpty {
                hasOutputTranscriptionInTurn = true
                handleStreamingAnswerChunk(text)
            }

            // Model Turn Parts
            if let modelTurn = serverContent["modelTurn"] as? [String: Any],
               let parts = modelTurn["parts"] as? [[String: Any]] {
                for part in parts {
                    // Skip internal reasoning / thought parts
                    if (part["thought"] as? Bool) == true {
                        continue
                    }
                    if !hasOutputTranscriptionInTurn, let text = Self.TurnState.nonThoughtText(from: part) {
                        handleStreamingAnswerChunk(text)
                    }
                    // Audio PCM part if spoken answers are enabled
                    if let inlineData = part["inlineData"] as? [String: Any],
                       let base64 = inlineData["data"] as? String,
                       base64.utf8.count <= Self.maxPlaybackBase64Bytes,
                       let pcmData = Data(base64Encoded: base64) {
                        playAudioPcmData(pcmData)
                    }
                }
            }

            // Turn Complete Signal
            if let turnComplete = serverContent["turnComplete"] as? Bool, turnComplete {
                hasOutputTranscriptionInTurn = false
                finalizeCurrentAnswer()
            }
        }

        // 3. GoAway Signal (Server indicates connection is retiring)
        if json["goAway"] != nil {
            handleGoAway(from: task, runID: runID)
            return
        }
    }

    static func evaluateGoAway(
        currentGoAwayAttempts: Int,
        secondsSinceLastGoAway: TimeInterval?,
        maxAttempts: Int = maxGoAwayReconnects,
        resetWindowSeconds: TimeInterval = goAwayWindowResetSeconds
    ) -> GoAwayAction {
        let effectiveAttempts: Int
        if let elapsed = secondsSinceLastGoAway, elapsed >= resetWindowSeconds {
            effectiveAttempts = 0
        } else {
            effectiveAttempts = currentGoAwayAttempts
        }
        let nextAttempt = effectiveAttempts + 1
        if nextAttempt > maxAttempts {
            return .stopReconnectExhausted("Gemini Live repeatedly closed the connection (GoAway). Please restart listening.")
        }
        let backoff = min(8.0, Double(nextAttempt) * 1.5)
        return .reconnect(attempt: nextAttempt, backoffSeconds: backoff)
    }

    private func handleGoAway(from task: URLSessionWebSocketTask, runID: UUID) {
        guard lifecycle.isActive(runID), isRunning, !isReconnecting, webSocketTask === task else { return }
        print("[GeminiLiveClient] Server sent GoAway. Disconnecting retiring socket...")
        finalizeCurrentAnswer()
        stopAudioPlayback()
        disconnectWebSocket()

        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = lastGoAwayUptime.map { now - $0 }
        let action = Self.evaluateGoAway(
            currentGoAwayAttempts: goAwayReconnectAttempts,
            secondsSinceLastGoAway: elapsed
        )
        lastGoAwayUptime = now

        switch action {
        case .stopReconnectExhausted(let message):
            stopPermanentFailure(status: "Connection Failed", message: message)

        case .reconnect(let attempt, let backoff):
            goAwayReconnectAttempts = attempt
            isReconnecting = true
            isSetupComplete = false
            setReadyForInput(false)

            if let hook = onGoAwayScheduleReconnectForTesting {
                hook(attempt, backoff)
                return
            }

            Task { @MainActor [owner = self.ownerSessionID, runID = self.runID] in
                guard let runID, self.lifecycle.isActive(runID),
                      AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                      AppState.shared.aiProvider == .gemini else { return }
                AppState.shared.liveStreamingStatus = "Reconnecting in \(Int(ceil(backoff)))s..."
            }

            queue.asyncAfter(deadline: .now() + backoff) { [weak self] in
                guard let self, self.isRunning, self.runID == runID,
                      self.lifecycle.isActive(runID), self.webSocketTask == nil else { return }
                self.isReconnecting = false
                self.connectWebSocket()
            }
        }
    }

    internal func configureGoAwayTestState(
        activeTask: URLSessionWebSocketTask,
        isReconnecting: Bool = false,
        goAwayAttempts: Int = 0,
        lastGoAwayUptime: TimeInterval? = nil
    ) -> UUID {
        let newRunID = lifecycle.begin() ?? (lifecycle.activeToken ?? UUID())
        queue.sync {
            self.runID = newRunID
            self.webSocketTask = activeTask
            self.isRunning = true
            self.isReconnecting = isReconnecting
            self.goAwayReconnectAttempts = goAwayAttempts
            self.lastGoAwayUptime = lastGoAwayUptime
        }
        return newRunID
    }

    internal func simulateGoAwayMessageForTesting(
        from task: URLSessionWebSocketTask
    ) -> (socketCleared: Bool, isReconnecting: Bool, isRunning: Bool, goAwayAttempts: Int) {
        queue.sync {
            self.processWebSocketMessage(.string("{\"goAway\":{}}"), from: task)
            return (self.webSocketTask == nil, self.isReconnecting, self.isRunning, self.goAwayReconnectAttempts)
        }
    }

    // MARK: - Answer Streaming to HUD

    public static func displayLabel(for model: String) -> String {
        switch model {
        case "gemini-4-live": return "Gemini 4 Live"
        case "gemini-3.8-live": return "Gemini 3.8 Live"
        case "gemini-3.8-live-extended-thinking": return "Gemini 3.8 Live Thinking"
        default: return model
        }
    }

    private func handleStreamingAnswerChunk(_ chunk: String) {
        let update = turnState.appendAnswerChunk(chunk)
        guard update.didAppend else { return }
        let providerLabel = Self.displayLabel(for: currentModel)
        let sourceLabel = configuredSourceLabel

        Task { @MainActor [owner = self.ownerSessionID, runID = self.runID] in
            guard let runID, self.lifecycle.isActive(runID),
                  AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                  AppState.shared.aiProvider == .gemini else { return }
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

    private func finalizeCurrentAnswer() {
        let (qaID, finalAnswer) = turnState.finalizeTurn()
        guard !finalAnswer.isEmpty else { return }

        Task { @MainActor [owner = self.ownerSessionID, runID = self.runID] in
            guard let runID, self.lifecycle.isActive(runID),
                  AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                  AppState.shared.aiProvider == .gemini else { return }
            if var current = AppState.shared.activeQA,
               (qaID == nil || current.id == qaID) {
                current.answer = finalAnswer
                current.status = .completed
                AppState.shared.activeQA = current
            }
        }
    }

    // MARK: - Failure Inspection & Bounded Auto-Reconnect

    static func evaluateFailure(
        httpStatus: Int?,
        closeCode: Int?,
        closeReason: String?,
        serverError: [String: Any]?,
        errorDescription: String?,
        currentModel: String,
        isSetupComplete: Bool,
        didRetryWithoutThinking: Bool,
        didRetryWithoutGoogleSearch: Bool = false,
        didFallbackModel: Bool = false,
        currentReconnectAttempts: Int,
        maxReconnectAttempts: Int = GeminiLiveClient.maxReconnectAttempts
    ) -> FailureAction {
        let errCode = serverError?["code"] as? Int
        let errStatus = (serverError?["status"] as? String)?.uppercased() ?? ""
        let errMessage = serverError?["message"] as? String ?? ""
        let combined = [closeReason, errMessage, errorDescription]
            .compactMap { $0 }
            .joined(separator: " ")
            .lowercased()

        // 1. Immediate stop on invalid API key / authentication / permission errors
        let isAuthError = httpStatus == 401
            || httpStatus == 403
            || errCode == 401
            || errCode == 403
            || errStatus == "UNAUTHENTICATED"
            || errStatus == "PERMISSION_DENIED"
            || closeCode == 1008
            || combined.contains("api key")
            || combined.contains("api_key_invalid")
            || combined.contains("unauthenticated")
            || combined.contains("permission_denied")
            || combined.contains("unauthorized")
            || combined.contains("forbidden")

        if isAuthError {
            return .stopAuthFailure("Gemini API key rejected. Verify your Google Gemini API key in Settings.")
        }

        // 2. If setup fails with an invalid-argument error, strip thinkingConfig first (keeping googleSearch),
        // and only strip googleSearch if setup still fails afterwards.
        let isModelNotFound = httpStatus == 404
            || errCode == 404
            || errStatus == "NOT_FOUND"
            || combined.contains("not found")
            || combined.contains("is not supported for bidigeneratecontent")

        let isToolRejection = combined.contains("tool")
            || combined.contains("google_search")
            || combined.contains("googlesearch")

        let isInvalidArgument = httpStatus == 400
            || errCode == 400
            || errStatus == "INVALID_ARGUMENT"
            || closeCode == 1007
            || combined.contains("thinking")
            || isToolRejection
            || combined.contains("invalid_argument")
            || combined.contains("invalid value")

        if !isSetupComplete
            && !currentModel.contains("thinking")
            && !didRetryWithoutThinking
            && !isToolRejection
            && isInvalidArgument
            && !isModelNotFound {
            return .retryWithoutThinkingConfig
        }

        if !isSetupComplete
            && !didRetryWithoutGoogleSearch
            && isInvalidArgument
            && !isModelNotFound {
            return .retryWithoutGoogleSearch
        }

        if isModelNotFound && !didFallbackModel && currentModel == Self.defaultModel {
            return .fallbackModel(Self.fallbackModel)
        }

        // 3. Stop immediately on non-retryable 400 / 404 request or model rejections
        if isModelNotFound || isInvalidArgument {
            return .stopInvalidRequest("Gemini Live rejected the session configuration or model (\(currentModel)). Check your Gemini model and API access in Settings.")
        }

        // 4. Bounded reconnect with backoff
        let nextAttempt = currentReconnectAttempts + 1
        if nextAttempt > maxReconnectAttempts {
            return .stopReconnectExhausted("Lost connection to Gemini Live after \(maxReconnectAttempts) retry attempts. Check your network connection and restart listening.")
        }
        let backoff = min(8.0, Double(nextAttempt) * 1.5)
        return .reconnect(attempt: nextAttempt, backoffSeconds: backoff)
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
            isSetupComplete: isSetupComplete,
            didRetryWithoutThinking: omitThinkingConfigForStandardModel,
            didRetryWithoutGoogleSearch: omitGoogleSearchForCurrentModel,
            didFallbackModel: didFallbackToPreviousModel,
            currentReconnectAttempts: reconnectAttempts
        )

        switch action {
        case .retryWithoutThinkingConfig:
            print("[GeminiLiveClient] Retrying setup once without thinkingConfig on \(currentModel)...")
            omitThinkingConfigForStandardModel = true
            isSetupComplete = false
            isReconnecting = false
            connectWebSocket()

        case .retryWithoutGoogleSearch:
            print("[GeminiLiveClient] Retrying setup once without googleSearch tool on \(currentModel)...")
            omitGoogleSearchForCurrentModel = true
            isSetupComplete = false
            isReconnecting = false
            connectWebSocket()

        case .fallbackModel(let nextModel):
            print("[GeminiLiveClient] Falling back from \(currentModel) to \(nextModel)...")
            didFallbackToPreviousModel = true
            currentModel = nextModel
            omitThinkingConfigForStandardModel = false
            omitGoogleSearchForCurrentModel = false
            isSetupComplete = false
            isReconnecting = false
            connectWebSocket()

        case .stopAuthFailure(let message):
            stopPermanentFailure(status: "Authentication Failed", message: message)

        case .stopInvalidRequest(let message):
            stopPermanentFailure(status: "Configuration Error", message: message)

        case .stopReconnectExhausted(let message):
            stopPermanentFailure(status: "Connection Failed", message: message)

        case .reconnect(let attempt, let backoff):
            isReconnecting = true
            isSetupComplete = false
            setReadyForInput(false)
            reconnectAttempts = attempt
            stopAudioPlayback()
            let inFlightQAID = turnState.clearInFlightAnswer()

            Task { @MainActor [owner = self.ownerSessionID, runID = self.runID] in
                guard let runID, self.lifecycle.isActive(runID),
                      AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                      AppState.shared.aiProvider == .gemini else { return }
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
                print("[GeminiLiveClient] Attempting auto-reconnect (\(self.reconnectAttempts)/\(Self.maxReconnectAttempts))...")
                self.connectWebSocket()
            }
        }
    }

    private func stopPermanentFailure(status: String, message: String) {
        guard let activeRunID = self.runID else { return }
        let stoppedEpoch = lifecycle.invalidate(ifCurrent: activeRunID)
        let inFlightQAID = turnState.clearInFlightAnswer()
        let providerLabel = Self.displayLabel(for: currentModel)
        let sourceLabel = configuredSourceLabel
        let failureCallback = self.onPermanentFailure
        isRunning = false
        isSetupComplete = false
        isReconnecting = false
        goAwayReconnectAttempts = 0
        lastGoAwayUptime = nil
        hasOutputTranscriptionInTurn = false
        disconnectWebSocket()
        pendingAudioData.removeAll()
        turnState.reset()
        shutdownAudioPlayback()

        Task { @MainActor [owner = self.ownerSessionID] in
            guard let stoppedEpoch, self.lifecycle.isCurrent(stoppedEpoch),
                  AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == owner,
                  AppState.shared.aiProvider == .gemini else { return }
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
                    question: "Gemini Live Error",
                    answer: message,
                    status: .error(message),
                    providerLabel: providerLabel,
                    sourceLabel: sourceLabel
                )
            }
            failureCallback?(NSError(domain: "MyCluely.GeminiLive", code: 1, userInfo: [NSLocalizedDescriptionKey: message]))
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

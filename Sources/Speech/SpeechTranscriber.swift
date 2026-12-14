import Foundation
import Speech
import AVFoundation

public final class SpeechTranscriber: @unchecked Sendable {
    public static let shared = SpeechTranscriber()

    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var questionDetector: QuestionDetector?
    private let queue = DispatchQueue(label: "com.mycluely.speechtranscriber")
    private let lifecycleLock = NSLock()
    private var generation: UInt64 = 0
    private var transcriptClearEpoch: UInt64 = 0
    private var requestedRunning = false
    private var _onFailure: ((Error) -> Void)?
    private var ownerSessionID: UUID?
    private var isRunning = false
    private var recognitionID: UUID?
    private var completedTranscriptPrefix: String = ""
    private var latestSegmentTranscript: String = ""
    private var carryoverShortPrefix: String = ""
    private var sessionStartUptime: TimeInterval = 0
    private var consecutiveImmediateErrors: Int = 0

    public var onFailure: ((Error) -> Void)? {
        get { withLifecycleLock { _onFailure } }
        set { withLifecycleLock { _onFailure = newValue } }
    }

    public var isOnDeviceRecognitionAvailable: Bool {
        guard let recognizer = Self.selectSpeechRecognizer() else { return false }
        return recognizer.isAvailable && recognizer.supportsOnDeviceRecognition
    }

    internal init() {}

    internal static func makeForTesting() -> SpeechTranscriber {
        SpeechTranscriber()
    }

    public static func selectSpeechRecognizer(
        primaryLocale: Locale = .current,
        fallbackLocale: Locale = Locale(identifier: "en-US")
    ) -> SFSpeechRecognizer? {
        let primary = SFSpeechRecognizer(locale: primaryLocale)
        if let primary, primary.supportsOnDeviceRecognition, primary.isAvailable {
            return primary
        }
        let fallback = SFSpeechRecognizer(locale: fallbackLocale)
        if let fallback, fallback.supportsOnDeviceRecognition, fallback.isAvailable {
            return fallback
        }
        if let primary, primary.supportsOnDeviceRecognition {
            return primary
        }
        if let fallback, fallback.supportsOnDeviceRecognition {
            return fallback
        }
        return primary ?? fallback
    }

    public static func requestAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    @MainActor
    public static func presentDetectedQuestion(
        _ question: String,
        in state: AppState,
        answerService: AnswerService? = nil
    ) {
        if state.activeQA != nil {
            state.dismissActiveQA()
        }
        let providerLabel: String = state.usesOpenRouterAnswers
            ? AnswerService.providerDisplayLabel(for: state.openRouterModelName, backend: .openRouter)
            : AnswerService.providerDisplayLabel(for: state.modelName, backend: .gemini)
        let item = QAItem(
            question: question,
            answer: "",
            status: state.autoAnswer ? .generating : .detecting,
            providerLabel: providerLabel,
            sourceLabel: state.audioSource.rawValue
        )
        state.activeQA = item
        if state.autoAnswer {
            (answerService ?? .shared).generateAnswer(for: item)
        }
    }

    public func start() {
        guard let operationGeneration = beginStart() else { return }
        Task { @MainActor [weak self] in
            guard let self, self.isCurrent(operationGeneration), AuthManager.shared.isAuthenticated else { return }
            let sessionID = AuthManager.shared.sessionID
            let status = SFSpeechRecognizer.authorizationStatus() == .notDetermined
                ? await Self.requestAuthorization() : SFSpeechRecognizer.authorizationStatus()
            guard self.isCurrent(operationGeneration), AuthManager.shared.isAuthenticated,
                  AuthManager.shared.sessionID == sessionID else { return }
            guard status == .authorized else {
                self.reportFailure("Allow Speech Recognition in System Settings to use Local STT.", generation: operationGeneration)
                return
            }
            self.queue.async { [weak self] in
                guard let self, self.isCurrent(operationGeneration), !self.isRunning else { return }
                self.isRunning = true
                self.completedTranscriptPrefix = ""
                self.latestSegmentTranscript = ""
                self.carryoverShortPrefix = ""
                self.consecutiveImmediateErrors = 0
                self.startRecognitionSession(generation: operationGeneration, owner: sessionID, isRollover: false)
            }
        }
    }

    public func stop() {
        withLifecycleLock {
            generation &+= 1
            transcriptClearEpoch &+= 1
            requestedRunning = false
        }
        queue.async { [weak self] in
            guard let self else { return }
            self.isRunning = false
            self.stopRecognitionSession()
        }
    }

    public func clearTranscriptBuffer() {
        withLifecycleLock {
            transcriptClearEpoch &+= 1
        }
        queue.async { [weak self] in
            self?.clearTranscriptBufferOnQueue()
        }
    }

    private func clearTranscriptBufferOnQueue() {
        completedTranscriptPrefix = ""
        latestSegmentTranscript = ""
        carryoverShortPrefix = ""
        questionDetector?.reset()

        guard isRunning,
              let operationGeneration = currentGeneration(),
              let sessionID = ownerSessionID else {
            return
        }

        // Start a fresh recognition task without archiving erased speech so subsequent words cannot resurrect it.
        startRecognitionSession(generation: operationGeneration, owner: sessionID, isRollover: false)
    }

    internal func seedShadowBuffersForTesting(
        completedPrefix: String,
        latestSegment: String,
        carryoverPrefix: String
    ) {
        queue.sync {
            completedTranscriptPrefix = completedPrefix
            latestSegmentTranscript = latestSegment
            carryoverShortPrefix = carryoverPrefix
        }
    }

    internal func shadowBufferSnapshotForTesting() -> (completedPrefix: String, latestSegment: String, carryoverPrefix: String) {
        queue.sync {
            (completedTranscriptPrefix, latestSegmentTranscript, carryoverShortPrefix)
        }
    }

    internal func flushQueueForTesting() {
        queue.sync {}
    }

    public func appendAudioBuffer(_ buffer: AVAudioPCMBuffer) {
        guard let operationGeneration = currentGeneration() else { return }
        queue.async { [weak self] in
            guard let self, self.isCurrent(operationGeneration), self.isRunning,
                  !AudioManager.shared.isPaused else { return }
            self.recognitionRequest?.append(buffer)
        }
    }

    private func startRecognitionSession(
        generation operationGeneration: UInt64,
        owner sessionID: UUID,
        isRollover: Bool
    ) {
        if isRollover {
            archiveSegmentForRollover()
            teardownRecognitionTaskOnly()
        } else {
            stopRecognitionSession()
        }

        guard isCurrent(operationGeneration), isRunning else { return }
        guard let recognizer = Self.selectSpeechRecognizer(), recognizer.isAvailable else {
            isRunning = false
            stopRecognitionSession()
            reportFailure("Speech recognizer is currently unavailable on this device.", generation: operationGeneration)
            return
        }
        guard recognizer.supportsOnDeviceRecognition else {
            isRunning = false
            stopRecognitionSession()
            reportFailure("On-device speech recognition is unavailable for this language. Select another supported language or choose Cloud Live mode.", generation: operationGeneration)
            return
        }

        ownerSessionID = sessionID
        let sessionRecognitionID = UUID()
        recognitionID = sessionRecognitionID
        sessionStartUptime = ProcessInfo.processInfo.systemUptime

        let detector: QuestionDetector
        if isRollover, let existingDetector = questionDetector {
            existingDetector.resetPendingState()
            detector = existingDetector
        } else {
            let freshDetector = QuestionDetector()
            freshDetector.onQuestionDetected = { [weak self] question in
                self?.handleQuestionDetected(question, generation: operationGeneration, owner: sessionID)
            }
            questionDetector = freshDetector
            detector = freshDetector
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = true
        recognitionRequest = request

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            // Speech invokes this callback on its own queue. All mutable recognition state
            // belongs to our serial queue, including callbacks from an older recognition task.
            self?.queue.async { [weak self] in
                guard let self, self.isCurrent(operationGeneration), self.isRunning,
                      self.ownerSessionID == sessionID, self.recognitionID == sessionRecognitionID else { return }
                if let result {
                    self.consecutiveImmediateErrors = 0
                    let transcription = result.bestTranscription.formattedString
                    let isFinal = result.isFinal
                    self.latestSegmentTranscript = transcription

                    let combined = Self.combineTranscript(
                        prefix: self.completedTranscriptPrefix,
                        current: transcription,
                        maxCharacters: 800
                    )
                    let clearEpoch = self.currentTranscriptClearEpoch()
                    Task { @MainActor [weak self] in
                        guard let self, self.isCurrent(operationGeneration),
                              self.isTranscriptClearEpochCurrent(clearEpoch),
                              AuthManager.shared.isAuthenticated,
                              AuthManager.shared.sessionID == sessionID else { return }
                        AppState.shared.liveTranscript = combined
                    }

                    let detectorInput = self.carryoverShortPrefix.isEmpty
                        ? transcription
                        : "\(self.carryoverShortPrefix) \(transcription)"
                    detector.processTranscript(detectorInput, isFinal: isFinal)

                    if isFinal {
                        self.rolloverSession(
                            generation: operationGeneration,
                            owner: sessionID,
                            causedByUnexpectedError: false
                        )
                        return
                    }
                }
                if let error {
                    let nsError = error as NSError
                    let benignStop = nsError.domain == "kAFAssistantErrorDomain"
                        && (nsError.code == 203 || nsError.code == 216 || nsError.code == 1110)
                    if !benignStop {
                        print("[SpeechTranscriber] Recognition error (details omitted)")
                    }
                    self.rolloverSession(
                        generation: operationGeneration,
                        owner: sessionID,
                        causedByUnexpectedError: !benignStop
                    )
                }
            }
        }
    }

    private func teardownRecognitionTaskOnly() {
        recognitionID = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
    }

    private func stopRecognitionSession() {
        ownerSessionID = nil
        teardownRecognitionTaskOnly()
        questionDetector?.reset()
        questionDetector = nil
        completedTranscriptPrefix = ""
        latestSegmentTranscript = ""
        carryoverShortPrefix = ""
        consecutiveImmediateErrors = 0
    }

    private func archiveSegmentForRollover() {
        let segment = latestSegmentTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        latestSegmentTranscript = ""
        guard !segment.isEmpty else {
            carryoverShortPrefix = ""
            return
        }

        completedTranscriptPrefix = Self.combineTranscript(
            prefix: completedTranscriptPrefix,
            current: segment,
            maxCharacters: 600
        )

        // Preserve a trailing 1-2 word unpunctuated fragment across a 60s boundary
        if let lastChar = segment.last, lastChar == "." || lastChar == "?" || lastChar == "!" || lastChar == ";" {
            carryoverShortPrefix = ""
        } else {
            let clauses = segment.components(separatedBy: CharacterSet(charactersIn: "?!;\n"))
            let tail = (clauses.last ?? segment).trimmingCharacters(in: .whitespacesAndNewlines)
            let words = tail.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
            if words.count >= 1 && words.count <= 2 {
                carryoverShortPrefix = words.joined(separator: " ")
            } else {
                carryoverShortPrefix = ""
            }
        }
    }

    private static func combineTranscript(prefix: String, current: String, maxCharacters: Int) -> String {
        let trimmedPrefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCurrent = current.trimmingCharacters(in: .whitespacesAndNewlines)
        let joined: String
        if trimmedPrefix.isEmpty {
            joined = trimmedCurrent
        } else if trimmedCurrent.isEmpty {
            joined = trimmedPrefix
        } else {
            joined = "\(trimmedPrefix) \(trimmedCurrent)"
        }
        guard joined.count > maxCharacters else { return joined }
        let startIdx = joined.index(joined.endIndex, offsetBy: -maxCharacters)
        let tail = String(joined[startIdx...])
        if let firstSpace = tail.firstIndex(of: " ") {
            return String(tail[tail.index(after: firstSpace)...])
        }
        return tail
    }

    private func rolloverSession(
        generation operationGeneration: UInt64,
        owner sessionID: UUID,
        causedByUnexpectedError: Bool
    ) {
        guard isCurrent(operationGeneration), isRunning else { return }

        if causedByUnexpectedError,
           latestSegmentTranscript.isEmpty,
           (ProcessInfo.processInfo.systemUptime - sessionStartUptime) < 0.5 {
            consecutiveImmediateErrors += 1
            if consecutiveImmediateErrors >= 5 {
                isRunning = false
                stopRecognitionSession()
                reportFailure(
                    "On-device speech recognition stopped after repeated recognition errors.",
                    generation: operationGeneration
                )
                return
            }
        } else {
            consecutiveImmediateErrors = 0
        }

        // Seamless immediate swap on the serial queue so incoming audio buffers are never dropped
        startRecognitionSession(generation: operationGeneration, owner: sessionID, isRollover: true)
    }

    private func handleQuestionDetected(_ question: String, generation operationGeneration: UInt64, owner sessionID: UUID) {
        Task { @MainActor [weak self] in
            guard let self, self.isCurrent(operationGeneration), !AudioManager.shared.isPaused,
                  AuthManager.shared.isAuthenticated, AuthManager.shared.sessionID == sessionID else { return }
            Self.presentDetectedQuestion(question, in: AppState.shared)
        }
    }

    private func reportFailure(_ message: String, generation operationGeneration: UInt64) {
        Task { @MainActor [weak self] in
            guard let self, self.isCurrent(operationGeneration) else { return }
            let error = NSError(domain: "MyCluely.Speech", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
            if let callback = self.onFailure { callback(error) }
            else { AppState.shared.permissionMessage = message }
        }
    }

    private func beginStart() -> UInt64? {
        withLifecycleLock {
            guard !requestedRunning else { return nil }
            generation &+= 1
            requestedRunning = true
            return generation
        }
    }

    private func currentGeneration() -> UInt64? {
        withLifecycleLock { requestedRunning ? generation : nil }
    }

    private func isCurrent(_ candidate: UInt64) -> Bool {
        withLifecycleLock { requestedRunning && generation == candidate }
    }

    private func currentTranscriptClearEpoch() -> UInt64 {
        withLifecycleLock { transcriptClearEpoch }
    }

    private func isTranscriptClearEpochCurrent(_ candidate: UInt64) -> Bool {
        withLifecycleLock { transcriptClearEpoch == candidate }
    }

    private func withLifecycleLock<T>(_ operation: () -> T) -> T {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        return operation()
    }
}

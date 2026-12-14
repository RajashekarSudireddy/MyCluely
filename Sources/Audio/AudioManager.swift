import Foundation
import AVFoundation
import CoreMedia

public final class AudioManager: SystemAudioCaptureDelegate, MicrophoneCaptureDelegate, @unchecked Sendable {
    public static let shared = AudioManager()

    private static let defaultMicStallThreshold: TimeInterval = 0.18
    private static let levelHoldDuration: TimeInterval = 0.05
    private static let levelDecayWindow: Float = 0.25
    private static let maxBufferedSystemFrames = 4800 // 300ms @ 16kHz
    private static let uiMeterMinPublishInterval: TimeInterval = 0.045 // ~22 Hz max MainActor updates
    private static let uiMeterMinDelta: Float = 0.015

    private struct FloatRingBuffer {
        private var storage: [Float]
        private var head = 0
        private(set) var availableCount = 0
        let capacity: Int

        init(capacity: Int) {
            self.capacity = max(1, capacity)
            self.storage = Array(repeating: 0.0, count: max(1, capacity))
        }

        mutating func push(_ samples: UnsafePointer<Float>, count: Int) {
            guard count > 0 else { return }
            let startOffset = count > capacity ? (count - capacity) : 0
            for i in startOffset..<count {
                let sample = samples[i].isFinite ? samples[i] : 0.0
                if availableCount == capacity {
                    storage[head] = sample
                    head = (head + 1) % capacity
                } else {
                    let writeIndex = (head + availableCount) % capacity
                    storage[writeIndex] = sample
                    availableCount += 1
                }
            }
        }

        mutating func pop(into destination: UnsafeMutablePointer<Float>, maxCount: Int) -> Int {
            let popCount = min(maxCount, availableCount)
            guard popCount > 0 else { return 0 }
            for i in 0..<popCount {
                destination[i] = storage[(head + i) % capacity]
            }
            head = (head + popCount) % capacity
            availableCount -= popCount
            if availableCount == 0 {
                head = 0
            }
            return popCount
        }

        mutating func removeAll() {
            head = 0
            availableCount = 0
        }
    }

    private let systemCapture: SystemAudioCapturing
    private let micCapture: MicrophoneCapturing
    private let updatesSharedAppState: Bool
    private let micStallThreshold: TimeInterval
    private let systemConverter = AudioBufferConverter()
    private let microphoneConverter = AudioBufferConverter()
    private let outputFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16000,
        channels: 1,
        interleaved: false
    )!
    private let mixerQueue = DispatchQueue(label: "com.mycluely.audiomanager.mixer", qos: .userInteractive)

    private let lock = NSLock()
    private var _isPaused = true
    private var captureGeneration: UInt64 = 0
    private var isCapturing = false
    private var activeSource: AudioSourceType = .microphone
    private var systemFIFO = FloatRingBuffer(capacity: AudioManager.maxBufferedSystemFrames)
    private var lastMicDeliveryUptime: TimeInterval = 0
    private var firstBufferedSystemUptime: TimeInterval = 0
    private var micCurrentlyStalled = false
    private var micRawLevel: Float = 0
    private var micLevelUptime: TimeInterval = 0
    private var systemRawLevel: Float = 0
    private var systemLevelUptime: TimeInterval = 0
    private var drainCheckScheduled = false
    private var decayTickScheduled = false
    private var lastPublishedAppStateLevel: Float = -1
    private var lastPublishedAppStateUptime: TimeInterval = 0
    private var _onAudioBuffer: ((AVAudioPCMBuffer) -> Void)?
    private var _onCaptureFailure: ((Error) -> Void)?
    private var _onAudioLevelChange: ((Float) -> Void)?

    public var isPaused: Bool {
        get { withLock { _isPaused } }
        set {
            let levelCallback: ((Float) -> Void)? = withLock {
                let wasPaused = _isPaused
                _isPaused = newValue
                if newValue {
                    resetStreamStateLocked(now: ProcessInfo.processInfo.systemUptime)
                    return wasPaused ? nil : _onAudioLevelChange
                } else if wasPaused {
                    lastMicDeliveryUptime = ProcessInfo.processInfo.systemUptime
                }
                return nil
            }
            if let levelCallback {
                levelCallback(0)
            }
            if newValue {
                publishZeroAudioLevelIfInactiveOrPaused()
            }
        }
    }

    public var currentAudioLevel: Float {
        withLock {
            guard isCapturing && !_isPaused else { return 0.0 }
            return currentEffectiveLevelLocked(now: ProcessInfo.processInfo.systemUptime)
        }
    }

    public var onAudioBuffer: ((AVAudioPCMBuffer) -> Void)? {
        get { withLock { _onAudioBuffer } }
        set { withLock { _onAudioBuffer = newValue } }
    }

    public var onCaptureFailure: ((Error) -> Void)? {
        get { withLock { _onCaptureFailure } }
        set { withLock { _onCaptureFailure = newValue } }
    }

    public var onAudioLevelChange: ((Float) -> Void)? {
        get { withLock { _onAudioLevelChange } }
        set { withLock { _onAudioLevelChange = newValue } }
    }

    public convenience init() {
        self.init(
            systemCapture: SystemAudioCapture(),
            micCapture: MicrophoneCapture(),
            updatesSharedAppState: true,
            micStallThreshold: Self.defaultMicStallThreshold
        )
    }

    public init(
        systemCapture: SystemAudioCapturing,
        micCapture: MicrophoneCapturing,
        updatesSharedAppState: Bool = true,
        micStallThreshold: TimeInterval = 0.18
    ) {
        self.systemCapture = systemCapture
        self.micCapture = micCapture
        self.updatesSharedAppState = updatesSharedAppState
        self.micStallThreshold = max(0.02, micStallThreshold)
        systemCapture.delegate = self
        micCapture.delegate = self
    }

    public func start(source: AudioSourceType) async throws {
        await stop()
        systemConverter.reset()
        microphoneConverter.reset()

        let (generation, levelCallback) = withLock { () -> (UInt64, ((Float) -> Void)?) in
            captureGeneration &+= 1
            isCapturing = true
            activeSource = source
            resetStreamStateLocked(now: ProcessInfo.processInfo.systemUptime)
            return (captureGeneration, _onAudioLevelChange)
        }
        levelCallback?(0)
        publishAudioLevelToAppState(expectedGeneration: generation)

        do {
            switch source {
            case .systemAudio:
                try await systemCapture.start()
            case .microphone:
                try micCapture.start()
            case .both:
                try await systemCapture.start()
                guard isCurrentCapture(generation, requireUnpaused: false) else {
                    throw CancellationError()
                }
                try micCapture.start()
                withLock {
                    if captureGeneration == generation {
                        lastMicDeliveryUptime = ProcessInfo.processInfo.systemUptime
                    }
                }
            }
            guard isCurrentCapture(generation, requireUnpaused: false) else {
                throw CancellationError()
            }
        } catch {
            // In particular, a failed microphone must not leave system capture active.
            await stop()
            throw error
        }
    }

    public func stop() async {
        let levelCallback = withLock { () -> ((Float) -> Void)? in
            captureGeneration &+= 1
            isCapturing = false
            resetStreamStateLocked(now: ProcessInfo.processInfo.systemUptime)
            return _onAudioLevelChange
        }
        levelCallback?(0)
        publishZeroAudioLevelIfInactiveOrPaused()
        await systemCapture.stop()
        micCapture.stop()
    }

    public func didCaptureAudioSample(_ sampleBuffer: CMSampleBuffer) {
        guard let (generation, source) = forwardingContext(),
              source != .microphone,
              let (sysPCM, level) = systemConverter.convert(sampleBuffer: sampleBuffer) else {
            return
        }

        let now = ProcessInfo.processInfo.systemUptime

        switch source {
        case .microphone:
            return

        case .systemAudio:
            let outcome = withLock {
                () -> (bufferCallback: ((AVAudioPCMBuffer) -> Void)?, levelCallback: ((Float) -> Void)?, effectiveLevel: Float, scheduleDecay: Bool)? in
                guard captureGeneration == generation, isCapturing, !_isPaused, activeSource == .systemAudio else {
                    return nil
                }
                systemRawLevel = level
                systemLevelUptime = now
                let effective = currentEffectiveLevelLocked(now: now)
                let shouldScheduleDecay = (systemRawLevel > 0) && !decayTickScheduled
                if shouldScheduleDecay {
                    decayTickScheduled = true
                }
                return (_onAudioBuffer, _onAudioLevelChange, effective, shouldScheduleDecay)
            }
            guard let outcome else { return }
            outcome.levelCallback?(outcome.effectiveLevel)
            publishAudioLevelToAppState(expectedGeneration: generation)
            if outcome.scheduleDecay {
                scheduleDecayTick(generation: generation)
            }
            outcome.bufferCallback?(sysPCM)

        case .both:
            guard let sysSamples = sysPCM.floatChannelData?[0] else { return }
            let sysFrameCount = Int(sysPCM.frameLength)
            guard sysFrameCount > 0 else { return }

            var drainedBuffer: AVAudioPCMBuffer?
            let outcome = withLock {
                () -> (bufferCallback: ((AVAudioPCMBuffer) -> Void)?, levelCallback: ((Float) -> Void)?, effectiveLevel: Float, scheduleDrain: Bool, scheduleDecay: Bool)? in
                guard captureGeneration == generation, isCapturing, !_isPaused, activeSource == .both else {
                    return nil
                }
                systemRawLevel = level
                systemLevelUptime = now
                if systemFIFO.availableCount == 0 {
                    firstBufferedSystemUptime = now
                }
                systemFIFO.push(sysSamples, count: sysFrameCount)

                var shouldScheduleDrain = false
                if micCurrentlyStalled && (now - lastMicDeliveryUptime) >= micStallThreshold {
                    drainedBuffer = makeDrainedSystemBufferLocked()
                    firstBufferedSystemUptime = 0
                } else if !drainCheckScheduled {
                    drainCheckScheduled = true
                    shouldScheduleDrain = true
                }

                let effective = currentEffectiveLevelLocked(now: now)
                let shouldScheduleDecay = (micRawLevel > 0 || systemRawLevel > 0) && !decayTickScheduled
                if shouldScheduleDecay {
                    decayTickScheduled = true
                }
                return (_onAudioBuffer, _onAudioLevelChange, effective, shouldScheduleDrain, shouldScheduleDecay)
            }
            guard let outcome else { return }
            outcome.levelCallback?(outcome.effectiveLevel)
            publishAudioLevelToAppState(expectedGeneration: generation)
            if outcome.scheduleDrain {
                scheduleSystemDrainCheck(generation: generation, delay: micStallThreshold + 0.005)
            }
            if outcome.scheduleDecay {
                scheduleDecayTick(generation: generation)
            }
            if let drainedBuffer {
                outcome.bufferCallback?(drainedBuffer)
            }
        }
    }

    public func systemAudioCaptureDidFail(with error: Error) {
        reportFailure(error)
    }

    public func didCaptureMicrophonePCM(_ buffer: AVAudioPCMBuffer) {
        guard let (generation, source) = forwardingContext(),
              source != .systemAudio,
              let (micPCM, level) = microphoneConverter.convertPCM(inputPCM: buffer) else {
            return
        }

        let now = ProcessInfo.processInfo.systemUptime

        switch source {
        case .systemAudio:
            return

        case .microphone:
            let outcome = withLock {
                () -> (bufferCallback: ((AVAudioPCMBuffer) -> Void)?, levelCallback: ((Float) -> Void)?, effectiveLevel: Float, scheduleDecay: Bool)? in
                guard captureGeneration == generation, isCapturing, !_isPaused, activeSource == .microphone else {
                    return nil
                }
                micRawLevel = level
                micLevelUptime = now
                let effective = currentEffectiveLevelLocked(now: now)
                let shouldScheduleDecay = (micRawLevel > 0) && !decayTickScheduled
                if shouldScheduleDecay {
                    decayTickScheduled = true
                }
                return (_onAudioBuffer, _onAudioLevelChange, effective, shouldScheduleDecay)
            }
            guard let outcome else { return }
            outcome.levelCallback?(outcome.effectiveLevel)
            publishAudioLevelToAppState(expectedGeneration: generation)
            if outcome.scheduleDecay {
                scheduleDecayTick(generation: generation)
            }
            outcome.bufferCallback?(micPCM)

        case .both:
            let frameCount = Int(micPCM.frameLength)
            guard frameCount > 0,
                  let micSamples = micPCM.floatChannelData?[0],
                  let mixedPCM = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: micPCM.frameLength),
                  let dstSamples = mixedPCM.floatChannelData?[0] else {
                return
            }
            mixedPCM.frameLength = micPCM.frameLength

            let outcome = withLock {
                () -> (poppedCount: Int, bufferCallback: ((AVAudioPCMBuffer) -> Void)?, levelCallback: ((Float) -> Void)?, effectiveLevel: Float, scheduleDecay: Bool)? in
                guard captureGeneration == generation, isCapturing, !_isPaused, activeSource == .both else {
                    return nil
                }
                lastMicDeliveryUptime = now
                micCurrentlyStalled = false
                micRawLevel = level
                micLevelUptime = now
                let popped = systemFIFO.pop(into: dstSamples, maxCount: frameCount)
                firstBufferedSystemUptime = systemFIFO.availableCount > 0 ? now : 0
                let effective = currentEffectiveLevelLocked(now: now)
                let shouldScheduleDecay = (micRawLevel > 0 || systemRawLevel > 0) && !decayTickScheduled
                if shouldScheduleDecay {
                    decayTickScheduled = true
                }
                return (popped, _onAudioBuffer, _onAudioLevelChange, effective, shouldScheduleDecay)
            }
            guard let outcome else { return }

            for i in 0..<outcome.poppedCount {
                let sum = micSamples[i] + dstSamples[i]
                dstSamples[i] = min(1.0, max(-1.0, sum))
            }
            for i in outcome.poppedCount..<frameCount {
                dstSamples[i] = min(1.0, max(-1.0, micSamples[i]))
            }

            outcome.levelCallback?(outcome.effectiveLevel)
            publishAudioLevelToAppState(expectedGeneration: generation)
            if outcome.scheduleDecay {
                scheduleDecayTick(generation: generation)
            }
            outcome.bufferCallback?(mixedPCM)
        }
    }

    public func microphoneCaptureDidFail(with error: Error) {
        reportFailure(error)
    }

    private func scheduleSystemDrainCheck(generation: UInt64, delay: TimeInterval) {
        mixerQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            var drainedBuffer: AVAudioPCMBuffer?
            var nextDelay: TimeInterval?

            let callback = self.withLock { () -> ((AVAudioPCMBuffer) -> Void)? in
                self.drainCheckScheduled = false
                guard self.captureGeneration == generation,
                      self.isCapturing,
                      !self._isPaused,
                      self.activeSource == .both else {
                    return nil
                }
                guard self.systemFIFO.availableCount > 0 else {
                    return nil
                }
                let now = ProcessInfo.processInfo.systemUptime
                let referenceUptime = max(self.lastMicDeliveryUptime, self.firstBufferedSystemUptime)
                let elapsed = now - referenceUptime
                if elapsed >= self.micStallThreshold {
                    self.micCurrentlyStalled = true
                    self.firstBufferedSystemUptime = 0
                    drainedBuffer = self.makeDrainedSystemBufferLocked()
                    return self._onAudioBuffer
                } else {
                    self.drainCheckScheduled = true
                    nextDelay = max(0.015, self.micStallThreshold - elapsed + 0.005)
                    return nil
                }
            }

            if let nextDelay {
                self.scheduleSystemDrainCheck(generation: generation, delay: nextDelay)
            }
            if let drainedBuffer {
                callback?(drainedBuffer)
            }
        }
    }

    private func scheduleDecayTick(generation: UInt64) {
        mixerQueue.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            let outcome = self.withLock {
                () -> (levelCallback: ((Float) -> Void)?, level: Float, continueDecay: Bool)? in
                self.decayTickScheduled = false
                guard self.captureGeneration == generation, self.isCapturing, !self._isPaused else {
                    return nil
                }
                let now = ProcessInfo.processInfo.systemUptime
                let effective = self.currentEffectiveLevelLocked(now: now)
                let stillActive = (self.micRawLevel > 0 || self.systemRawLevel > 0)
                if stillActive {
                    self.decayTickScheduled = true
                }
                return (self._onAudioLevelChange, effective, stillActive)
            }
            guard let outcome else { return }
            outcome.levelCallback?(outcome.level)
            self.publishAudioLevelToAppState(expectedGeneration: generation)
            if outcome.continueDecay {
                self.scheduleDecayTick(generation: generation)
            }
        }
    }

    private func makeDrainedSystemBufferLocked() -> AVAudioPCMBuffer? {
        let count = systemFIFO.availableCount
        guard count > 0,
              let pcm = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(count)),
              let dst = pcm.floatChannelData?[0] else {
            return nil
        }
        let popped = systemFIFO.pop(into: dst, maxCount: count)
        guard popped > 0 else { return nil }
        pcm.frameLength = AVAudioFrameCount(popped)
        for i in 0..<popped {
            dst[i] = min(1.0, max(-1.0, dst[i]))
        }
        return pcm
    }

    private func currentEffectiveLevelLocked(now: TimeInterval) -> Float {
        let mic = decayedStreamLevel(raw: &micRawLevel, timestamp: micLevelUptime, now: now)
        let sys = decayedStreamLevel(raw: &systemRawLevel, timestamp: systemLevelUptime, now: now)
        switch activeSource {
        case .microphone:
            return mic
        case .systemAudio:
            return sys
        case .both:
            return max(mic, sys)
        }
    }

    private func decayedStreamLevel(raw: inout Float, timestamp: TimeInterval, now: TimeInterval) -> Float {
        guard raw > 0 else {
            raw = 0
            return 0
        }
        let age = max(0, now - timestamp)
        if age <= Self.levelHoldDuration {
            return min(1.0, raw)
        }
        let silenceElapsed = Float(age - Self.levelHoldDuration)
        let decayed = raw * powf(0.05, silenceElapsed / Self.levelDecayWindow)
        if decayed < 0.01 {
            raw = 0
            return 0
        }
        return min(1.0, decayed)
    }

    private func resetStreamStateLocked(now: TimeInterval) {
        systemFIFO.removeAll()
        lastMicDeliveryUptime = now
        firstBufferedSystemUptime = 0
        micCurrentlyStalled = false
        micRawLevel = 0
        micLevelUptime = 0
        systemRawLevel = 0
        systemLevelUptime = 0
        drainCheckScheduled = false
        decayTickScheduled = false
        lastPublishedAppStateLevel = -1
        lastPublishedAppStateUptime = 0
    }

    private func publishAudioLevelToAppState(expectedGeneration: UInt64) {
        guard updatesSharedAppState else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let shouldDispatch: Bool = withLock {
            guard captureGeneration == expectedGeneration, isCapturing, !_isPaused else { return false }
            let level = currentEffectiveLevelLocked(now: now)
            let elapsed = now - lastPublishedAppStateUptime
            let isZeroTransition = (level == 0 && lastPublishedAppStateLevel > 0) || (level > 0 && lastPublishedAppStateLevel <= 0)
            guard isZeroTransition
                || (elapsed >= Self.uiMeterMinPublishInterval && abs(level - lastPublishedAppStateLevel) >= Self.uiMeterMinDelta) else {
                return false
            }
            lastPublishedAppStateLevel = level
            lastPublishedAppStateUptime = now
            return true
        }
        guard shouldDispatch else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let level = self.activeAudioLevelForGeneration(expectedGeneration) {
                AppState.shared.audioLevel = level
            }
        }
    }

    private func publishZeroAudioLevelIfInactiveOrPaused() {
        guard updatesSharedAppState else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let isInactiveOrPaused = self.withLock { !self.isCapturing || self._isPaused }
            if isInactiveOrPaused {
                AppState.shared.audioLevel = 0
            }
        }
    }

    private func activeAudioLevelForGeneration(_ expectedGeneration: UInt64) -> Float? {
        withLock {
            guard captureGeneration == expectedGeneration, isCapturing, !_isPaused else {
                return nil
            }
            return currentEffectiveLevelLocked(now: ProcessInfo.processInfo.systemUptime)
        }
    }

    private func reportFailure(_ error: Error) {
        let (failureCallback, levelCallback) = withLock {
            () -> (((Error) -> Void)?, ((Float) -> Void)?) in
            guard isCapturing else { return (nil, nil) }
            captureGeneration &+= 1
            isCapturing = false
            resetStreamStateLocked(now: ProcessInfo.processInfo.systemUptime)
            return (_onCaptureFailure, _onAudioLevelChange)
        }
        levelCallback?(0)
        publishZeroAudioLevelIfInactiveOrPaused()
        failureCallback?(error)
    }

    private func forwardingContext() -> (generation: UInt64, source: AudioSourceType)? {
        withLock {
            isCapturing && !_isPaused ? (captureGeneration, activeSource) : nil
        }
    }

    private func isCurrentCapture(_ generation: UInt64, requireUnpaused: Bool = true) -> Bool {
        withLock {
            captureGeneration == generation && isCapturing && (!requireUnpaused || !_isPaused)
        }
    }

    private func withLock<T>(_ operation: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return operation()
    }
}

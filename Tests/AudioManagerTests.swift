import Foundation
import AVFoundation
import CoreMedia
import ScreenCaptureKit
import Darwin

private final class FakeSystemAudioCapture: SystemAudioCapturing {
    weak var delegate: SystemAudioCaptureDelegate?
    var startCount = 0
    var stopCount = 0
    var errorOnStart: Error?

    func start() async throws {
        if let errorOnStart {
            throw errorOnStart
        }
        startCount += 1
    }

    func stop() async {
        stopCount += 1
    }
}

private final class FakeMicrophoneCapture: MicrophoneCapturing {
    weak var delegate: MicrophoneCaptureDelegate?
    var startCount = 0
    var stopCount = 0
    var errorOnStart: Error?

    func start() throws {
        if let errorOnStart {
            throw errorOnStart
        }
        startCount += 1
    }

    func stop() {
        stopCount += 1
    }
}

private final class BufferRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var frames = 0
    private var samples: [Float] = []

    func record(_ pcm: AVAudioPCMBuffer) {
        guard let ptr = pcm.floatChannelData?[0] else { return }
        let count = Int(pcm.frameLength)
        lock.lock()
        frames += count
        for i in 0..<count {
            samples.append(ptr[i])
        }
        lock.unlock()
    }

    func resetSamples() {
        lock.lock()
        samples.removeAll()
        lock.unlock()
    }

    func snapshot() -> (frames: Int, samples: [Float]) {
        lock.lock()
        defer { lock.unlock() }
        return (frames, samples)
    }
}

private final class InMemoryTestCredentials: CredentialStore, @unchecked Sendable {
    private var data: [String: Data] = [:]
    func read(_ key: String) throws -> Data? { data[key] }
    func write(_ key: String, data value: Data) throws { data[key] = value }
    func remove(_ key: String) throws { data.removeValue(forKey: key) }
}

@main
struct AudioManagerTestsRunner {
    static func check(_ condition: Bool, _ message: String) {
        guard condition else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    @MainActor
    static func main() async {
        print("🧪 Running AudioManager & Speech Integration Offline Test Suite...")

        await testBothModeMixesAtOneXRateAndClamps()
        await testBothModeDrainsSystemAudioWhenMicStalls()
        await testMicrophoneAudioLevelDropsOnSilence()
        await testBothModeAudioLevelDecaysWhenSystemGoesQuiet()
        await testStartFailureRollsBackSystemCaptureAndNormalizesPermissionError()
        testLocalSTTArchivesActiveQAToHistoryAndLocaleFallback()

        print("✅ All AudioManager & Speech offline tests passed successfully!")
    }

    private static func makeMono16kPCM(frameCount: Int, constantSample: Float) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16000,
            channels: 1,
            interleaved: false
        )!
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)),
              let samples = buffer.floatChannelData?[0] else {
            check(false, "Allocate synthetic 16kHz PCM buffer")
            fatalError()
        }
        buffer.frameLength = AVAudioFrameCount(frameCount)
        for i in 0..<frameCount {
            samples[i] = constantSample
        }
        return buffer
    }

    private static func makeMono16kCMSampleBuffer(frameCount: Int, constantSample: Float) -> CMSampleBuffer {
        let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16000,
            channels: 1,
            interleaved: false
        )!
        let byteCount = frameCount * MemoryLayout<Float>.size
        var blockBuffer: CMBlockBuffer?
        let createStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &blockBuffer
        )
        check(createStatus == kCMBlockBufferNoErr && blockBuffer != nil, "Allocate test CMBlockBuffer")

        var dataPointer: UnsafeMutablePointer<CChar>?
        var lengthAtOffset = 0
        var totalLength = 0
        let ptrStatus = CMBlockBufferGetDataPointer(
            blockBuffer!,
            atOffset: 0,
            lengthAtOffsetOut: &lengthAtOffset,
            totalLengthOut: &totalLength,
            dataPointerOut: &dataPointer
        )
        check(ptrStatus == kCMBlockBufferNoErr && dataPointer != nil, "Access CMBlockBuffer data pointer")
        dataPointer!.withMemoryRebound(to: Float.self, capacity: frameCount) { floatPtr in
            for i in 0..<frameCount {
                floatPtr[i] = constantSample
            }
        }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 16000),
            presentationTimeStamp: .zero,
            decodeTimeStamp: .invalid
        )
        var sampleSize = MemoryLayout<Float>.size
        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: format.formatDescription,
            sampleCount: frameCount,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        check(sbStatus == noErr && sampleBuffer != nil, "Create test CMSampleBuffer")
        return sampleBuffer!
    }

    @MainActor
    private static func testBothModeMixesAtOneXRateAndClamps() async {
        let sysCapture = FakeSystemAudioCapture()
        let micCapture = FakeMicrophoneCapture()
        let manager = AudioManager(
            systemCapture: sysCapture,
            micCapture: micCapture,
            updatesSharedAppState: false
        )

        let recorder = BufferRecorder()
        manager.onAudioBuffer = { pcm in
            recorder.record(pcm)
        }

        do {
            try await manager.start(source: .both)
        } catch {
            check(false, "Start offline .both capture: \(error)")
        }
        manager.isPaused = false

        // 1. Positive clamping: 0.6 + 0.7 -> 1.0 across 16,000 frames (1.0 second @ 16kHz)
        let chunks = 50
        let framesPerChunk = 320 // 20ms @ 16kHz
        for _ in 0..<chunks {
            let sysSample = makeMono16kCMSampleBuffer(frameCount: framesPerChunk, constantSample: 0.6)
            let micPCM = makeMono16kPCM(frameCount: framesPerChunk, constantSample: 0.7)
            manager.didCaptureAudioSample(sysSample)
            manager.didCaptureMicrophonePCM(micPCM)
        }

        let firstSnap = recorder.snapshot()
        check(
            firstSnap.frames == chunks * framesPerChunk,
            "Expected strictly 1.0x output (\(chunks * framesPerChunk) frames), got \(firstSnap.frames)"
        )
        check(
            firstSnap.samples.allSatisfy { abs($0 - 1.0) < 1e-5 },
            "Positive overflow must clamp mixed sum (0.6 + 0.7) to 1.0"
        )

        // 2. Linear sum & negative clamping
        recorder.resetSamples()

        manager.didCaptureAudioSample(makeMono16kCMSampleBuffer(frameCount: 160, constantSample: 0.25))
        manager.didCaptureMicrophonePCM(makeMono16kPCM(frameCount: 160, constantSample: -0.10))
        manager.didCaptureAudioSample(makeMono16kCMSampleBuffer(frameCount: 160, constantSample: -0.75))
        manager.didCaptureMicrophonePCM(makeMono16kPCM(frameCount: 160, constantSample: -0.60))

        let secondSnap = recorder.snapshot()
        let linearSlice = Array(secondSnap.samples.prefix(160))
        let negClampedSlice = Array(secondSnap.samples.suffix(160))

        check(
            linearSlice.count == 160 && linearSlice.allSatisfy { abs($0 - 0.15) < 1e-5 },
            "In-range mixed samples must equal mic + sys (0.15)"
        )
        check(
            negClampedSlice.count == 160 && negClampedSlice.allSatisfy { abs($0 - (-1.0)) < 1e-5 },
            "Negative overflow must clamp mixed sum (-0.75 + -0.60) to -1.0"
        )

        await manager.stop()
    }

    @MainActor
    private static func testBothModeDrainsSystemAudioWhenMicStalls() async {
        let sysCapture = FakeSystemAudioCapture()
        let micCapture = FakeMicrophoneCapture()
        let manager = AudioManager(
            systemCapture: sysCapture,
            micCapture: micCapture,
            updatesSharedAppState: false,
            micStallThreshold: 0.06
        )

        let recorder = BufferRecorder()
        manager.onAudioBuffer = { pcm in
            recorder.record(pcm)
        }

        try? await manager.start(source: .both)
        manager.isPaused = false

        // Deliver system audio without any mic callbacks
        manager.didCaptureAudioSample(makeMono16kCMSampleBuffer(frameCount: 320, constantSample: 0.42))

        // Wait ~95ms so the ~60ms mic-stall drain triggers
        try? await Task.sleep(nanoseconds: 95_000_000)

        let snap = recorder.snapshot()
        let firstSample = snap.samples.first ?? 0.0

        check(snap.frames == 320, "Stalled mic in .both mode must drain 320 system frames after ~60ms, got \(snap.frames)")
        check(abs(firstSample - 0.42) < 1e-5, "Drained system sample value must match 0.42, got \(firstSample)")

        await manager.stop()
    }

    @MainActor
    private static func testMicrophoneAudioLevelDropsOnSilence() async {
        let sysCapture = FakeSystemAudioCapture()
        let micCapture = FakeMicrophoneCapture()
        let manager = AudioManager(
            systemCapture: sysCapture,
            micCapture: micCapture,
            updatesSharedAppState: false
        )

        try? await manager.start(source: .microphone)
        manager.isPaused = false

        manager.didCaptureMicrophonePCM(makeMono16kPCM(frameCount: 320, constantSample: 0.4))
        check(manager.currentAudioLevel > 0.5, "Active mic buffer must raise audioLevel above 0.5")

        // Subsequent silent mic buffer must drop audioLevel back to 0 (no peak ratcheting!)
        manager.didCaptureMicrophonePCM(makeMono16kPCM(frameCount: 320, constantSample: 0.0))
        check(manager.currentAudioLevel == 0.0, "Silent mic buffer must drop audioLevel to 0.0, got \(manager.currentAudioLevel)")

        await manager.stop()
    }

    @MainActor
    private static func testBothModeAudioLevelDecaysWhenSystemGoesQuiet() async {
        let sysCapture = FakeSystemAudioCapture()
        let micCapture = FakeMicrophoneCapture()
        let manager = AudioManager(
            systemCapture: sysCapture,
            micCapture: micCapture,
            updatesSharedAppState: false
        )

        try? await manager.start(source: .both)
        manager.isPaused = false

        // System loud, mic silent -> level reflects max(mic, sys)
        manager.didCaptureAudioSample(makeMono16kCMSampleBuffer(frameCount: 320, constantSample: 0.5))
        manager.didCaptureMicrophonePCM(makeMono16kPCM(frameCount: 320, constantSample: 0.0))
        let peakLevel = manager.currentAudioLevel
        check(peakLevel > 0.8, "Expected .both peak level from loud system stream, got \(peakLevel)")

        // System stops emitting buffers completely while mic emits silence -> level must decay smoothly to 0
        try? await Task.sleep(nanoseconds: 140_000_000)
        manager.didCaptureMicrophonePCM(makeMono16kPCM(frameCount: 320, constantSample: 0.0))
        let midDecayLevel = manager.currentAudioLevel
        check(
            midDecayLevel < peakLevel && midDecayLevel > 0.0,
            "Expected intermediate smooth decay in .both mode, got \(midDecayLevel)"
        )

        try? await Task.sleep(nanoseconds: 380_000_000)
        manager.didCaptureMicrophonePCM(makeMono16kPCM(frameCount: 320, constantSample: 0.0))
        check(
            manager.currentAudioLevel == 0.0,
            "Expected .both audioLevel to decay all the way to 0.0 on silence, got \(manager.currentAudioLevel)"
        )

        // Pause & stop immediately reset level
        manager.didCaptureMicrophonePCM(makeMono16kPCM(frameCount: 320, constantSample: 0.4))
        check(manager.currentAudioLevel > 0.5, "Level rises again on active input")
        manager.isPaused = true
        check(manager.currentAudioLevel == 0.0, "Pausing must reset currentAudioLevel to 0.0")

        await manager.stop()
    }

    @MainActor
    private static func testStartFailureRollsBackSystemCaptureAndNormalizesPermissionError() async {
        let sysCapture = FakeSystemAudioCapture()
        let micCapture = FakeMicrophoneCapture()
        micCapture.errorOnStart = MicrophoneCaptureError.invalidInputFormat

        let manager = AudioManager(
            systemCapture: sysCapture,
            micCapture: micCapture,
            updatesSharedAppState: false
        )

        var threwError = false
        do {
            try await manager.start(source: .both)
        } catch {
            threwError = true
        }
        check(threwError, "Failed mic start in .both must throw")
        check(sysCapture.startCount == 1 && sysCapture.stopCount >= 1, "Failed mic start must stop already-started system capture")

        // Verify ScreenCaptureKit -3801 permission error normalization
        let rawDenied = NSError(domain: SCStreamErrorDomain, code: -3801, userInfo: nil)
        let normalized = SystemAudioCapture.normalizeError(rawDenied)
        check(
            normalized.localizedDescription == "Allow Screen & System Audio Recording in System Settings to capture system audio.",
            "SCStream -3801 error must normalize to actionable System Settings message, got: \(normalized.localizedDescription)"
        )
    }

    @MainActor
    private static func testLocalSTTArchivesActiveQAToHistoryAndLocaleFallback() {
        let suiteName = "com.mycluely.audiomanager-tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let storage = AuthStorage(defaults: defaults, credentials: InMemoryTestCredentials())
        let auth = AuthManager(storage: storage, updatesAppState: false)
        let state = AppState(authManager: auth, defaults: defaults)
        state.autoAnswer = false

        // Simulate completed first Local STT answer
        var first = QAItem(question: "What is OAuth 2.0?", answer: "An authorization framework.", status: .completed)
        first.isExpanded = true
        state.activeQA = first

        // Detecting a second Local STT question must archive the first into history!
        SpeechTranscriber.presentDetectedQuestion("Explain PKCE in OAuth 2.0?", in: state)

        check(state.history.count == 1, "Previous activeQA must be archived to history (count=\(state.history.count))")
        check(state.history.first?.question == "What is OAuth 2.0?", "Archived history item must preserve first question")
        check(state.history.first?.answer == "An authorization framework.", "Archived history item must preserve completed answer")
        check(state.activeQA?.question == "Explain PKCE in OAuth 2.0?", "New question must become activeQA")

        // Verify unsupported locale safely falls back without crashing
        let fallbackRecognizer = SpeechTranscriber.selectSpeechRecognizer(
            primaryLocale: Locale(identifier: "zz-ZZ"),
            fallbackLocale: Locale(identifier: "en-US")
        )
        if let fallbackRecognizer {
            check(
                fallbackRecognizer.locale.identifier.hasPrefix("en"),
                "Unsupported locale should fall back to English recognizer, got \(fallbackRecognizer.locale.identifier)"
            )
        }
    }
}

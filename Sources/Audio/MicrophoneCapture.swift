import Foundation
import AVFoundation

public protocol MicrophoneCaptureDelegate: AnyObject {
    func didCaptureMicrophonePCM(_ buffer: AVAudioPCMBuffer)
    func microphoneCaptureDidFail(with error: Error)
}

public protocol MicrophoneCapturing: AnyObject {
    var delegate: MicrophoneCaptureDelegate? { get set }
    func start() throws
    func stop()
}

public enum MicrophoneCaptureError: LocalizedError, Equatable {
    case invalidInputFormat
    case routeChangeFailed

    public var errorDescription: String? {
        switch self {
        case .invalidInputFormat:
            return "No active microphone input is available. Check your audio input device in System Settings."
        case .routeChangeFailed:
            return "Microphone audio device disconnected or changed and could not restart."
        }
    }
}

public final class MicrophoneCapture: MicrophoneCapturing, @unchecked Sendable {
    public weak var delegate: MicrophoneCaptureDelegate?
    private var audioEngine: AVAudioEngine?
    private var configChangeObserver: NSObjectProtocol?
    private let lock = NSLock()
    private let routeChangeQueue = DispatchQueue(label: "com.mycluely.microphone.routechange")
    private var generation: UInt64 = 0
    private var running = false
    private var starting = false

    public var isRunning: Bool { withLock { running } }

    public init() {}

    deinit {
        stop()
    }

    public static func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    public func start() throws {
        guard let operationGeneration = beginStart() else { return }
        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let hwFormat = inputNode.inputFormat(forBus: 0)
        let inputFormat = inputNode.outputFormat(forBus: 0)
        var tapInstalled = false
        var observer: NSObjectProtocol?
        do {
            guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0,
                  inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
                throw MicrophoneCaptureError.invalidInputFormat
            }
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self, weak engine] buffer, _ in
                guard let self, let engine else { return }
                self.deliver(buffer, from: engine, generation: operationGeneration)
            }
            tapInstalled = true

            let token = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange,
                object: engine,
                queue: nil
            ) { [weak self, weak engine] _ in
                guard let self, let engine else { return }
                self.routeChangeQueue.async { [weak self, weak engine] in
                    guard let self, let engine else { return }
                    self.handleConfigurationChange(for: engine, generation: operationGeneration)
                }
            }
            observer = token

            try engine.start()
            guard markRunning(engine, observer: token, generation: operationGeneration) else {
                throw CancellationError()
            }
        } catch {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
            if tapInstalled { inputNode.removeTap(onBus: 0) }
            engine.stop()
            finishFailedStart(operationGeneration)
            throw error
        }
    }

    public func stop() {
        let (engine, observer) = withLock { () -> (AVAudioEngine?, NSObjectProtocol?) in
            generation &+= 1
            running = false
            starting = false
            let currentEngine = audioEngine
            let currentObserver = configChangeObserver
            audioEngine = nil
            configChangeObserver = nil
            return (currentEngine, currentObserver)
        }
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
    }

    private func handleConfigurationChange(for engine: AVAudioEngine, generation candidate: UInt64) {
        let isActive = withLock {
            running && generation == candidate && audioEngine === engine
        }
        guard isActive else { return }

        var tapInstalled = false
        do {
            engine.stop()
            let inputNode = engine.inputNode
            inputNode.removeTap(onBus: 0)

            let hwFormat = inputNode.inputFormat(forBus: 0)
            let newFormat = inputNode.outputFormat(forBus: 0)
            guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0,
                  newFormat.sampleRate > 0, newFormat.channelCount > 0 else {
                throw MicrophoneCaptureError.invalidInputFormat
            }

            inputNode.installTap(onBus: 0, bufferSize: 1024, format: newFormat) { [weak self, weak engine] buffer, _ in
                guard let self, let engine else { return }
                self.deliver(buffer, from: engine, generation: candidate)
            }
            tapInstalled = true

            try engine.start()

            let stillCurrent = withLock {
                running && generation == candidate && audioEngine === engine
            }
            if !stillCurrent {
                inputNode.removeTap(onBus: 0)
                engine.stop()
            }
        } catch {
            if tapInstalled {
                engine.inputNode.removeTap(onBus: 0)
            }
            engine.stop()

            let (wasCurrent, observer, currentDelegate) = withLock {
                () -> (Bool, NSObjectProtocol?, MicrophoneCaptureDelegate?) in
                guard running && generation == candidate && audioEngine === engine else {
                    return (false, nil, nil)
                }
                generation &+= 1
                running = false
                starting = false
                audioEngine = nil
                let obs = configChangeObserver
                configChangeObserver = nil
                return (true, obs, delegate)
            }

            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }

            guard wasCurrent else { return }
            let reportedError: Error = (error is MicrophoneCaptureError)
                ? error
                : MicrophoneCaptureError.routeChangeFailed
            currentDelegate?.microphoneCaptureDidFail(with: reportedError)
        }
    }

    private func beginStart() -> UInt64? {
        withLock {
            guard !running && !starting else { return nil }
            generation &+= 1
            starting = true
            return generation
        }
    }

    private func markRunning(_ engine: AVAudioEngine, observer: NSObjectProtocol, generation candidate: UInt64) -> Bool {
        let oldObserver = withLock { () -> NSObjectProtocol?? in
            guard generation == candidate && starting else { return nil }
            let previous = configChangeObserver
            audioEngine = engine
            configChangeObserver = observer
            starting = false
            running = true
            return .some(previous)
        }
        guard let oldObserver else { return false }
        if let previous = oldObserver {
            NotificationCenter.default.removeObserver(previous)
        }
        return true
    }

    private func deliver(_ buffer: AVAudioPCMBuffer, from engine: AVAudioEngine, generation candidate: UInt64) {
        // Finish this callback before stop can permit a new capture generation.
        withLock {
            guard running && generation == candidate && audioEngine === engine else { return }
            delegate?.didCaptureMicrophonePCM(buffer)
        }
    }

    private func finishFailedStart(_ candidate: UInt64) {
        let observer = withLock { () -> NSObjectProtocol? in
            guard generation == candidate else { return nil }
            audioEngine = nil
            let obs = configChangeObserver
            configChangeObserver = nil
            starting = false
            running = false
            return obs
        }
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func withLock<T>(_ operation: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return operation()
    }
}

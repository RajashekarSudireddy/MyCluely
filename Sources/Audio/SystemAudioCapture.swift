import Foundation
import ScreenCaptureKit
import CoreMedia

public protocol SystemAudioCaptureDelegate: AnyObject {
    func didCaptureAudioSample(_ sampleBuffer: CMSampleBuffer)
    func systemAudioCaptureDidFail(with error: Error)
}

public protocol SystemAudioCapturing: AnyObject {
    var delegate: SystemAudioCaptureDelegate? { get set }
    func start() async throws
    func stop() async
}

public enum SystemAudioCaptureError: LocalizedError, Equatable {
    case permissionDenied
    case noDisplayFound

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Allow Screen & System Audio Recording in System Settings to capture system audio."
        case .noDisplayFound:
            return "No screen display found to capture system audio."
        }
    }
}

public final class SystemAudioCapture: NSObject, SCStreamOutput, SCStreamDelegate, SystemAudioCapturing, @unchecked Sendable {
    public weak var delegate: SystemAudioCaptureDelegate?

    private var activeStream: SCStream?
    private let audioQueue = DispatchQueue(label: "com.mycluely.systemaudio", qos: .userInteractive)
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var running = false
    private var starting = false

    public var isRunning: Bool { withLock { running } }

    public override init() {
        super.init()
    }

    public static func hasScreenRecordingPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    public static func requestScreenRecordingPermission() {
        _ = CGRequestScreenCaptureAccess()
    }

    public static func normalizeError(_ error: Error) -> Error {
        if error is CancellationError || error is SystemAudioCaptureError {
            return error
        }
        let nsError = error as NSError
        if (nsError.domain == SCStreamErrorDomain || nsError.domain.contains("SCStream")) && nsError.code == -3801 {
            return SystemAudioCaptureError.permissionDenied
        }
        return error
    }

    public func start() async throws {
        guard let operationGeneration = beginStart() else { return }
        var newStream: SCStream?
        do {
            if !Self.hasScreenRecordingPermission() {
                Self.requestScreenRecordingPermission()
            }
            guard isCurrent(operationGeneration) else { throw CancellationError() }

            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard isCurrent(operationGeneration) else { throw CancellationError() }
            guard let display = content.displays.first else {
                throw SystemAudioCaptureError.noDisplayFound
            }

            let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
            let config = SCStreamConfiguration()
            config.capturesAudio = true
            config.sampleRate = 16000
            config.channelCount = 1
            config.excludesCurrentProcessAudio = true
            config.width = 2
            config.height = 2
            config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

            let stream = SCStream(filter: filter, configuration: config, delegate: self)
            newStream = stream
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
            guard registerPendingStream(stream, generation: operationGeneration) else { throw CancellationError() }
            try await stream.startCapture()
            guard markRunning(stream, generation: operationGeneration) else { throw CancellationError() }
        } catch {
            if let newStream { try? await newStream.stopCapture() }
            finishFailedStart(operationGeneration)
            if !(error is CancellationError) && !Self.hasScreenRecordingPermission() {
                let nsError = error as NSError
                if nsError.domain == SCStreamErrorDomain || nsError.domain.contains("SCStream") {
                    throw SystemAudioCaptureError.permissionDenied
                }
            }
            throw Self.normalizeError(error)
        }
    }

    public func stop() async {
        let stream = withLock {
            generation &+= 1
            running = false
            starting = false
            let stream = activeStream
            activeStream = nil
            return stream
        }
        if let stream {
            do { try await stream.stopCapture() }
            catch { print("[SystemAudioCapture] Error stopping stream (details omitted)") }
        }
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio else { return }
        // A stopped stream cannot deliver a late buffer into its replacement.
        withLock {
            guard activeStream === stream && running else { return }
            delegate?.didCaptureAudioSample(sampleBuffer)
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        let wasCurrent = withLock {
            guard activeStream === stream else { return false }
            generation &+= 1
            activeStream = nil
            running = false
            starting = false
            return true
        }
        guard wasCurrent else { return }
        print("[SystemAudioCapture] Stream stopped with error (details omitted)")
        delegate?.systemAudioCaptureDidFail(with: Self.normalizeError(error))
    }

    private func beginStart() -> UInt64? {
        withLock {
            guard !running && !starting else { return nil }
            generation &+= 1
            starting = true
            return generation
        }
    }

    private func isCurrent(_ candidate: UInt64) -> Bool {
        withLock { generation == candidate && starting }
    }

    private func registerPendingStream(_ stream: SCStream, generation candidate: UInt64) -> Bool {
        withLock {
            guard generation == candidate && starting else { return false }
            activeStream = stream
            return true
        }
    }

    private func markRunning(_ stream: SCStream, generation candidate: UInt64) -> Bool {
        withLock {
            guard generation == candidate && activeStream === stream else { return false }
            starting = false
            running = true
            return true
        }
    }

    private func finishFailedStart(_ candidate: UInt64) {
        withLock {
            guard generation == candidate else { return }
            activeStream = nil
            running = false
            starting = false
        }
    }

    private func withLock<T>(_ operation: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return operation()
    }
}

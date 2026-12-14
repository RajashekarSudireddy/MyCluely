import Foundation
import Combine

/// An immutable snapshot prevents settings changes from changing a pending start.
public struct ListeningSessionConfiguration: Equatable, Sendable {
    public var audioSource: AudioSourceType
    public var answeringMode: AnsweringMode
    public var aiProvider: AIProvider
    public var geminiAPIKey: String
    public var openAIAPIKey: String
    public var openRouterAPIKey: String
    public var geminiLiveModel: String
    public var openAIModelName: String
    public var openRouterModelName: String
    public var restModelName: String

    public init(
        audioSource: AudioSourceType = .microphone,
        answeringMode: AnsweringMode = .liveStreaming,
        aiProvider: AIProvider = .gemini,
        geminiAPIKey: String = "",
        openAIAPIKey: String = "",
        openRouterAPIKey: String = "",
        geminiLiveModel: String = "",
        openAIModelName: String = "",
        openRouterModelName: String = "",
        restModelName: String = ""
    ) {
        self.audioSource = audioSource
        self.answeringMode = answeringMode
        self.aiProvider = aiProvider
        self.geminiAPIKey = geminiAPIKey
        self.openAIAPIKey = openAIAPIKey
        self.openRouterAPIKey = openRouterAPIKey
        self.geminiLiveModel = geminiLiveModel
        self.openAIModelName = openAIModelName
        self.openRouterModelName = openRouterModelName
        self.restModelName = restModelName
    }
}

/// The only owner of a listening session. Opening a window does not start it.
@MainActor
public final class ListeningSessionController: ObservableObject {
    public enum Phase: Equatable, Sendable {
        case stopped, starting, listening, paused, stopping
    }

    public struct Dependencies {
        public var ownerSessionID: @MainActor () -> UUID?
        public var configuration: @MainActor () -> ListeningSessionConfiguration
        public var authorize: @MainActor (ListeningSessionConfiguration) async throws -> Void
        public var startCapture: @MainActor (AudioSourceType) async throws -> Void
        public var stopCapture: @MainActor () async -> Void
        public var startEngine: @MainActor (ListeningSessionConfiguration) -> Void
        public var stopEngines: @MainActor () -> Void
        public var setPaused: @MainActor (Bool) -> Void
        public var stateChanged: @MainActor (Phase, String?) -> Void

        public init(
            ownerSessionID: @escaping @MainActor () -> UUID?,
            configuration: @escaping @MainActor () -> ListeningSessionConfiguration,
            authorize: @escaping @MainActor (ListeningSessionConfiguration) async throws -> Void,
            startCapture: @escaping @MainActor (AudioSourceType) async throws -> Void,
            stopCapture: @escaping @MainActor () async -> Void,
            startEngine: @escaping @MainActor (ListeningSessionConfiguration) -> Void,
            stopEngines: @escaping @MainActor () -> Void,
            setPaused: @escaping @MainActor (Bool) -> Void,
            stateChanged: @escaping @MainActor (Phase, String?) -> Void = { _, _ in }
        ) {
            self.ownerSessionID = ownerSessionID
            self.configuration = configuration
            self.authorize = authorize
            self.startCapture = startCapture
            self.stopCapture = stopCapture
            self.startEngine = startEngine
            self.stopEngines = stopEngines
            self.setPaused = setPaused
            self.stateChanged = stateChanged
        }
    }

    @Published public private(set) var phase: Phase = .stopped
    @Published public private(set) var lastError: String?
    public private(set) var desiredRunning = false
    @Published public private(set) var isShuttingDown = false
    public private(set) var generation: UInt64 = 0
    public private(set) var ownerSessionID: UUID?
    public var activeConfiguration: ListeningSessionConfiguration? { configuration }

    public var allowsManualAnswerGeneration: Bool {
        guard !isShuttingDown else { return false }
        switch phase {
        case .stopped: return true
        case .listening, .paused:
            return configuration?.answeringMode == .localSTT || configuration?.aiProvider == .openRouter
        case .starting, .stopping: return false
        }
    }

    private let dependencies: Dependencies
    private var configuration: ListeningSessionConfiguration?
    private var requestedPaused = false
    private var lifecycleTask: Task<Void, Never>?

    public init(dependencies: Dependencies) {
        self.dependencies = dependencies
    }

    public func start() {
        guard !isShuttingDown, !desiredRunning else { return }
        guard let owner = dependencies.ownerSessionID() else {
            publish(.stopped, error: "Sign in to start listening.")
            return
        }
        desiredRunning = true
        requestedPaused = false
        scheduleStart(configuration: dependencies.configuration(), owner: owner)
    }

    /// Invalidate output now. Physical cleanup follows the pending operation.
    public func stop() {
        requestStop(error: nil)
    }

    /// Quit permanently closes the session gate before asynchronous cleanup starts.
    public func beginShutdown() {
        guard !isShuttingDown else { return }
        isShuttingDown = true
        stop()
    }

    public func captureFailed(_ error: Error) {
        guard desiredRunning else { return }
        requestStop(error: error.localizedDescription)
    }

    private func requestStop(error: String?) {
        if !desiredRunning && phase == .stopped {
            // Manual answer requests can run without an audio capture session.
            dependencies.setPaused(true)
            dependencies.stopEngines()
            if error == nil && lastError != nil {
                publish(.stopped, error: nil)
            }
            return
        }
        if !desiredRunning && phase == .stopping {
            guard error == nil && lastError != nil else { return }
            generation &+= 1
            let operationGeneration = generation
            dependencies.setPaused(true)
            dependencies.stopEngines()
            publish(.stopping, error: nil)
            let previous = lifecycleTask
            lifecycleTask = Task { [self] in
                await previous?.value
                guard generation == operationGeneration, !desiredRunning else { return }
                publish(.stopped, error: nil)
            }
            return
        }
        guard desiredRunning || (phase != .stopped && phase != .stopping) else { return }
        desiredRunning = false
        requestedPaused = false
        generation &+= 1
        let operationGeneration = generation
        ownerSessionID = nil
        configuration = nil
        dependencies.setPaused(true)
        dependencies.stopEngines()
        publish(.stopping, error: error)
        let previous = lifecycleTask
        lifecycleTask = Task { [self] in
            await previous?.value
            await dependencies.stopCapture()
            guard generation == operationGeneration, !desiredRunning else { return }
            publish(.stopped, error: error)
        }
    }

    public func togglePause() {
        guard !isShuttingDown else { return }
        guard desiredRunning else {
            start()
            return
        }
        guard dependencies.ownerSessionID() == ownerSessionID else {
            stop()
            return
        }
        requestedPaused.toggle()
        // Startup keeps its forwarding gate closed until all dependencies start.
        dependencies.setPaused(phase == .starting || requestedPaused)
        if phase == .listening || phase == .paused {
            publish(requestedPaused ? .paused : .listening)
        }
    }

    public func configurationChanged() {
        guard !isShuttingDown, desiredRunning else { return }
        guard let owner = dependencies.ownerSessionID() else {
            stop()
            return
        }
        guard owner == ownerSessionID else {
            stop()
            return
        }
        let latest = dependencies.configuration()
        if let configuration, operationallyEqual(configuration, latest) {
            self.configuration = latest
            return
        }
        scheduleStart(configuration: latest, owner: owner)
    }

    /// Call from the main actor after moving a capture callback off its audio thread.
    public func canForwardAudio(generation candidate: UInt64, ownerSessionID owner: UUID) -> Bool {
        phase == .listening && isCurrentSession(generation: candidate, ownerSessionID: owner)
    }

    public func isCurrentSession(generation candidate: UInt64, ownerSessionID owner: UUID) -> Bool {
        desiredRunning && candidate == generation && owner == ownerSessionID
            && owner == dependencies.ownerSessionID()
    }

    /// Deterministic test and shutdown gate; follows any operation added while waiting.
    public func waitUntilSettled() async {
        while let task = lifecycleTask {
            let awaitedGeneration = generation
            await task.value
            if awaitedGeneration == generation { return }
        }
    }

    private func scheduleStart(configuration requested: ListeningSessionConfiguration, owner: UUID) {
        generation &+= 1
        let operationGeneration = generation
        ownerSessionID = owner
        configuration = requested
        dependencies.setPaused(true)
        dependencies.stopEngines()
        publish(.starting)
        let previous = lifecycleTask
        lifecycleTask = Task { [self] in
            await previous?.value
            guard isCurrent(operationGeneration, owner: owner) else {
                finishIfOwnerChanged(operationGeneration)
                return
            }
            // A partial driver start must finish cleanup before a new driver starts.
            await dependencies.stopCapture()
            guard isCurrent(operationGeneration, owner: owner) else {
                finishIfOwnerChanged(operationGeneration)
                return
            }
            do {
                try await dependencies.authorize(requested)
                guard isCurrent(operationGeneration, owner: owner) else {
                    finishIfOwnerChanged(operationGeneration)
                    return
                }
                try await dependencies.startCapture(requested.audioSource)
                guard isCurrent(operationGeneration, owner: owner) else {
                    await dependencies.stopCapture()
                    finishIfOwnerChanged(operationGeneration)
                    return
                }
                dependencies.startEngine(requested)
                dependencies.setPaused(requestedPaused)
                publish(requestedPaused ? .paused : .listening)
            } catch {
                await dependencies.stopCapture()
                guard generation == operationGeneration else { return }
                dependencies.stopEngines()
                dependencies.setPaused(true)
                desiredRunning = false
                ownerSessionID = nil
                self.configuration = nil
                let publishError = (error is CancellationError || dependencies.ownerSessionID() != owner)
                    ? nil
                    : error.localizedDescription
                publish(.stopped, error: publishError)
            }
        }
    }

    private func operationallyEqual(_ current: ListeningSessionConfiguration, _ latest: ListeningSessionConfiguration) -> Bool {
        guard current.audioSource == latest.audioSource else { return false }
        let currentUsesOpenRouter = current.aiProvider == .openRouter
        let latestUsesOpenRouter = latest.aiProvider == .openRouter
        if currentUsesOpenRouter || latestUsesOpenRouter {
            return currentUsesOpenRouter && latestUsesOpenRouter
                && current.openRouterAPIKey == latest.openRouterAPIKey
        }
        guard current.answeringMode == latest.answeringMode else { return false }
        switch current.answeringMode {
        case .localSTT:
            return current.geminiAPIKey == latest.geminiAPIKey
        case .liveStreaming:
            guard current.aiProvider == latest.aiProvider else { return false }
            switch current.aiProvider {
            case .gemini:
                return current.geminiAPIKey == latest.geminiAPIKey
                    && current.geminiLiveModel == latest.geminiLiveModel
            case .openAI:
                return current.openAIAPIKey == latest.openAIAPIKey
                    && current.openAIModelName == latest.openAIModelName
            case .openRouter:
                return current.openRouterAPIKey == latest.openRouterAPIKey
            }
        }
    }

    private func isCurrent(_ candidate: UInt64, owner: UUID) -> Bool {
        generation == candidate && desiredRunning && ownerSessionID == owner
            && dependencies.ownerSessionID() == owner
    }

    private func finishIfOwnerChanged(_ candidate: UInt64) {
        guard generation == candidate else { return }
        desiredRunning = false
        ownerSessionID = nil
        configuration = nil
        dependencies.stopEngines()
        dependencies.setPaused(true)
        publish(.stopped)
    }

    private func publish(_ phase: Phase, error: String? = nil) {
        self.phase = phase
        lastError = error
        dependencies.stateChanged(phase, error)
    }
}

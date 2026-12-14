import Foundation
import Darwin

private enum SessionFixtureError: LocalizedError {
    case permissionDenied
    case captureFailed
    case missingProviderKey

    var errorDescription: String? {
        switch self {
        case .permissionDenied: return "Fixture permission denied."
        case .captureFailed: return "Fixture capture failed."
        case .missingProviderKey: return "Fixture provider key missing."
        }
    }
}

@MainActor
private final class SessionSuspension {
    private var continuation: CheckedContinuation<Void, Error>?
    var isWaiting: Bool { continuation != nil }

    func wait() async throws {
        try await withCheckedThrowingContinuation { continuation in
            ListeningSessionControllerTestsRunner.check(self.continuation == nil, "Use each fixture suspension once")
            self.continuation = continuation
        }
    }

    func resume(throwing error: Error? = nil) {
        guard let continuation else {
            ListeningSessionControllerTestsRunner.check(false, "Resume a waiting fixture operation")
            return
        }
        self.continuation = nil
        if let error {
            continuation.resume(throwing: error)
        } else {
            continuation.resume()
        }
    }
}

@MainActor
private final class SessionFixture {
    var owner: UUID? = UUID()
    var configuration = ListeningSessionConfiguration(
        geminiAPIKey: "fixture-gemini", openAIAPIKey: "fixture-openai",
        geminiLiveModel: "fixture-gemini-model", openAIModelName: "fixture-openai-model"
    )
    var authorizationGates: [SessionSuspension] = []
    var captureGates: [SessionSuspension] = []
    var cleanupGates: [SessionSuspension] = []
    var authorizationError: Error?
    var leavePartialCaptureOnFailure = false
    private(set) var authorizations: [ListeningSessionConfiguration] = []
    private(set) var captureStarts: [AudioSourceType] = []
    private(set) var engineStarts: [ListeningSessionConfiguration] = []
    private(set) var phases: [ListeningSessionController.Phase] = []
    private(set) var publishedEvents: [(phase: ListeningSessionController.Phase, error: String?)] = []
    private(set) var captureResources = 0
    private(set) var maximumCaptureResources = 0
    private(set) var pendingCaptureStarts = 0
    private(set) var maximumPendingCaptureStarts = 0
    private(set) var engineActive = false
    private(set) var isPaused = true
    private(set) var pauseEvents: [Bool] = []

    lazy var controller = ListeningSessionController(dependencies: .init(
        ownerSessionID: { [unowned self] in owner },
        configuration: { [unowned self] in configuration },
        authorize: { [unowned self] configuration in
            authorizations.append(configuration)
            if !authorizationGates.isEmpty {
                try await authorizationGates.removeFirst().wait()
            }
            if let authorizationError { throw authorizationError }
        },
        startCapture: { [unowned self] source in
            captureStarts.append(source)
            pendingCaptureStarts += 1
            maximumPendingCaptureStarts = max(maximumPendingCaptureStarts, pendingCaptureStarts)
            defer { pendingCaptureStarts -= 1 }
            do {
                if !captureGates.isEmpty {
                    try await captureGates.removeFirst().wait()
                }
            } catch {
                if leavePartialCaptureOnFailure { captureResources += 1 }
                throw error
            }
            captureResources += 1
            maximumCaptureResources = max(maximumCaptureResources, captureResources)
        },
        stopCapture: { [unowned self] in
            if !cleanupGates.isEmpty {
                try? await cleanupGates.removeFirst().wait()
            }
            captureResources = 0
        },
        startEngine: { [unowned self] configuration in
            engineStarts.append(configuration)
            engineActive = true
        },
        stopEngines: { [unowned self] in engineActive = false },
        setPaused: { [unowned self] paused in
            isPaused = paused
            pauseEvents.append(paused)
        },
        stateChanged: { [unowned self] phase, error in
            phases.append(phase)
            publishedEvents.append((phase, error))
        }
    ))

    func beginStandaloneAnswer() {
        engineActive = true
    }

    func stopAndCheck() async {
        controller.stop()
        await controller.waitUntilSettled()
        ListeningSessionControllerTestsRunner.check(controller.phase == .stopped, "Stop settles the session")
        ListeningSessionControllerTestsRunner.check(captureResources == 0 && !engineActive && isPaused, "Stop releases all fixture resources")
    }
}

@main
struct ListeningSessionControllerTestsRunner {
    @MainActor
    static func check(_ condition: Bool, _ message: String) {
        guard condition else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    @MainActor
    static func waitUntil(_ condition: () -> Bool, _ message: String) async {
        let deadline = Date().addingTimeInterval(2)
        while !condition() && Date() < deadline {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        check(condition(), message)
    }

    @MainActor
    static func main() async {
        await testDuplicateStarts()
        await testStopDuringAuthorization()
        await testStopDuringCapture()
        await testSerializedStartStopStart()
        await testOwnerChanges()
        await testCaptureFailureCleanup()
        await testConfigurationChanges()
        await testPauseAndForwarding()
        await testStartPaused()
        await testAuthenticationAndPermissionFailures()
        await testRuntimeFailureRecovery()
        await testShutdownDuringCleanup()
        await testShutdownDuringStartup()
        await testShutdownWhileStopped()
        await testInactiveProviderConfiguration()
        await testLocalSTTConfiguration()
        await testPausePropagationAndInPlaceRestModelUpdate()
        await testManualAnswerAvailability()
        await testStoppingStandaloneAnswer()
        await testStopClearsStaleErrorsAcrossSignOutAndStoppingRace()
        print("PASS: listening session races, owner isolation, failure cleanup, stale error clearing, pause, forwarding, permission gates, permanent shutdown, effective configuration")
    }

    @MainActor
    private static func testDuplicateStarts() async {
        let fixture = SessionFixture()
        let authorization = SessionSuspension()
        let capture = SessionSuspension()
        fixture.authorizationGates = [authorization]
        fixture.captureGates = [capture]
        fixture.controller.start()
        let generation = fixture.controller.generation
        fixture.controller.start()
        check(fixture.controller.generation == generation, "Duplicate Start must keep the pending generation")
        await waitUntil({ authorization.isWaiting }, "Reach the authorization gate")
        check(fixture.authorizations.count == 1, "Duplicate Start must request authorization once")
        authorization.resume()
        await waitUntil({ capture.isWaiting }, "Reach the capture gate")
        fixture.controller.start()
        check(fixture.captureStarts.count == 1, "Duplicate Start must create one capture")
        capture.resume()
        await fixture.controller.waitUntilSettled()
        check(fixture.controller.phase == .listening && fixture.captureResources == 1, "Complete one listening session")
        check(fixture.engineStarts.count == 1 && fixture.maximumPendingCaptureStarts == 1, "Start one engine and one capture operation")
        await fixture.stopAndCheck()
    }

    @MainActor
    private static func testStopDuringAuthorization() async {
        let fixture = SessionFixture()
        let authorization = SessionSuspension()
        fixture.authorizationGates = [authorization]
        fixture.controller.start()
        await waitUntil({ authorization.isWaiting }, "Suspend authorization before Stop")
        let oldGeneration = fixture.controller.generation
        let owner = fixture.owner!
        fixture.controller.stop()
        let stoppedGeneration = fixture.controller.generation
        fixture.controller.stop()
        check(fixture.controller.generation == stoppedGeneration, "Repeated Stop must be idempotent during cleanup")
        check(!fixture.controller.desiredRunning && fixture.isPaused && !fixture.engineActive, "Stop invalidates output immediately")
        check(!fixture.controller.canForwardAudio(generation: oldGeneration, ownerSessionID: owner), "Stop rejects old audio immediately")
        authorization.resume()
        await fixture.controller.waitUntilSettled()
        check(fixture.captureStarts.isEmpty && fixture.engineStarts.isEmpty, "Late authorization must not start capture or an engine")
        check(fixture.controller.phase == .stopped && fixture.captureResources == 0, "Stop finishes after authorization returns")
    }

    @MainActor
    private static func testStopDuringCapture() async {
        let fixture = SessionFixture()
        let capture = SessionSuspension()
        fixture.captureGates = [capture]
        fixture.controller.start()
        await waitUntil({ capture.isWaiting }, "Suspend capture before Stop")
        fixture.controller.stop()
        capture.resume()
        await fixture.controller.waitUntilSettled()
        check(fixture.captureResources == 0 && fixture.engineStarts.isEmpty, "Stop cleans a capture that finishes late")
        check(fixture.controller.phase == .stopped && !fixture.controller.desiredRunning, "Late capture cannot restore listening state")
    }

    @MainActor
    private static func testSerializedStartStopStart() async {
        let fixture = SessionFixture()
        let firstCapture = SessionSuspension()
        let cleanup = SessionSuspension()
        let secondCapture = SessionSuspension()
        fixture.captureGates = [firstCapture, secondCapture]
        fixture.controller.start()
        await waitUntil({ firstCapture.isWaiting }, "Suspend the first capture")
        fixture.cleanupGates = [cleanup]
        fixture.controller.stop()
        fixture.controller.start()
        firstCapture.resume()
        await waitUntil({ cleanup.isWaiting }, "Wait for old capture cleanup")
        check(fixture.captureStarts.count == 1, "New Start must wait for old capture cleanup")
        cleanup.resume()
        await waitUntil({ secondCapture.isWaiting }, "Start the second capture after cleanup")
        check(fixture.captureResources == 0 && fixture.maximumPendingCaptureStarts == 1, "Serialize capture operations")
        secondCapture.resume()
        await fixture.controller.waitUntilSettled()
        check(fixture.controller.phase == .listening && fixture.captureResources == 1, "Latest Start becomes the only active session")
        check(fixture.maximumCaptureResources == 1 && fixture.engineStarts.count == 1, "Discard the stale startup before its engine starts")
        await fixture.stopAndCheck()
    }

    @MainActor
    private static func testOwnerChanges() async {
        let authorizationFixture = SessionFixture()
        let authorization = SessionSuspension()
        authorizationFixture.authorizationGates = [authorization]
        authorizationFixture.controller.start()
        await waitUntil({ authorization.isWaiting }, "Suspend authorization before sign-out")
        authorizationFixture.owner = nil
        authorization.resume()
        await authorizationFixture.controller.waitUntilSettled()
        check(authorizationFixture.controller.phase == .stopped && !authorizationFixture.controller.desiredRunning, "Sign-out during authorization stops the session")
        check(authorizationFixture.captureStarts.isEmpty, "Sign-out must prevent capture startup")

        let captureFixture = SessionFixture()
        let capture = SessionSuspension()
        captureFixture.captureGates = [capture]
        captureFixture.controller.start()
        await waitUntil({ capture.isWaiting }, "Suspend capture before an account change")
        let oldOwner = captureFixture.owner!
        let oldGeneration = captureFixture.controller.generation
        captureFixture.owner = UUID()
        capture.resume()
        await captureFixture.controller.waitUntilSettled()
        check(captureFixture.controller.phase == .stopped && captureFixture.captureResources == 0, "Account change cleans the old capture")
        check(captureFixture.engineStarts.isEmpty && !captureFixture.controller.canForwardAudio(generation: oldGeneration, ownerSessionID: oldOwner), "The old account cannot start an engine or forward audio")

        let cleanupFixture = SessionFixture()
        let cleanup = SessionSuspension()
        cleanupFixture.cleanupGates = [cleanup]
        cleanupFixture.controller.start()
        await waitUntil({ cleanup.isWaiting }, "Suspend initial cleanup before sign-out")
        cleanupFixture.owner = nil
        cleanup.resume()
        await cleanupFixture.controller.waitUntilSettled()
        check(cleanupFixture.controller.phase == .stopped && !cleanupFixture.controller.desiredRunning, "Sign-out during initial cleanup stops the pending session")
        check(cleanupFixture.authorizations.isEmpty && cleanupFixture.captureStarts.isEmpty, "Sign-out before authorization starts no resource")

        let activeFixture = SessionFixture()
        activeFixture.controller.start()
        await activeFixture.controller.waitUntilSettled()
        activeFixture.owner = UUID()
        activeFixture.controller.configurationChanged()
        await activeFixture.controller.waitUntilSettled()
        check(activeFixture.controller.phase == .stopped && activeFixture.captureResources == 0, "Account change during listening stops the old session")
        check(activeFixture.captureStarts.count == 1 && !activeFixture.controller.desiredRunning, "Account change must not start listening for the new owner")
    }

    @MainActor
    private static func testCaptureFailureCleanup() async {
        let fixture = SessionFixture()
        let capture = SessionSuspension()
        fixture.captureGates = [capture]
        fixture.leavePartialCaptureOnFailure = true
        fixture.configuration.audioSource = .both
        fixture.controller.start()
        await waitUntil({ capture.isWaiting }, "Suspend a partial capture startup")
        capture.resume(throwing: SessionFixtureError.captureFailed)
        await fixture.controller.waitUntilSettled()
        check(fixture.controller.phase == .stopped && !fixture.controller.desiredRunning, "Capture failure stops the session")
        check(fixture.captureResources == 0 && !fixture.engineActive && fixture.isPaused, "Capture failure cleans all partial resources")
        check(fixture.controller.lastError != nil, "Expose the capture failure")
    }

    @MainActor
    private static func testConfigurationChanges() async {
        let stopped = SessionFixture()
        stopped.configuration.audioSource = .systemAudio
        stopped.controller.configurationChanged()
        await stopped.controller.waitUntilSettled()
        check(stopped.authorizations.isEmpty && stopped.captureStarts.isEmpty && stopped.engineStarts.isEmpty, "Settings changes while stopped must not start a session")

        let fixture = SessionFixture()
        let firstCapture = SessionSuspension()
        let latestCapture = SessionSuspension()
        fixture.captureGates = [firstCapture, latestCapture]
        fixture.controller.start()
        await waitUntil({ firstCapture.isWaiting }, "Suspend capture before rapid settings changes")
        let oldGeneration = fixture.controller.generation
        let owner = fixture.owner!
        fixture.configuration.audioSource = .both
        fixture.controller.configurationChanged()
        fixture.configuration.audioSource = .systemAudio
        fixture.configuration.aiProvider = .openAI
        fixture.controller.configurationChanged()
        firstCapture.resume()
        await waitUntil({ latestCapture.isWaiting }, "Start only the latest configuration")
        check(fixture.captureStarts == [.microphone, .systemAudio], "Skip the superseded intermediate audio source")
        check(!fixture.controller.canForwardAudio(generation: oldGeneration, ownerSessionID: owner), "Settings change invalidates the old audio generation")
        latestCapture.resume()
        await fixture.controller.waitUntilSettled()
        check(fixture.engineStarts.count == 1 && fixture.engineStarts.last == fixture.configuration, "Start only the latest engine configuration")
        check(fixture.maximumPendingCaptureStarts == 1 && fixture.maximumCaptureResources == 1, "Settings changes keep capture serialized")
        let generation = fixture.controller.generation
        fixture.controller.configurationChanged()
        await fixture.controller.waitUntilSettled()
        check(fixture.controller.generation == generation && fixture.captureStarts.count == 2, "Unchanged settings must not restart capture")
        await fixture.stopAndCheck()
    }

    @MainActor
    private static func testPauseAndForwarding() async {
        let fixture = SessionFixture()
        fixture.controller.start()
        await fixture.controller.waitUntilSettled()
        let generation = fixture.controller.generation
        let owner = fixture.owner!
        check(fixture.controller.canForwardAudio(generation: generation, ownerSessionID: owner), "Active owner can forward current audio")
        check(!fixture.controller.canForwardAudio(generation: generation &+ 1, ownerSessionID: owner), "Reject an unrelated audio generation")
        check(!fixture.controller.canForwardAudio(generation: generation, ownerSessionID: UUID()), "Reject another audio owner")
        fixture.controller.togglePause()
        check(fixture.controller.phase == .paused && fixture.isPaused, "Pause closes audio forwarding")
        check(!fixture.controller.canForwardAudio(generation: generation, ownerSessionID: owner), "Paused sessions cannot forward audio")
        fixture.configuration.geminiLiveModel = "fixture-second-model"
        fixture.controller.configurationChanged()
        await fixture.controller.waitUntilSettled()
        check(fixture.controller.phase == .paused && fixture.isPaused, "A configuration restart preserves pause")
        fixture.controller.togglePause()
        check(fixture.controller.phase == .listening && !fixture.isPaused, "Resume opens audio forwarding")
        check(fixture.captureStarts.count == 2 && fixture.captureResources == 1, "Pause and resume do not create another capture")
        fixture.owner = UUID()
        check(!fixture.controller.canForwardAudio(generation: fixture.controller.generation, ownerSessionID: owner), "Account changes close forwarding immediately")
        await fixture.stopAndCheck()
    }

    @MainActor
    private static func testStartPaused() async {
        let fixture = SessionFixture()
        let capture = SessionSuspension()
        fixture.captureGates = [capture]
        fixture.controller.start()
        await waitUntil({ capture.isWaiting }, "Suspend capture before Pause")
        fixture.controller.togglePause()
        check(fixture.isPaused, "Keep forwarding closed while startup is pending")
        capture.resume()
        await fixture.controller.waitUntilSettled()
        check(fixture.controller.phase == .paused && fixture.captureResources == 1, "Honor Pause requested during startup")
        fixture.controller.togglePause()
        check(fixture.controller.phase == .listening && fixture.captureStarts.count == 1, "Resume the same capture after paused startup")
        await fixture.stopAndCheck()
    }

    @MainActor
    private static func testAuthenticationAndPermissionFailures() async {
        let unauthenticated = SessionFixture()
        unauthenticated.owner = nil
        unauthenticated.controller.start()
        await unauthenticated.controller.waitUntilSettled()
        check(unauthenticated.controller.phase == .stopped && unauthenticated.controller.lastError != nil, "Reject Start without an authenticated owner")
        check(unauthenticated.authorizations.isEmpty && unauthenticated.captureStarts.isEmpty, "Unauthenticated Start must not ask for device access")

        for error in [SessionFixtureError.permissionDenied, .missingProviderKey] {
            let fixture = SessionFixture()
            fixture.authorizationError = error
            fixture.controller.start()
            await fixture.controller.waitUntilSettled()
            check(fixture.controller.phase == .stopped && fixture.controller.lastError != nil, "Expose authorization failure without starting capture")
            check(fixture.captureStarts.isEmpty && fixture.engineStarts.isEmpty && fixture.captureResources == 0, "Permission or provider-key failure must leave no active resource")
        }
        let cancelled = SessionFixture()
        cancelled.authorizationError = CancellationError()
        cancelled.controller.start()
        await cancelled.controller.waitUntilSettled()
        check(cancelled.controller.phase == .stopped && cancelled.controller.lastError == nil, "Canceling consent stops without an error message")
        check(cancelled.captureStarts.isEmpty && cancelled.engineStarts.isEmpty, "Canceled consent must not start capture or an engine")
    }

    @MainActor
    private static func testRuntimeFailureRecovery() async {
        let fixture = SessionFixture()
        fixture.controller.start()
        await fixture.controller.waitUntilSettled()
        fixture.controller.togglePause()
        let oldGeneration = fixture.controller.generation
        let owner = fixture.owner!
        check(fixture.controller.isCurrentSession(generation: oldGeneration, ownerSessionID: owner), "A paused capture remains owned by its current session")
        fixture.controller.captureFailed(SessionFixtureError.captureFailed)
        check(!fixture.controller.desiredRunning && !fixture.engineActive, "Runtime capture failure stops forwarding and engines immediately")
        await fixture.controller.waitUntilSettled()
        check(fixture.controller.phase == .stopped && fixture.captureResources == 0, "Runtime failure releases paused capture resources")
        check(fixture.controller.lastError != nil, "Preserve the runtime failure after cleanup")
        fixture.controller.start()
        await fixture.controller.waitUntilSettled()
        check(fixture.controller.phase == .listening && fixture.controller.lastError == nil, "A new successful Start clears the failure")
        check(!fixture.controller.isCurrentSession(generation: oldGeneration, ownerSessionID: owner), "Recovery rejects the failed session generation")
        await fixture.stopAndCheck()
    }

    @MainActor
    private static func testShutdownDuringCleanup() async {
        let fixture = SessionFixture()
        fixture.controller.start()
        await fixture.controller.waitUntilSettled()
        let cleanup = SessionSuspension()
        fixture.cleanupGates = [cleanup]
        fixture.controller.beginShutdown()
        await waitUntil({ cleanup.isWaiting }, "Suspend capture cleanup during shutdown")
        let generation = fixture.controller.generation
        fixture.controller.start()
        fixture.controller.togglePause()
        fixture.configuration.audioSource = .systemAudio
        fixture.controller.configurationChanged()
        fixture.controller.beginShutdown()
        check(fixture.controller.isShuttingDown && !fixture.controller.desiredRunning, "Shutdown permanently rejects new listening requests")
        check(fixture.controller.generation == generation && fixture.captureStarts.count == 1, "Start and settings changes cannot bypass pending shutdown cleanup")
        check(!fixture.engineActive && fixture.isPaused, "Shutdown stops forwarding before capture cleanup finishes")
        cleanup.resume()
        await fixture.controller.waitUntilSettled()
        check(fixture.controller.phase == .stopped && fixture.captureResources == 0, "Shutdown finishes physical capture cleanup")
        fixture.controller.start()
        await fixture.controller.waitUntilSettled()
        check(fixture.controller.phase == .stopped && fixture.captureStarts.count == 1, "Start remains rejected after shutdown cleanup")
    }

    @MainActor
    private static func testShutdownDuringStartup() async {
        let fixture = SessionFixture()
        let capture = SessionSuspension()
        fixture.captureGates = [capture]
        fixture.controller.start()
        await waitUntil({ capture.isWaiting }, "Suspend capture startup before shutdown")
        fixture.controller.beginShutdown()
        let generation = fixture.controller.generation
        fixture.controller.start()
        check(fixture.controller.generation == generation && !fixture.controller.desiredRunning, "A pending startup cannot restart after shutdown begins")
        capture.resume()
        await fixture.controller.waitUntilSettled()
        check(fixture.controller.phase == .stopped && fixture.captureResources == 0, "Shutdown cleans a capture that completes late")
        check(fixture.engineStarts.isEmpty, "A late capture cannot start an engine during shutdown")
        fixture.controller.start()
        await fixture.controller.waitUntilSettled()
        check(fixture.captureStarts.count == 1 && !fixture.controller.desiredRunning, "Shutdown rejects future Start after the old startup settles")
    }

    @MainActor
    private static func testShutdownWhileStopped() async {
        let fixture = SessionFixture()
        fixture.controller.beginShutdown()
        let generation = fixture.controller.generation
        fixture.controller.start()
        fixture.controller.togglePause()
        fixture.controller.configurationChanged()
        await fixture.controller.waitUntilSettled()
        check(fixture.controller.isShuttingDown && fixture.controller.phase == .stopped, "A stopped controller can enter permanent shutdown")
        check(fixture.controller.generation == generation && !fixture.controller.desiredRunning, "Shutdown prevents Start even when no cleanup task exists")
        check(fixture.authorizations.isEmpty && fixture.captureStarts.isEmpty && fixture.engineStarts.isEmpty, "A stopped shutdown controller must create no resources")
    }

    @MainActor
    private static func testInactiveProviderConfiguration() async {
        for provider in [AIProvider.gemini, .openAI] {
            let fixture = SessionFixture()
            fixture.configuration.aiProvider = provider
            fixture.controller.start()
            await fixture.controller.waitUntilSettled()
            fixture.controller.togglePause()
            let generation = fixture.controller.generation
            if provider == .gemini {
                fixture.configuration.openAIAPIKey = "fixture-inactive-openai"
                fixture.configuration.openAIModelName = "fixture-inactive-openai-model"
            } else {
                fixture.configuration.geminiAPIKey = "fixture-inactive-gemini"
                fixture.configuration.geminiLiveModel = "fixture-inactive-gemini-model"
            }
            fixture.configuration.restModelName = "fixture-inactive-rest-model"
            fixture.controller.configurationChanged()
            await fixture.controller.waitUntilSettled()
            check(fixture.controller.generation == generation, "Inactive provider and REST settings must preserve the live generation")
            check(fixture.captureStarts.count == 1 && fixture.engineStarts.count == 1 && fixture.authorizations.count == 1, "Inactive settings must not restart capture, engine, or authorization")
            check(fixture.controller.phase == .paused && fixture.isPaused, "Inactive settings changes must preserve pause")
            fixture.controller.togglePause()

            if provider == .gemini {
                fixture.configuration.geminiAPIKey = "fixture-active-gemini"
            } else {
                fixture.configuration.openAIAPIKey = "fixture-active-openai"
            }
            fixture.controller.configurationChanged()
            await fixture.controller.waitUntilSettled()
            check(fixture.captureStarts.count == 2 && fixture.controller.generation != generation, "An active provider key change must restart its session")
            if provider == .gemini {
                fixture.configuration.geminiLiveModel = "fixture-active-gemini-model"
            } else {
                fixture.configuration.openAIModelName = "fixture-active-openai-model"
            }
            fixture.controller.configurationChanged()
            await fixture.controller.waitUntilSettled()
            check(fixture.captureStarts.count == 3 && fixture.engineStarts.last == fixture.configuration, "An active provider model change must use the latest full configuration")
            await fixture.stopAndCheck()
        }
    }

    @MainActor
    private static func testLocalSTTConfiguration() async {
        let fixture = SessionFixture()
        fixture.configuration.answeringMode = .localSTT
        fixture.configuration.restModelName = "fixture-rest-model"
        fixture.controller.start()
        await fixture.controller.waitUntilSettled()
        let generation = fixture.controller.generation
        fixture.configuration.aiProvider = .openAI
        fixture.configuration.openAIAPIKey = "fixture-inactive-local-openai"
        fixture.configuration.openAIModelName = "fixture-inactive-local-openai-model"
        fixture.configuration.geminiLiveModel = "fixture-inactive-local-gemini-model"
        fixture.controller.configurationChanged()
        await fixture.controller.waitUntilSettled()
        check(fixture.controller.generation == generation && fixture.captureStarts.count == 1, "Local STT ignores live provider selection and live models")
        check(fixture.engineStarts.count == 1 && fixture.authorizations.count == 1, "Inactive Local STT settings must not restart an engine or ask for authorization")

        fixture.configuration.geminiAPIKey = "fixture-active-local-gemini"
        fixture.controller.configurationChanged()
        await fixture.controller.waitUntilSettled()
        check(fixture.captureStarts.count == 2, "Local STT must restart when its Gemini REST key changes")
        let localKeyGeneration = fixture.controller.generation
        fixture.configuration.restModelName = "fixture-second-rest-model"
        fixture.controller.configurationChanged()
        await fixture.controller.waitUntilSettled()
        check(fixture.captureStarts.count == 2 && fixture.engineStarts.count == 2 && fixture.controller.generation == localKeyGeneration, "Local STT must update restModelName in place without restarting hardware audio capture")
        check(fixture.controller.activeConfiguration?.restModelName == "fixture-second-rest-model", "Store the updated restModelName in activeConfiguration")
        fixture.configuration.audioSource = .systemAudio
        fixture.controller.configurationChanged()
        await fixture.controller.waitUntilSettled()
        check(fixture.captureStarts.count == 3 && fixture.captureStarts.last == .systemAudio, "Audio source changes must restart the selected capture")
        fixture.configuration.answeringMode = .liveStreaming
        fixture.controller.configurationChanged()
        await fixture.controller.waitUntilSettled()
        check(fixture.captureStarts.count == 4 && fixture.engineStarts.last == fixture.configuration, "Answering mode changes must start the current selected provider")
        check(fixture.maximumCaptureResources == 1 && fixture.maximumPendingCaptureStarts == 1, "Effective configuration changes keep capture serialized")
        await fixture.stopAndCheck()
    }

    @MainActor
    private static func testPausePropagationAndInPlaceRestModelUpdate() async {
        let fixture = SessionFixture()
        fixture.controller.start()
        await fixture.controller.waitUntilSettled()
        check(fixture.pauseEvents == [true, false], "Startup closes pause gate then unpauses once engine starts")

        fixture.controller.togglePause()
        check(fixture.pauseEvents == [true, false, true] && fixture.isPaused && fixture.controller.phase == .paused, "Pause propagates true to setPaused immediately")

        // Changing only restModelName during paused liveStreaming updates activeConfiguration without restarting or unpausing
        let pausedGeneration = fixture.controller.generation
        fixture.configuration.restModelName = "gemini-3.8-pro"
        fixture.controller.configurationChanged()
        await fixture.controller.waitUntilSettled()
        check(fixture.controller.generation == pausedGeneration && fixture.captureStarts.count == 1, "Changing restModelName during Live Streaming must not restart capture")
        check(fixture.controller.activeConfiguration?.restModelName == "gemini-3.8-pro", "Update restModelName in activeConfiguration during Live Streaming")
        check(fixture.pauseEvents == [true, false, true] && fixture.isPaused, "In-place restModelName update preserves pause state without extra setPaused transitions")

        fixture.controller.togglePause()
        check(fixture.pauseEvents == [true, false, true, false] && !fixture.isPaused && fixture.controller.phase == .listening, "Resume propagates false to setPaused immediately")

        await fixture.stopAndCheck()
        check(fixture.pauseEvents.last == true, "Stop closes pause gate via setPaused(true)")
    }

    @MainActor
    private static func testManualAnswerAvailability() async {
        for provider in [AIProvider.gemini, .openAI] {
            let fixture = SessionFixture()
            fixture.configuration.aiProvider = provider
            check(fixture.controller.allowsManualAnswerGeneration, "Allow manual questions while listening is stopped")
            let capture = SessionSuspension()
            fixture.captureGates = [capture]
            fixture.controller.start()
            await waitUntil({ capture.isWaiting }, "Suspend cloud capture before testing manual answers")
            check(!fixture.controller.allowsManualAnswerGeneration, "Block manual answers during cloud startup")
            capture.resume()
            await fixture.controller.waitUntilSettled()
            check(!fixture.controller.allowsManualAnswerGeneration, "Cloud Live must own answer generation while listening")
            fixture.controller.togglePause()
            check(!fixture.controller.allowsManualAnswerGeneration, "A paused Cloud Live connection still owns its answer stream")
            fixture.controller.stop()
            check(!fixture.controller.allowsManualAnswerGeneration, "Block manual answers during session cleanup")
            await fixture.controller.waitUntilSettled()
            check(fixture.controller.allowsManualAnswerGeneration, "Restore manual questions after session cleanup")
            fixture.controller.beginShutdown()
            check(!fixture.controller.allowsManualAnswerGeneration, "Permanent shutdown must reject manual answer requests")
        }

        let local = SessionFixture()
        local.configuration.answeringMode = .localSTT
        let capture = SessionSuspension()
        local.captureGates = [capture]
        local.controller.start()
        await waitUntil({ capture.isWaiting }, "Suspend Local STT startup before testing manual answers")
        check(!local.controller.allowsManualAnswerGeneration, "Block manual answers during Local STT startup")
        capture.resume()
        await local.controller.waitUntilSettled()
        check(local.controller.allowsManualAnswerGeneration, "Local STT can accept manual questions while listening")
        local.controller.togglePause()
        check(local.controller.allowsManualAnswerGeneration, "Local STT can accept manual questions while paused")
        local.controller.beginShutdown()
        check(!local.controller.allowsManualAnswerGeneration, "Shutdown immediately blocks manual questions in Local STT")
        await local.controller.waitUntilSettled()
        check(!local.controller.allowsManualAnswerGeneration && local.captureResources == 0, "Keep manual questions blocked after shutdown cleanup")

        // OpenRouter allows manual answers while listening and updates openRouterModelName in place without capture restart
        let openRouterFixture = SessionFixture()
        openRouterFixture.configuration.aiProvider = .openRouter
        openRouterFixture.configuration.openRouterAPIKey = "fixture-openrouter-key"
        openRouterFixture.configuration.openRouterModelName = "openrouter/auto"
        openRouterFixture.controller.start()
        await openRouterFixture.controller.waitUntilSettled()
        let orGeneration = openRouterFixture.controller.generation
        check(openRouterFixture.controller.allowsManualAnswerGeneration, "OpenRouter allows manual and detected questions while listening")
        openRouterFixture.configuration.openRouterModelName = "anthropic/claude-3.7-sonnet"
        openRouterFixture.controller.configurationChanged()
        await openRouterFixture.controller.waitUntilSettled()
        check(openRouterFixture.controller.generation == orGeneration && openRouterFixture.captureStarts.count == 1, "Updating openRouterModelName keeps active OpenRouter capture running without restart")
        check(openRouterFixture.controller.activeConfiguration?.openRouterModelName == "anthropic/claude-3.7-sonnet", "Store updated openRouterModelName in activeConfiguration")
        await openRouterFixture.stopAndCheck()
    }

    @MainActor
    private static func testStoppingStandaloneAnswer() async {
        let fixture = SessionFixture()
        let generation = fixture.controller.generation
        fixture.beginStandaloneAnswer()
        fixture.controller.stop()
        await fixture.controller.waitUntilSettled()
        check(!fixture.engineActive && fixture.isPaused, "Stop cancels a standalone answer even when capture is stopped")
        check(fixture.controller.phase == .stopped && fixture.controller.generation == generation, "Canceling a standalone answer must preserve stopped capture state")
        check(fixture.captureStarts.isEmpty && fixture.authorizations.isEmpty && fixture.captureResources == 0, "Canceling a standalone answer must not start capture or request device access")
    }

    @MainActor
    private static func testStopClearsStaleErrorsAcrossSignOutAndStoppingRace() async {
        // 1. Account A fails into .stopped with lastError; explicit stop() on sign-out must clear lastError.
        let stoppedFixture = SessionFixture()
        stoppedFixture.authorizationError = SessionFixtureError.permissionDenied
        stoppedFixture.controller.start()
        await stoppedFixture.controller.waitUntilSettled()
        check(stoppedFixture.controller.phase == .stopped && stoppedFixture.controller.lastError != nil, "Record Account A startup error while stopped")
        stoppedFixture.controller.stop()
        check(stoppedFixture.controller.phase == .stopped && stoppedFixture.controller.lastError == nil, "Explicit stop() while stopped clears stale lastError")
        check(
            stoppedFixture.publishedEvents.last?.phase == .stopped && stoppedFixture.publishedEvents.last?.error == nil,
            "Explicit stop() while stopped publishes a clean (.stopped, nil) state event"
        )

        // 2. Account A fails mid-session and suspends in .stopping; explicit stop() on sign-out must
        // clear lastError immediately and suppress the pending failure task from republishing Account A's error.
        let raceFixture = SessionFixture()
        raceFixture.controller.start()
        await raceFixture.controller.waitUntilSettled()
        let cleanup = SessionSuspension()
        raceFixture.cleanupGates = [cleanup]
        raceFixture.controller.captureFailed(SessionFixtureError.captureFailed)
        await waitUntil({ cleanup.isWaiting }, "Suspend capture cleanup after runtime failure")
        check(raceFixture.controller.phase == .stopping && raceFixture.controller.lastError != nil, "Capture failure transitions to .stopping with Account A's error")

        let eventCountBeforeSignOutStop = raceFixture.publishedEvents.count
        raceFixture.controller.stop()
        check(
            raceFixture.controller.phase == .stopping && raceFixture.controller.lastError == nil,
            "Explicit stop() during .stopping clears lastError immediately"
        )
        raceFixture.owner = UUID()
        cleanup.resume()
        await raceFixture.controller.waitUntilSettled()
        let eventsAfterStop = Array(raceFixture.publishedEvents.dropFirst(eventCountBeforeSignOutStop))
        check(
            raceFixture.controller.phase == .stopped
                && raceFixture.controller.lastError == nil
                && eventsAfterStop.allSatisfy { $0.error == nil }
                && eventsAfterStop.last?.phase == .stopped,
            "Pending failure cleanup must not republish Account A's stale error after sign-out stop()"
        )

        // 3. Startup capture failure after owner change must not publish Account A's error to Account B.
        let ownerSwitchFixture = SessionFixture()
        let capture = SessionSuspension()
        ownerSwitchFixture.captureGates = [capture]
        ownerSwitchFixture.controller.start()
        await waitUntil({ capture.isWaiting }, "Suspend capture startup before owner switch")
        ownerSwitchFixture.owner = UUID()
        capture.resume(throwing: SessionFixtureError.captureFailed)
        await ownerSwitchFixture.controller.waitUntilSettled()
        check(
            ownerSwitchFixture.controller.phase == .stopped && ownerSwitchFixture.controller.lastError == nil,
            "Startup failure after owner switch must not expose previous account's error"
        )
    }
}

import AppKit
import AVFoundation
import Speech

@MainActor
private final class SessionRuntime {
    weak var controller: ListeningSessionController?
    var consentedOwner: UUID?
}

private struct SessionStartError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

extension ListeningSessionController {
    /// The production adapter. Tests construct controllers with offline dependencies.
    public static let shared: ListeningSessionController = {
        let runtime = SessionRuntime()
        let controller = ListeningSessionController(dependencies: .init(
            ownerSessionID: {
                AuthManager.shared.isAuthenticated ? AuthManager.shared.sessionID : nil
            },
            configuration: {
                let state = AppState.shared
                return ListeningSessionConfiguration(
                    audioSource: state.audioSource,
                    answeringMode: state.answeringMode,
                    aiProvider: state.aiProvider,
                    geminiAPIKey: state.apiKey,
                    openAIAPIKey: state.openAIApiKey,
                    openRouterAPIKey: state.openRouterApiKey,
                    geminiLiveModel: state.geminiLiveModel,
                    openAIModelName: state.openAIModelName,
                    openRouterModelName: state.openRouterModelName,
                    restModelName: state.modelName
                )
            },
            authorize: { configuration in
                let generation = runtime.controller?.generation
                let owner = AuthManager.shared.sessionID
                @MainActor func checkRequest() throws {
                    guard runtime.controller?.desiredRunning == true,
                          runtime.controller?.generation == generation,
                          AuthManager.shared.isAuthenticated,
                          AuthManager.shared.sessionID == owner else { throw CancellationError() }
                }
                try checkRequest()
                let key: String
                if configuration.aiProvider == .openRouter {
                    key = configuration.openRouterAPIKey
                } else if configuration.answeringMode == .localSTT || configuration.aiProvider == .gemini {
                    key = configuration.geminiAPIKey
                } else {
                    key = configuration.openAIAPIKey
                }
                guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw SessionStartError(message: "Add the required API key in Settings before you start listening.")
                }
                if runtime.consentedOwner != owner {
                    let alert = NSAlert()
                    alert.messageText = "Start listening with MyCluely?"
                    alert.informativeText = "MyCluely captures the selected microphone or system audio. Cloud Live streams audio to the selected AI provider (Gemini or OpenAI). Local STT transcribes on-device and sends detected questions to your selected provider (Gemini or OpenRouter). Obtain consent from everyone whose speech you capture."
                    alert.addButton(withTitle: "Start Listening")
                    alert.addButton(withTitle: "Cancel")
                    guard alert.runModal() == .alertFirstButtonReturn else { throw CancellationError() }
                    try checkRequest()
                    runtime.consentedOwner = owner
                }
                if configuration.audioSource != .systemAudio {
                    let allowed = await MicrophoneCapture.requestMicrophonePermission()
                    try checkRequest()
                    guard allowed else {
                        throw SessionStartError(message: "Allow Microphone access in System Settings to use this audio source.")
                    }
                }
                if configuration.audioSource != .microphone {
                    if !SystemAudioCapture.hasScreenRecordingPermission() {
                        SystemAudioCapture.requestScreenRecordingPermission()
                        try checkRequest()
                        guard SystemAudioCapture.hasScreenRecordingPermission() else {
                            throw SessionStartError(message: "Allow Screen & System Audio Recording in System Settings to capture system audio.")
                        }
                    }
                }
                if configuration.answeringMode == .localSTT || configuration.aiProvider == .openRouter {
                    try checkRequest()
                    guard SpeechTranscriber.shared.isOnDeviceRecognitionAvailable else {
                        throw SessionStartError(message: "On-device speech recognition is unavailable for this language. Use Cloud Live or change the system language.")
                    }
                    let status = SFSpeechRecognizer.authorizationStatus() == .notDetermined
                        ? await SpeechTranscriber.requestAuthorization() : SFSpeechRecognizer.authorizationStatus()
                    try checkRequest()
                    guard status == .authorized else {
                        throw SessionStartError(message: "Allow Speech Recognition in System Settings to use Local STT.")
                    }
                }
            },
            startCapture: { source in
                guard let controller = runtime.controller, let owner = controller.ownerSessionID else {
                    throw CancellationError()
                }
                let generation = controller.generation
                AudioManager.shared.onAudioBuffer = { buffer in
                    Task { @MainActor in
                        guard runtime.controller?.canForwardAudio(generation: generation, ownerSessionID: owner) == true else { return }
                        let state = AppState.shared
                        if state.answeringMode == .liveStreaming && state.aiProvider != .openRouter {
                            switch state.aiProvider {
                            case .gemini: GeminiLiveClient.shared.appendAudioBuffer(buffer)
                            case .openAI: OpenAILiveClient.shared.appendAudioBuffer(buffer)
                            case .openRouter: SpeechTranscriber.shared.appendAudioBuffer(buffer)
                            }
                        } else { SpeechTranscriber.shared.appendAudioBuffer(buffer) }
                    }
                }
                AudioManager.shared.onCaptureFailure = { error in
                    Task { @MainActor in
                        guard runtime.controller?.isCurrentSession(generation: generation, ownerSessionID: owner) == true else { return }
                        runtime.controller?.captureFailed(error)
                    }
                }
                try await AudioManager.shared.start(source: source)
            },
            stopCapture: {
                AudioManager.shared.onAudioBuffer = nil
                AudioManager.shared.onCaptureFailure = nil
                SpeechTranscriber.shared.onFailure = nil
                GeminiLiveClient.shared.onPermanentFailure = nil
                OpenAILiveClient.shared.onPermanentFailure = nil
                await AudioManager.shared.stop()
            },
            startEngine: { configuration in
                GeminiLiveClient.shared.shouldSpeakAnswers = AppState.shared.speakAnswersAloud
                OpenAILiveClient.shared.shouldSpeakAnswers = AppState.shared.speakAnswersAloud
                let generation = runtime.controller?.generation
                let owner = runtime.controller?.ownerSessionID
                if configuration.answeringMode == .liveStreaming && configuration.aiProvider != .openRouter {
                    switch configuration.aiProvider {
                    case .gemini:
                        if let generation, let owner {
                            GeminiLiveClient.shared.onPermanentFailure = { error in
                                Task { @MainActor in
                                    guard runtime.controller?.isCurrentSession(generation: generation, ownerSessionID: owner) == true else { return }
                                    runtime.controller?.captureFailed(error)
                                }
                            }
                            GeminiLiveClient.shared.start(configuration: configuration, ownerSessionID: owner)
                        } else {
                            GeminiLiveClient.shared.start()
                        }
                    case .openAI:
                        if let generation, let owner {
                            OpenAILiveClient.shared.onPermanentFailure = { error in
                                Task { @MainActor in
                                    guard runtime.controller?.isCurrentSession(generation: generation, ownerSessionID: owner) == true else { return }
                                    runtime.controller?.captureFailed(error)
                                }
                            }
                            OpenAILiveClient.shared.start(configuration: configuration, ownerSessionID: owner)
                        } else {
                            OpenAILiveClient.shared.start()
                        }
                    case .openRouter: break
                    }
                } else {
                    if let generation, let owner {
                        SpeechTranscriber.shared.onFailure = { error in
                            Task { @MainActor in
                                guard runtime.controller?.isCurrentSession(generation: generation, ownerSessionID: owner) == true else { return }
                                runtime.controller?.captureFailed(error)
                            }
                        }
                    }
                    SpeechTranscriber.shared.start()
                    if configuration.aiProvider == .openRouter {
                        AppState.shared.liveStreamingStatus = "OpenRouter Active"
                    } else {
                        AppState.shared.liveStreamingStatus = "Local STT Active"
                    }
                }
            },
            stopEngines: {
                AnswerService.shared.cancelAll()
                GeminiLiveClient.shared.onPermanentFailure = nil
                OpenAILiveClient.shared.onPermanentFailure = nil
                if var item = AppState.shared.activeQA, item.status == .generating {
                    item.status = .error("The answer request stopped before it completed.")
                    AppState.shared.activeQA = item
                }
                SpeechTranscriber.shared.stop()
                GeminiLiveClient.shared.stop()
                OpenAILiveClient.shared.stop()
            },
            setPaused: { paused in
                AudioManager.shared.isPaused = paused
                GeminiLiveClient.shared.setPaused(paused)
                OpenAILiveClient.shared.setPaused(paused)
                if paused { AppState.shared.audioLevel = 0 }
            },
            stateChanged: { phase, error in
                let state = AppState.shared
                let wasListening = state.isListening
                state.isListening = phase == .listening || phase == .paused
                state.isPaused = phase == .paused
                state.permissionMessage = error
                if phase == .listening && (!wasListening || state.sessionStartedAt == nil) {
                    state.sessionStartedAt = Date()
                }
                if phase == .stopping || phase == .starting {
                    if var item = state.activeQA, item.status == .generating || item.status == .detecting {
                        item.status = .error("The session stopped or changed before the answer completed.")
                        state.activeQA = item
                    }
                }
                if phase == .stopped {
                    state.audioLevel = 0
                    state.sessionStartedAt = nil
                    state.liveStreamingStatus = "Inactive"
                }
            }
        ))
        runtime.controller = controller
        return controller
    }()
}

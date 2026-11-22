# Session Handoff

## Context & Current Task
- **Branch**: `main`
- **Current Task**: Firebase Authentication and Cloud Firestore encrypted credential storage (zero macOS Keychain usage), OpenAI `gpt-live-1.1` default model update, OpenRouter provider with grouped Model Picker, provider-scoped Settings UI, and web-grounded / anti-refusal answer improvements across all providers.

## Completed Work
- **Firebase Auth & Cloud Firestore Encrypted Credentials (Zero Keychain)**:
  - Replaced local Keychain persistence with [Sources/Auth/FirebaseBackendService.swift](Sources/Auth/FirebaseBackendService.swift), encrypting Gemini, OpenAI, and OpenRouter API keys via AES-GCM-256 (`HKDF<SHA256>`) stored exclusively in Cloud Firestore and kept in memory only for the active session.
  - Updated [Sources/Auth/AuthManager.swift](Sources/Auth/AuthManager.swift), [Sources/Auth/AuthStorage.swift](Sources/Auth/AuthStorage.swift), [Sources/Auth/AuthModels.swift](Sources/Auth/AuthModels.swift), [Sources/Auth/GoogleOAuthService.swift](Sources/Auth/GoogleOAuthService.swift), and [Sources/AI/KeychainHelper.swift](Sources/AI/KeychainHelper.swift) to eliminate `Security.framework` / `SecItem*` linkage across [Scripts/build.sh](Scripts/build.sh), [Scripts/test_security.sh](Scripts/test_security.sh), [Scripts/preview_native.sh](Scripts/preview_native.sh), and [Scripts/verify_auth.sh](Scripts/verify_auth.sh).
  - Configured project backend in [firebase.json](firebase.json), [.firebaserc](.firebaserc), [firestore.rules](firestore.rules), and [firestore.indexes.json](firestore.indexes.json).
- **AI Providers, Model Updates & Settings UI**:
  - Updated default OpenAI Live streaming model to `gpt-live-1.1` (with `gpt-realtime-2.1` fallback) across [Sources/AI/OpenAILiveClient.swift](Sources/AI/OpenAILiveClient.swift), [Sources/Model/AppState.swift](Sources/Model/AppState.swift), documentation, and [landing-page/](landing-page/).
  - Added **OpenRouter** (`AIProvider.openRouter`) wired through [Sources/Speech/SpeechTranscriber.swift](Sources/Speech/SpeechTranscriber.swift), [Sources/AI/AnswerService.swift](Sources/AI/AnswerService.swift), [Sources/Model/ListeningSessionController.swift](Sources/Model/ListeningSessionController.swift), and [Sources/App/ListeningSessionRuntime.swift](Sources/App/ListeningSessionRuntime.swift).
  - Simplified provider labels to `Gemini`, `OpenAI`, and `OpenRouter`, added a grouped **Model Picker** dropdown + custom model ID input under OpenRouter (including Web Search `:online` / Perplexity Sonar presets), and scoped `API CREDENTIALS` to display only the active provider's key row in [Sources/UI/SettingsPopoverView.swift](Sources/UI/SettingsPopoverView.swift).
- **Web Grounding & Answer Quality Across Providers**:
  - Updated shared instructions in [Sources/AI/AnswerService.swift](Sources/AI/AnswerService.swift) (`buildSystemPrompt(isLiveAudioStream:)`) across Gemini REST, Gemini Live, OpenAI Live, and OpenRouter REST to enforce concrete facts, compact bullet points, and anti-refusal behavior.
  - Enabled Google Search grounding (`googleSearch`) in [Sources/AI/AnswerService.swift](Sources/AI/AnswerService.swift) and [Sources/AI/GeminiLiveClient.swift](Sources/AI/GeminiLiveClient.swift), keeping `googleSearch` active when `gemini-3.8-live` retries setup without `thinkingConfig`.
- **Window Lifecycle, Audio Capture, Packaging & Companion Web Portal**:
  - Retained full audio mixing, `QuestionDetector`, standard macOS window lifecycle ([Sources/UI/AppWindowCoordinator.swift](Sources/UI/AppWindowCoordinator.swift), [Sources/UI/FloatingHUDWindow.swift](Sources/UI/FloatingHUDWindow.swift)), native `AppIcon.icns`, and updated tests in [Tests/](Tests/).

## Verification & Test Coverage
- **Pre-Commit Gate (`Scripts/check.sh`)**: Compiles and executes offline unit suites (`Scripts/test_security.sh`) covering auth, Firebase AES-GCM encryption/sync, OpenAI/Gemini Live payloads, `QuestionDetector`, `AudioBufferConverter`, `AudioManager`, async epochs, `AnswerService` lifecycle (Gemini + OpenRouter), `ListeningSessionController`, and `AppState` presentation under `-warnings-as-errors`, builds and signs `build/MyCluely.app`, and runs `Scripts/security_scan.py`.
- **Visual Preview (`Scripts/preview_native.sh`)**: Renders native views (`live-default`, `live-minimum`, `recent-answers`, `settings`, `settings-openrouter`, `hud-full`, `hud-pill`, `api-key`, `sign-in`) in [Tests/NativePreview.swift](Tests/NativePreview.swift).

## Remaining Work / Next Steps
- Review repository history or push `main` to remote when ready.
- Optionally run `npm install && npm run lint && npm run build` inside `landing-page/` in a networked environment to validate web build output locally.

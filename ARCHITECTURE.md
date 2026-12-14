# ARCHITECTURE.md

Implemented runtime architecture, module boundaries, concurrency contracts, and compilation pipeline for **MyCluely**.

---

## 1. System Overview & Runtime Entrypoint

**MyCluely** is a native Swift 6 macOS 14+ application for real-time audio transcription and AI question answering, accompanied by Firebase Auth/Firestore configuration ([firebase.json](firebase.json), [firestore.rules](firestore.rules)) and a standalone Next.js showcase in [landing-page/](landing-page/). The native app links directly against Apple system frameworks (`Foundation`, `AppKit`, `SwiftUI`, `AVFoundation`, `ScreenCaptureKit`, `Speech`, `CoreMedia`, `CryptoKit`, `AuthenticationServices`, and `Carbon`) without linking `Security.framework` / macOS Keychain, and without Electron or external Swift package dependencies.

Execution starts at [Sources/App/Main.swift](Sources/App/Main.swift):

1. `MyCluelyApp.main()` attaches an instance of [AppDelegate](Sources/App/AppDelegate.swift) to `NSApplication.shared` and enters `NSApplicationMain`.
2. `AppDelegate.applicationDidFinishLaunching(_:)` sets `NSApp.setActivationPolicy(.regular)`, wires callbacks between [AppState.shared](Sources/Model/AppState.swift), [AuthManager.shared](Sources/Auth/AuthManager.swift), and [ListeningSessionController.shared](Sources/Model/ListeningSessionController.swift), installs the main menu bar and `NSStatusItem` (`ear.and.waveform`), opens the retained Main window via [AppWindowCoordinator](Sources/UI/AppWindowCoordinator.swift), and registers Carbon global hotkeys (`Cmd+Shift+P`, `Cmd+Shift+H`) alongside a local `NSEvent` key monitor.
3. No audio hardware or AI network connection starts at launch, sign-in, or window reopen; capture begins only when the authenticated user triggers an explicit **Start** action routed through `ListeningSessionController`.

---

## 2. Subsystem Ownership & Source Map

| Subsystem | Files | Owned Responsibilities |
| --- | --- | --- |
| **App Lifecycle & Wiring** | [Main.swift](Sources/App/Main.swift), [AppDelegate.swift](Sources/App/AppDelegate.swift), [ListeningSessionRuntime.swift](Sources/App/ListeningSessionRuntime.swift) | Process startup, Dock/menu/status bar integration, global/local shortcuts, graceful async termination (`terminateLater`), and production `ListeningSessionController.Dependencies` binding. |
| **Session & Presentation State** | [ListeningSessionController.swift](Sources/Model/ListeningSessionController.swift), [AppState.swift](Sources/Model/AppState.swift), [QAItem.swift](Sources/Model/QAItem.swift) | Serialized session state machine (`Phase`), owner/generation fencing, `@MainActor` observable UI state, in-memory Q&A history (max 30 items), and non-sensitive `UserDefaults` settings. |
| **Windowing & Views** | [AppWindowCoordinator.swift](Sources/UI/AppWindowCoordinator.swift), [FloatingHUDWindow.swift](Sources/UI/FloatingHUDWindow.swift), [MainWindowView.swift](Sources/UI/MainWindowView.swift), [RecentAnswersView.swift](Sources/UI/RecentAnswersView.swift), [FloatingHUDShowcaseView.swift](Sources/UI/FloatingHUDShowcaseView.swift), [PreferencesVaultView.swift](Sources/UI/PreferencesVaultView.swift), [SettingsWindowView.swift](Sources/UI/SettingsWindowView.swift), [FloatingHUDView.swift](Sources/UI/FloatingHUDView.swift), [QuestionAnswerCard.swift](Sources/UI/QuestionAnswerCard.swift), [TranscriptLiveView.swift](Sources/UI/TranscriptLiveView.swift), [AuthView.swift](Sources/UI/AuthView.swift), [GoogleSignInSheet.swift](Sources/UI/GoogleSignInSheet.swift), [ApiKeyPromptView.swift](Sources/UI/ApiKeyPromptView.swift), [SettingsPopoverView.swift](Sources/UI/SettingsPopoverView.swift), [Theme.swift](Sources/UI/Theme.swift) | Retained dark-mode standard Main and Settings `NSWindow`s, 4-destination workspace (`Live Session`, `Recent Answers`, `Floating HUD View`, `Settings`), optional non-activating floating `NSPanel` HUD with dynamic `sizeThatFits` measurement and runtime stealth/anchor controls, Stitch Precision Dark design tokens, Markdown code-block rendering, and shared onboarding/settings forms. |
| **Audio Capture & Mixing** | [AudioManager.swift](Sources/Audio/AudioManager.swift), [AudioBufferConverter.swift](Sources/Audio/AudioBufferConverter.swift), [MicrophoneCapture.swift](Sources/Audio/MicrophoneCapture.swift), [SystemAudioCapture.swift](Sources/Audio/SystemAudioCapture.swift) | `AVAudioEngine` mic tap with route-change recovery, driverless `ScreenCaptureKit` system audio capture, deep-copied `CMBlockBuffer` resampling to 16 kHz mono `Float32`, real-time `System + Mic` ring-buffer mixing, and decaying RMS level metering. |
| **Local Speech & Question Parsing** | [SpeechTranscriber.swift](Sources/Speech/SpeechTranscriber.swift), [QuestionDetector.swift](Sources/Speech/QuestionDetector.swift) | Strictly on-device `SFSpeechRecognizer` dictation with `en-US` fallback, seamless ~60s task rollover, abbreviation/decimal-safe sentence splitting, interrogative/imperative classification, and silence debouncing. |
| **AI Streaming & REST Clients** | [GeminiLiveClient.swift](Sources/AI/GeminiLiveClient.swift), [OpenAILiveClient.swift](Sources/AI/OpenAILiveClient.swift), [AnswerService.swift](Sources/AI/AnswerService.swift), [AsyncOperationEpoch.swift](Sources/AI/AsyncOperationEpoch.swift) | Bi-directional WebSocket audio/text streaming (Gemini 4 Live with `googleSearch` grounding & OpenAI `gpt-live-1.1`), 16 kHz to 24 kHz linear upsampling for OpenAI, spoken audio playback (`AVAudioPlayerNode`), cascading Gemini REST (with `googleSearch`) and OpenRouter Chat Completions fallback, and lock-guarded async epoch invalidation. |
| **Authentication & Credential Vault** | [AuthManager.swift](Sources/Auth/AuthManager.swift), [FirebaseBackendService.swift](Sources/Auth/FirebaseBackendService.swift), [AuthStorage.swift](Sources/Auth/AuthStorage.swift), [AuthModels.swift](Sources/Auth/AuthModels.swift), [GoogleOAuthService.swift](Sources/Auth/GoogleOAuthService.swift), [KeychainHelper.swift](Sources/AI/KeychainHelper.swift) | Firebase Auth (Email/Password & Google IdP), Cloud Firestore `users/{uid}` encrypted credentials (`AES-GCM` via `HKDF<SHA256>`) and settings sync (`mycluely-store`), Google OAuth 2.0 PKCE via `ASWebAuthenticationSession`, PBKDF2-HMAC-SHA256 offline fallback, and zero-Keychain `CredentialStore`. |
| **Build, Packaging & Firebase/Web** | [Scripts/build.sh](Scripts/build.sh), [Scripts/check.sh](Scripts/check.sh), [Scripts/test_security.sh](Scripts/test_security.sh), [Scripts/verify_auth.sh](Scripts/verify_auth.sh), [Scripts/security_scan.py](Scripts/security_scan.py), [Resources/](Resources/), [firebase.json](firebase.json), [firestore.rules](firestore.rules), [landing-page/](landing-page/) | Direct `swiftc` compilation, `/private/tmp` bundle assembly, Hardened Runtime signing, offline test runners, binary Keychain audit, redacted secret scanning, Firestore security rules, and the companion Next.js web application. |

---

## 3. End-to-End Runtime Data Flow

```mermaid
flowchart TD
    subgraph Capture ["1. Audio Capture & Resampling"]
        MIC["MicrophoneCapture (AVAudioEngine)"] --> CONV_M["AudioBufferConverter (16kHz Mono Float32 + RMS)"]
        SYS["SystemAudioCapture (ScreenCaptureKit SCStream)"] --> CONV_S["AudioBufferConverter (CMBlockBuffer Copy + 16kHz Mono)"]
        CONV_M --> AM["AudioManager (Single Source or 1.0x Ring-Buffer Mixer)"]
        CONV_S --> AM
    end

    subgraph Gate ["2. Session & Generation Fence"]
        AM -->|"Decaying RMS Level"| STATE["AppState (@MainActor ObservableObject)"]
        AM -->|"16kHz PCM Buffer"| CTRL{"ListeningSessionController.canForwardAudio"}
        AUTH["AuthManager + FirebaseBackendService (Firestore AES-GCM)"] -->|"ownerSessionID + In-Memory Provider Keys"| CTRL
    end

    subgraph CloudLive ["3A. 24/7 Cloud Live Mode (WebSockets)"]
        CTRL -->|"AnsweringMode.liveStreaming"| PROV{"AIProvider"}
        PROV -->|"Gemini"| GLC["GeminiLiveClient (16kHz Int16 100ms Chunks)"]
        GLC <-->|"x-goog-api-key + googleSearch / BidiGenerateContent"| GEMINI_WS["Gemini 4 Live API"]
        PROV -->|"OpenAI"| OLC["OpenAILiveClient (16kHz -> 24kHz Linear Upsample)"]
        OLC <-->|"Authorization Header / v1/realtime"| OPENAI_WS["OpenAI Live API (gpt-live-1.1 / realtime-2.1)"]
        GLC -->|"Live Transcript & Streaming QAItem"| STATE
        OLC -->|"Live Transcript & Streaming QAItem"| STATE
    end

    subgraph LocalSTT ["3B. Local STT + Fast REST / OpenRouter Mode"]
        CTRL -->|"AnsweringMode.localSTT or AIProvider.openRouter"| STT["SpeechTranscriber (On-Device SFSpeechRecognizer)"]
        STT -->|"Rolling 800-Char Transcript"| STATE
        STT -->|"Partial & Final Hypotheses"| QD["QuestionDetector (Syntax Rules + 1.1s Debounce)"]
        QD -->|"Detected Question"| ANS["AnswerService (600-Char Context + REST Fallback)"]
        ANS <-->|"x-goog-api-key + googleSearch / generateContent"| GEMINI_REST["Gemini 3.8 Flash -> Flash-Lite -> Pro"]
        ANS <-->|"Authorization Bearer / chat/completions"| OPENROUTER_REST["OpenRouter (Preferred Model -> Auto/Mini/Claude)"]
        ANS -->|"Completed or Error QAItem"| STATE
    end

    subgraph UI ["4. Native Presentation Surfaces"]
        STATE --> MAIN["MainWindowView (Live Session, Recent Answers, HUD View, Settings)"]
        STATE --> SETTINGS["SettingsWindowView / PreferencesVaultView (BYOK Vault & Models)"]
        STATE --> HUD["FloatingHUDWindow (440pt Full / 340x52pt Pill NSPanel)"]
        STATE --> MENU["AppDelegate NSStatusItem & Main Menu"]
    end
```

---

## 4. Core Subsystems & Boundary Contracts

### 4.1 Session State Machine & Concurrency Fencing

[ListeningSessionController](Sources/Model/ListeningSessionController.swift) is the single `@MainActor` authority over session lifecycle (`stopped`, `starting`, `listening`, `paused`, `stopping`). Production adapters are injected in [ListeningSessionRuntime.swift](Sources/App/ListeningSessionRuntime.swift), while unit tests inject deterministic mocks without touching hardware or Keychain.

Key safety invariants:

- **Serialized lifecycle queue:** Every `start()` and `stop()` chains onto `previous = lifecycleTask` so a partial hardware start always finishes `stopCapture()` before a replacement session starts.
- **Generation + owner fencing:** Every transition increments a wrapping `UInt64` `generation` counter and binds `ownerSessionID: UUID` from `AuthManager`. Audio callbacks hop to `@MainActor` and check `canForwardAudio(generation:ownerSessionID:)`, ensuring stale audio buffers or post-logout callbacks are dropped immediately.
- **Immutable configuration snapshots:** `scheduleStart` captures an immutable `ListeningSessionConfiguration` value and passes it directly into `GeminiLiveClient.start(configuration:ownerSessionID:)` and `OpenAILiveClient.start(configuration:ownerSessionID:)` so mid-flight UI edits cannot mutate an in-progress permission check or require synchronous main-thread reads from background queues. `configurationChanged()` uses `operationallyEqual(_:_:)` so changing `restModelName` updates the active configuration in place without restarting audio capture, whereas changing audio source, mode, provider, API key, or live socket model triggers a clean restart.
- **Live socket failure propagation:** Permanent Cloud Live WebSocket errors (`401`/`403`, missing model, or exhausted 3-attempt reconnect budget) invoke `onPermanentFailure` -> `ListeningSessionController.captureFailed(_:)`, tearing down microphone/`ScreenCaptureKit` capture cleanly instead of leaving orphaned capture running.
- **Lock-guarded engine epochs:** Network and audio clients run on dedicated serial `DispatchQueue`s (`com.mycluely.geminilive`, `com.mycluely.openailive`) coordinated by [AsyncOperationEpoch](Sources/AI/AsyncOperationEpoch.swift), an `NSLock`-protected UUID token that invalidates in-flight WebSocket callbacks synchronously before queued teardown blocks execute.
- **Graceful app termination:** `AppDelegate.applicationShouldTerminate(_:)` calls `session.beginShutdown()` (permanently closing the start gate) and returns `.terminateLater` until `session.waitUntilSettled()` finishes releasing `SCStream`/`AVAudioEngine` and `AuthManager.shared.waitForPendingCloudSync(timeoutSeconds:)` flushes any in-flight Firestore credential/preference write.

### 4.2 Audio Capture, Conversion & Real-Time Mixing

All downstream speech and AI engines consume a uniform **16,000 Hz, 1-channel (mono), non-interleaved `Float32`** `AVAudioPCMBuffer` stream:

1. **Microphone capture ([MicrophoneCapture.swift](Sources/Audio/MicrophoneCapture.swift)):** Installs a 1,024-frame tap on `AVAudioEngine.inputNode` and observes `.AVAudioEngineConfigurationChange` on a dedicated serial queue to seamlessly rebuild the tap when headphones or USB microphones connect/disconnect.
2. **System audio capture ([SystemAudioCapture.swift](Sources/Audio/SystemAudioCapture.swift)):** Preflights `CGPreflightScreenCaptureAccess()` and configures `SCStream` with `capturesAudio = true`, `sampleRate = 16000`, `channelCount = 1`, and `excludesCurrentProcessAudio = true` (preventing acoustic feedback when `speakAnswersAloud` is enabled). Video frames are configured at a minimal `2x2` @ 1 fps stub required by `SCStreamConfiguration` and ignored in `stream(_:didOutputSampleBuffer:of:)`.
3. **Memory-safe conversion ([AudioBufferConverter.swift](Sources/Audio/AudioBufferConverter.swift)):** Extracts `AudioBufferList` via `CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer`, deep-copies sample bytes into an owned `AVAudioPCMBuffer` inside `withExtendedLifetime(retainedBlock)` to prevent dangling `CMBlockBuffer` pointers, downmixes multi-channel audio via `AVAudioConverter`, and computes a strided RMS level scaled to $[0.0, 1.0]$.
4. **Dual-source mixing ([AudioManager.swift](Sources/Audio/AudioManager.swift)):**
   - In `.microphone` or `.systemAudio` mode, converted buffers forward directly.
   - In `.both` (`System + Mic`) mode, system audio samples push into a 4,800-frame (`300 ms` @ 16 kHz) `FloatRingBuffer`. Each incoming microphone buffer pops matching system frames and mixes them at unity gain clamped to $[-1.0, 1.0]$. If microphone delivery stalls beyond `180 ms` (`micStallThreshold`), a scheduled drain task on `mixerQueue` flushes buffered system audio so system transcription never starves.
   - Audio level meters hold peak amplitude for `50 ms`, decay exponentially over a `250 ms` window, immediately zeroing on pause or stop, and throttle `AppState.audioLevel` UI updates to ~22 Hz (`45 ms` / `0.015` delta) while keeping raw `onAudioLevelChange` callbacks unthrottled for deterministic tests.

### 4.3 Answering Pipelines

#### Mode A: 24/7 Cloud Live (`AnsweringMode.liveStreaming`)

- **Google Gemini Live ([GeminiLiveClient.swift](Sources/AI/GeminiLiveClient.swift)):**
  - Connects via `URLSessionWebSocketTask` (`URLSessionConfiguration.ephemeral`) to `BidiGenerateContent` authenticating with the `x-goog-api-key` HTTP header, sending UTF-8 JSON `.string` frames and stamping resolved `providerLabel`/`sourceLabel` metadata on every `QAItem`.
  - Quantizes 16 kHz `Float32` samples to little-endian `Int16` PCM, buffering up to `1 s` (`32,000` bytes) during handshake and flushing `100 ms` (`3,200`-byte) base64 chunks once setup completes.
  - Supports `gemini-4-live` (default, with automatic `gemini-3.8-live` 404 fallback) and `gemini-3.8-live-extended-thinking` (`thinkingBudget: 2048`), attaches `"tools": [["googleSearch": [:]]]` and `AnswerService.buildSystemPrompt(isLiveAudioStream: true)`, supports typed follow-up prompts (`sendTextPrompt(_:qaID:)`), and separates two-stage setup retry (`FailureAction.retryWithoutThinkingConfig` keeps `googleSearch` active; `FailureAction.retryWithoutGoogleSearch` strips `tools` only if setup still fails or rejects tools).
  - `TurnState` accumulates `inputTranscription` and `outputTranscription`, guards against duplicate `outputTranscription` + `modelTurn` text within a turn, strips internal `thought` parts, flushes trailing audio + `audioStreamEnd` on pause, handles barge-in interruptions, performs bounded exponential-backoff reconnects (max 3 attempts), and notifies `onPermanentFailure` when unrecoverable.
- **OpenAI Live ([OpenAILiveClient.swift](Sources/AI/OpenAILiveClient.swift)):**
  - Connects to `v1/realtime` with `Authorization` Bearer header and shared `AnswerService.buildSystemPrompt(isLiveAudioStream: true)` instructions, defaulting to `gpt-live-1.1` and automatically falling back to `gpt-realtime-2.1` on model-availability errors.
  - Resamples 16 kHz mono input to 24 kHz little-endian `Int16` PCM ($1.5\times$ sample count) via linear interpolation, buffering up to `1 s` (`48,000` bytes) while connecting.
  - `TurnState` supports typed follow-up prompts (`sendTextPrompt(_:qaID:)`) via pre-bound user item IDs, correlates asynchronous `input_audio_transcription.completed` events with `response.audio_transcript.delta` streams via `item_id` -> `QAItem.id` mappings, stamps `providerLabel`/`sourceLabel` on every `QAItem`, and propagates permanent failures through `onPermanentFailure`.
- **Spoken Answer Output:** Both live clients optionally play returned PCM audio deltas through an internal `AVAudioEngine` / `AVAudioPlayerNode` graph when `AppState.speakAnswersAloud` is enabled, guarding against stopped engines before scheduling buffers and cutting playback immediately on user barge-in, pause, or stop.

#### Mode B: On-Device Local STT + Fast REST & OpenRouter (`AnsweringMode.localSTT` / `AIProvider.openRouter`)

- **On-device speech recognition ([SpeechTranscriber.swift](Sources/Speech/SpeechTranscriber.swift)):** Selects `SFSpeechRecognizer` for `Locale.current` (falling back to `en-US`) and enforces `requiresOnDeviceRecognition = true`—when `AIProvider.openRouter` is active or `AnsweringMode.localSTT` is chosen, startup uses on-device speech recognition and fails explicitly if offline models are unavailable rather than streaming audio to Apple cloud servers. Automatically rolls over recognition tasks on `isFinal` or Apple's ~60-second task limit while preserving a rolling 800-character live transcript and short phrase carryover.
- **Syntactic question detection ([QuestionDetector.swift](Sources/Speech/QuestionDetector.swift)):** Splits rolling transcripts on sentence boundaries without breaking version numbers (`2.0`, `v1.2.3`), dotted identifiers (`Node.js`), or common abbreviations (`e.g.`, `vs.`). Matches explicit `?` clauses, polite imperatives (`explain`, `walk me through`, `tell me about`, `compare`, `define`), and interrogative starters (`what`, `why`, `how`, `can`, `could`, `should`, etc., excluding negative imperatives like `do not`) of at least 3 words. Partial hypotheses arm a `1.1 s` silence debounce timer (canceled if revised speech ceases to be a question), while normalized questions are deduplicated across a `20 s` window.
- **Cascading REST service ([AnswerService.swift](Sources/AI/AnswerService.swift)):** Builds shared anti-refusal factual system instructions (`buildSystemPrompt(isLiveAudioStream:)`) and sends the detected question plus up to `600` trailing characters of `liveTranscript` to either:
  - **Gemini (`AnswerBackend.gemini`):** Calls `generateContent` using `x-goog-api-key`, `maxOutputTokens: 1024`, `thinkingBudget: 0` on Flash models, and `"tools": [["googleSearch": [:]]]` (automatically retrying non-auth HTTP 400 once without tools), walking `gemini-3.8-flash` -> `gemini-3.8-flash-lite` -> `gemini-3.8-pro`.
  - **OpenRouter (`AnswerBackend.openRouter`):** Calls `https://openrouter.ai/api/v1/chat/completions` using `Authorization: Bearer`, `max_tokens: 1024`, and the user's configured `openRouterModelName` (chosen via quick presets, shared `OpenRouterModelCatalog` grouped **Model Picker** including `:online` / `perplexity/sonar*` search models, or custom slug input in [SettingsPopoverView.swift](Sources/UI/SettingsPopoverView.swift) and [PreferencesVaultView.swift](Sources/UI/PreferencesVaultView.swift)), falling back across `[preferred, "openrouter/auto", "openai/gpt-4.1-mini", "anthropic/claude-3.7-sonnet"]`. Fast-fails immediately without fallback on HTTP `401`/`403`/invalid-key errors or task cancellation. Manual answer generation is disabled while a non-OpenRouter `liveStreaming` session is active (`allowsManualAnswerGeneration`).
  - **API Key Verification:** `AnswerService.verifyAPIKey(_:provider:)` issues a lightweight header-authenticated check against Gemini, OpenAI, or OpenRouter over an ephemeral session so Settings and onboarding can verify credentials before saving or listening.

### 4.4 Window Management & Dual-Controller HUD Measurement

- **Standard Windows ([AppWindowCoordinator.swift](Sources/UI/AppWindowCoordinator.swift)):** Lazily creates and retains two standard `.darkAqua` `NSWindow` instances (`.titled`, `.closable`, `.miniaturizable`, `.resizable`):
  - **Main Window:** `1020x720` pt default (`760x520` pt min), `.fullScreenPrimary`, hosting [MainWindowView](Sources/UI/MainWindowView.swift) with a 4-destination dark sidebar (`Live Session`, [RecentAnswersView](Sources/UI/RecentAnswersView.swift), [FloatingHUDShowcaseView](Sources/UI/FloatingHUDShowcaseView.swift), and [PreferencesVaultView](Sources/UI/PreferencesVaultView.swift)) plus a live `StitchAudioRMSMeter`. Its `windowWillClose` delegate stops the listening session and hides the HUD while leaving the app active in the Dock.
  - **Settings Window:** `420x640` pt default (`400x400` pt min), hosting [SettingsWindowView](Sources/UI/SettingsWindowView.swift) / [SettingsPopoverView](Sources/UI/SettingsPopoverView.swift) (`372` pt content width) for quick `Cmd+,` access.
- **Floating HUD ([FloatingHUDWindow.swift](Sources/UI/FloatingHUDWindow.swift)):** Subclasses `NSPanel` with `.darkAqua`, `.nonactivatingPanel`, `.isFloatingPanel = true`, and `level = .floating`.
  - Uses two `NSHostingController<FloatingHUDView>` instances driven by targeted Combine publishers (excluding `$audioLevel` to avoid 60 Hz layout storms): `measurementController` (unconstrained scroll height) measures natural body height via `sizeThatFits(in:)`, clamping the scrollable viewport to `40–628` pt (`52–680` pt total panel height) at exact widths of `440` pt (Full) or `340` pt (`340x52` pt Pill) while preserving anchor alignment and clamping within the active display's `visibleFrame`.
  - `syncWindowBehavior()` dynamically observes [AppState](Sources/Model/AppState.swift) HUD controls: `hudAnchorPosition` (`Top Right`, `Top Center`, `Floating Free`), `hudBackdropOpacity` (`0.40–0.98`), `hudShowInAllSpaces` (`[.canJoinAllSpaces, .fullScreenAuxiliary]` vs `[.moveToActiveSpace]`), and `hudExcludeFromScreenShare` (`NSWindow.SharingType.none` vs `.readOnly`).
  - Hides native titlebar traffic lights, reveals authenticated sessions with `orderFrontRegardless()` (preserving keyboard focus in the user's active app), and dismisses via `orderOut(nil)` because AppKit ignores `miniaturize(nil)` on non-activating panels.

### 4.5 Authentication, Firebase Schema & Persistence Compatibility

| Store | Scope / Identifier | Persisted Data & Compatibility Rules |
| --- | --- | --- |
| **Firebase Auth & Cloud Firestore (`mycluely-store`)** | `users/{uid}` ([firebase.json](firebase.json), [firestore.rules](firestore.rules)) | Authenticated owner-only document (`request.auth.uid == userId`, list denied) storing profile metadata, synced `settings`, and `encryptedCredentials` (`geminiCiphertext`, `openaiCiphertext`, `openrouterCiphertext`, `algorithm: "aes-gcm-hkdf-sha256-v1"`). Plaintext API keys are never persisted to local disk or Firestore when Firebase mode is active. |
| **Zero-Keychain `CredentialStore`** | `UserDefaults` prefix `com.mycluely.local_session.` ([KeychainHelper.swift](Sources/AI/KeychainHelper.swift)) | Stores `AES.GCM`-sealed local session tokens (`firebase_auth_session_v1`, `active_user_email`) using a key derived via `HKDF<SHA256>` (`com.mycluely.local-session-store.v1`) and offline-only test/fallback records (`registered_accounts_v2`, `legacy_*`). Zero `Security.framework` or macOS Keychain calls exist in the app binary. |
| **`UserDefaults` Preferences** | Bundle `com.mycluely.MyCluely` | Non-sensitive preferences (`mycluely_audio_source`, `mycluely_ai_provider`, `mycluely_answering_mode`, `mycluely_gemini_live_model`, `mycluely_model_name`, `mycluely_openai_model_name`, `mycluely_openrouter_model_name`, `mycluely_auto_answer`, `mycluely_speak_answers_aloud`, `mycluely_hud_anchor_position`, `mycluely_hud_backdrop_opacity`, `mycluely_hud_show_all_spaces`, `mycluely_hud_exclude_screen_share`) scoped per account via `mycluely_acct_<sha256-prefix>_<key>` (no raw emails in plist keys), with one-time owner-claimed legacy migration and full cleanup on account deletion, plus public `mycluely_google_oauth_client_id`. |
| **Process Memory** | `AppState` & `AuthManager` (`@MainActor`) | Decrypted Gemini, OpenAI, and OpenRouter API keys (`UserProfile`), `liveTranscript`, `activeQA`, and `history` (up to 30 `QAItem` records including in-memory `isBookmarked`, `providerLabel`, and `sourceLabel`). Cleared on sign-out, account switch/deletion, or quit; never written to disk. |

Security boundaries enforced in [FirebaseBackendService.swift](Sources/Auth/FirebaseBackendService.swift), [AuthStorage.swift](Sources/Auth/AuthStorage.swift), [AuthManager.swift](Sources/Auth/AuthManager.swift), and [GoogleOAuthService.swift](Sources/Auth/GoogleOAuthService.swift):

- **Firebase Auth + Firestore encrypted sync:** Email/Password sign-up/sign-in (`identitytoolkit.googleapis.com`), Google OAuth 2.0 `signInWithIdp`, and `securetoken.googleapis.com` token refresh share a single reusable ephemeral `URLSession` (`15 s` request / `30 s` resource timeout) and surface sync status through `AuthManager.cloudSyncState` (`.idle`, `.syncing`, `.synced`, `.failed`) with explicit `retryCloudSync()` recovery. API keys are encrypted client-side via `AES.GCM` (`HKDF<SHA256>`, salt `com.mycluely.cloud-credentials.v1`) before writing to `users/{uid}`. *(Note: because `HKDF` derives the wrapping key from `projectId` + `uid`, this provides transport security, Firestore owner-only access isolation, and obfuscation at rest rather than zero-knowledge E2EE with a user-held passphrase.)*
- **Offline PBKDF2 hashing & migration hygiene:** Local-only fallback accounts use CommonCrypto `CCKeyDerivationPBKDF` (`PBKDF2-HMAC-SHA256`, `600,000` rounds, 16-byte random salt) with constant-time comparison, and `writeVerified(_:data:)` verifies read-back before removing legacy `UserDefaults` entries.
- **Google OAuth 2.0 PKCE:** Uses `ASWebAuthenticationSession` with `S256` code challenge, random `state` validation, reverse client-ID callback scheme (`com.googleusercontent.apps.<id>:/oauth2callback`), verified email check, and immutable Google `sub` (`subjectId`) binding.

---

## 5. Build, Signing & Companion Web Pipeline

### 5.1 Direct `swiftc` Native Packaging ([Scripts/build.sh](Scripts/build.sh))

MyCluely intentionally compiles all Swift sources directly via `swiftc -O -warnings-as-errors -target "$(uname -m)-apple-macos14.0"` rather than maintaining an `.xcodeproj`:

1. **Isolated `/private/tmp` staging:** Bundle assembly runs inside `/private/tmp/mycluely-build.XXXXXX` with an ephemeral `-module-cache-path` under `.build/module-cache.XXXXXX` (cleaned on exit) so Desktop Finder / iCloud File Provider extended attributes cannot corrupt code signing or leave stale module locks. *(Any local `.build/`, `*.swiftmodule`, or `.pcm` directories created during manual CLI experiments are gitignored build caches, not source artifacts.)*
2. **Metadata stripping & Hardened Runtime signing:** Strips `.DS_Store`, `._*`, and `com.apple.FinderInfo`, bundles `Resources/Info.plist`, `Resources/AppIcon.icns`, `firebase.json`, and local `Resources/GoogleService-Info.plist` (if present), signs with `codesign --force --deep --sign - --options runtime --entitlements Resources/MyCluely.entitlements` (declaring `com.apple.security.device.audio-input`; App Sandbox is intentionally omitted so `ScreenCaptureKit` and Carbon global hotkeys operate cleanly), and verifies with `codesign --verify --deep --strict`.
3. **Atomic installation:** Installs `build/MyCluely.app` via `ditto --noextattr --norsrc`, retries `com.apple.FinderInfo` cleanup if Desktop File Provider re-tags the bundle, and archives a metadata-free `build/MyCluely.zip`.

### 5.2 Companion Web Portal ([landing-page/](landing-page/))

A standalone Next.js `16.3.6`, React `19.2.8`, and Tailwind CSS v4 static/web application showcasing MyCluely's capabilities, architecture layers, BYOK operating modes, and build workflow. It bundles self-hosted SIL OFL variable fonts (`Inter` and `Roboto Mono`), executes zero analytics or credential handling, and stays specification-aligned with `Sources/`.

---

## 6. Verification Coverage & Unverified Boundaries

### Automated Offline Verification ([Scripts/test_security.sh](Scripts/test_security.sh) & Fixtures)

| Test Suite | Boundary Exercised |
| --- | --- |
| [Tests/AuthManagerTests.swift](Tests/AuthManagerTests.swift) | PBKDF2 hashing, constant-time verification, legacy hash upgrade, Firebase Auth + Firestore AES-GCM credential encryption/sync/refresh/deletion (`Gemini`, `OpenAI`, `OpenRouter`), account isolation, Google `subjectId` handling, and OAuth callback validation. |
| [Tests/OpenAILiveClientTests.swift](Tests/OpenAILiveClientTests.swift) | 16 kHz -> 24 kHz linear resampling, chunk framing, `TurnState` out-of-order transcription mapping, barge-in interruption, `gpt-live-1.1` -> `gpt-realtime-2.1` fallback, Gemini Live `googleSearch` preservation across `thinkingConfig` retry, and `retryWithoutGoogleSearch` fallback. |
| [Tests/QuestionDetectorTests.swift](Tests/QuestionDetectorTests.swift) | Sentence boundary parsing (decimals, versions, abbreviations), interrogative/imperative classification, negative-imperative rejection, `1.1 s` partial debounce, and `20 s` deduplication. |
| [Tests/AudioBufferConverterTests.swift](Tests/AudioBufferConverterTests.swift) | `CMSampleBuffer` / `AVAudioPCMBuffer` resampling to 16 kHz mono `Float32`, stereo downmix, invalid buffer handling, and RMS calculation. |
| [Tests/AudioManagerTests.swift](Tests/AudioManagerTests.swift) | Single-source forwarding, real-time `System + Mic` ring-buffer mixing, `180 ms` mic-stall system drain, pause/stop level zeroing, and partial-startup failure cleanup. |
| [Tests/AsyncOperationEpochTests.swift](Tests/AsyncOperationEpochTests.swift) | Thread-safe epoch activation, replacement, and immediate invalidation of stale async callbacks. |
| [Tests/AnswerServiceLifecycleTests.swift](Tests/AnswerServiceLifecycleTests.swift) | Transcript context bounding (`600` chars), Gemini 3.8 + `googleSearch` payload & HTTP 400 fallback, OpenRouter REST fallback (`openrouter/auto`), anti-refusal factual prompt checks, HTTP `401`/`403` fast-fail, `thought`/`reasoning` filtering, and cancellation safety. |
| [Tests/ListeningSessionControllerTests.swift](Tests/ListeningSessionControllerTests.swift) | Serialized start/stop/pause races, generation & account-owner fencing, startup permission failures, non-disruptive REST/OpenRouter model edits, and shutdown settlement. |
| [Tests/AppStatePresentationTests.swift](Tests/AppStatePresentationTests.swift) | Account synchronization, 30-item Q&A history cap, interrupted answer terminal states, provider key requirements (`Gemini`, `OpenAI`, `OpenRouter`), and persistence error rollback. |
| [Tests/NativePreview.swift](Tests/NativePreview.swift) | Renders 11 `.darkAqua` SwiftUI/AppKit snapshots (`live-default`, `live-minimum`, `recent-answers`, `floating-hud-view`, `main-settings`, `settings`, `settings-openrouter`, `hud-full` at `440` pt, `hud-pill` at `340x52` pt, `api-key`, and `sign-in`) with fake capture (`./Scripts/preview_native.sh`). |
| [Tests/AppWindowCoordinatorTests.swift](Tests/AppWindowCoordinatorTests.swift) | Retained window creation, close/reopen lifecycle, and optional desktop window control checks (`./Scripts/test_windows.sh`). |

### Unverified / Manual Release Boundaries

- **Live TCC, Firebase Network Auth & Provider Sockets:** Automated checks use fake capture, `MockFirebaseBackend`, and in-memory `CredentialStore`s. Real microphone/ScreenCaptureKit permission prompts, live Firebase Auth/Firestore calls, browser Google OAuth consent, and live Gemini/OpenAI/OpenRouter WebSocket/REST responses require interactive desktop testing via `./Scripts/run.sh`.
- **Desktop Minimize Fixture:** Automated `performMiniaturize` inside headless/sandboxed runners does not complete window miniaturization reliably; manual `Cmd+M` verification is the approved release check (see [docs/MACOS_MIGRATION.md](docs/MACOS_MIGRATION.md)).
- **Distribution Signing:** `Scripts/build.sh` applies ad-hoc Hardened Runtime signing (`--sign -`) suitable for local builds and source publication; public binary distribution outside local compilation requires Apple Developer ID signing and notarization.

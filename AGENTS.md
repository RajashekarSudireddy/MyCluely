# AGENTS.md

Operational rules, architectural invariants, and verification gates for autonomous coding agents working in **MyCluely**.

## Session Handoff Workflow

At the start of each session:

1. Check for [HANDOFF.md](HANDOFF.md) in the repository root and read it before modifying files.
2. Verify that its recorded branch and task state match the current working tree; prioritize the user's explicit prompt whenever older notes conflict.

When asked to record a handoff (or at an explicit task boundary):

1. Update [HANDOFF.md](HANDOFF.md) as a replaceable current-state snapshot covering active branch, goal, completed changes, verification evidence, and remaining next steps.
2. Link to existing source and documentation files instead of duplicating code or transcripts.
3. Exclude credentials, personal filesystem paths, email addresses, and user data.

## Context Pointers

Load additional project documents only when your task crosses their boundary:

- **System boundaries, concurrency epochs, audio mixing, or streaming protocols:** Read [ARCHITECTURE.md](ARCHITECTURE.md).
- **Authentication, Firebase/Firestore encrypted persistence, OAuth PKCE, logging redaction, ignore rules, or secret scanning:** Read [SECURITY_AUDIT.md](SECURITY_AUDIT.md), [firebase.json](firebase.json), and [firestore.rules](firestore.rules).
- **Window lifecycle, minimize/close behavior, or desktop window test fixtures:** Read [docs/MACOS_MIGRATION.md](docs/MACOS_MIGRATION.md).
- **Marketing copy, model names, hotkeys, or section anchors in `landing-page/`:** Read [landing-page/README.md](landing-page/README.md) and keep web copy synchronized with native Swift sources.
- **Fonts, npm lockfile updates, or open-source attributions:** Read [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and [LICENSE](LICENSE).

## Verification & Build Commands

All Swift build and test commands target `$(uname -m)-apple-macos14.0` and treat compiler warnings as errors (`-warnings-as-errors`).

| Goal | Command | Notes |
| --- | --- | --- |
| **Full pre-commit gate** | `./Scripts/check.sh` | Runs `./Scripts/test_security.sh`, `./Scripts/build.sh`, and `python3 Scripts/security_scan.py`. Run before every commit. |
| **Signed app bundle** | `./Scripts/build.sh` | Stages in `/private/tmp`, strips Finder metadata, signs with Hardened Runtime + [Resources/MyCluely.entitlements](Resources/MyCluely.entitlements), and outputs `build/MyCluely.app` and `build/MyCluely.zip`. |
| **Launch app** | `./Scripts/run.sh` | Builds if `build/MyCluely.app` is absent, strips transient `com.apple.FinderInfo`, and launches via `open`. |
| **Offline unit suites** | `./Scripts/test_security.sh` | Compiles and runs 9 isolated offline Swift suites (auth + Firebase encryption/sync, OpenAI/Gemini Live payloads & bounds, question detection, audio conversion, audio mixer, async epochs, REST lifecycle with Gemini + OpenRouter, session controller, presentation state) plus the `security_scan.py` `.git` symlink-rejection check with zero real Keychain, mic, or network calls. |
| **Visual layout preview** | `./Scripts/preview_native.sh` | Renders 11 native dark-mode views (`live-default`, `live-minimum`, `recent-answers`, `floating-hud-view`, `main-settings`, `settings`, `settings-openrouter`, `hud-full`, `hud-pill`, `api-key`, `sign-in`) with fake capture and in-memory credentials; asserts HUD frame dimensions and saves screenshots to `.tmp/native-preview/screenshots/`. Pass `--interactive` to keep open. |
| **Auth & binary audit check** | `./Scripts/verify_auth.sh` | Read-only check reporting legacy preference keys, encrypted local session entries, Firebase config presence, and `Security.framework` / `SecItem` absence in `build/MyCluely.app`. |
| **Optional desktop window fixture** | `MYCLUELY_RUN_NATIVE_WINDOW_TESTS=1 ./Scripts/test_windows.sh` | Optional desktop AppKit window fixture. Manual native minimize verification is approved for the current migration (see [docs/MACOS_MIGRATION.md](docs/MACOS_MIGRATION.md)); keep fixture failures visible when enabled. |
| **Companion web portal** | `cd landing-page && npm run lint && npm run build` | Run whenever files under `landing-page/` change. |

Review redacted `REVIEW` lines printed by `Scripts/security_scan.py` separately from its `0` exit status: a zero exit means scanning completed without I/O errors, not that newly added candidates are cleared.

## Source Map

| Path | Responsibility |
| --- | --- |
| [Sources/App/](Sources/App/) | `@main` entrypoint ([Main.swift](Sources/App/Main.swift)), menus/shortcuts/status bar ([AppDelegate.swift](Sources/App/AppDelegate.swift)), and production session wiring ([ListeningSessionRuntime.swift](Sources/App/ListeningSessionRuntime.swift)). |
| [Sources/Model/](Sources/Model/) | Shared `@MainActor` observable presentation state ([AppState.swift](Sources/Model/AppState.swift)), serialized session state machine ([ListeningSessionController.swift](Sources/Model/ListeningSessionController.swift)), and Q&A value model ([QAItem.swift](Sources/Model/QAItem.swift)). |
| [Sources/UI/](Sources/UI/) | Standard main & Settings window coordinator ([AppWindowCoordinator.swift](Sources/UI/AppWindowCoordinator.swift)), optional `NSPanel` HUD ([FloatingHUDWindow.swift](Sources/UI/FloatingHUDWindow.swift)), 4-destination workspace views ([MainWindowView.swift](Sources/UI/MainWindowView.swift), [RecentAnswersView.swift](Sources/UI/RecentAnswersView.swift), [FloatingHUDShowcaseView.swift](Sources/UI/FloatingHUDShowcaseView.swift), [PreferencesVaultView.swift](Sources/UI/PreferencesVaultView.swift)), compact Settings/Auth/HUD views, and Stitch Precision Dark tokens ([Theme.swift](Sources/UI/Theme.swift)). |
| [Sources/Audio/](Sources/Audio/) | Capture coordinator & 16 kHz unity-gain mixer ([AudioManager.swift](Sources/Audio/AudioManager.swift)), sample-rate/RMS converter ([AudioBufferConverter.swift](Sources/Audio/AudioBufferConverter.swift)), `AVAudioEngine` mic tap ([MicrophoneCapture.swift](Sources/Audio/MicrophoneCapture.swift)), and `ScreenCaptureKit` system audio ([SystemAudioCapture.swift](Sources/Audio/SystemAudioCapture.swift)). |
| [Sources/Speech/](Sources/Speech/) | On-device `SFSpeechRecognizer` session rollover ([SpeechTranscriber.swift](Sources/Speech/SpeechTranscriber.swift)) and interrogative/imperative parser with silence debounce ([QuestionDetector.swift](Sources/Speech/QuestionDetector.swift)). |
| [Sources/AI/](Sources/AI/) | Bi-directional WebSocket clients ([GeminiLiveClient.swift](Sources/AI/GeminiLiveClient.swift), [OpenAILiveClient.swift](Sources/AI/OpenAILiveClient.swift)), cascading Gemini/OpenRouter REST fallback ([AnswerService.swift](Sources/AI/AnswerService.swift)), lock-based cancellation token ([AsyncOperationEpoch.swift](Sources/AI/AsyncOperationEpoch.swift)), and zero-Keychain `CredentialStore` ([KeychainHelper.swift](Sources/AI/KeychainHelper.swift)). |
| [Sources/Auth/](Sources/Auth/) | Account lifecycle ([AuthManager.swift](Sources/Auth/AuthManager.swift)), Firebase Auth + Firestore encrypted persistence ([FirebaseBackendService.swift](Sources/Auth/FirebaseBackendService.swift)), PBKDF2-HMAC-SHA256 / AES-GCM session storage ([AuthStorage.swift](Sources/Auth/AuthStorage.swift)), Google OAuth 2.0 PKCE ([GoogleOAuthService.swift](Sources/Auth/GoogleOAuthService.swift)), and auth models ([AuthModels.swift](Sources/Auth/AuthModels.swift)). |
| [Resources/](Resources/) | Bundle manifest ([Info.plist](Resources/Info.plist)), Hardened Runtime entitlements ([MyCluely.entitlements](Resources/MyCluely.entitlements)), and app icon assets (local `GoogleService-Info.plist` stays untracked). |
| [Scripts/](Scripts/) | Build, launch, offline test, native preview, auth/binary-audit verification, and redacted secret-scanning scripts. |
| [Tests/](Tests/) | Executable Swift test suites and UI layout fixtures compiled directly via `swiftc`. |
| [.agents/skills/](.agents/skills/) | Workspace-scoped portable agent skills (`project-docs`, `brag`). |
| [firebase.json](firebase.json), [firestore.rules](firestore.rules), [firestore.indexes.json](firestore.indexes.json) | Cloud Firestore database config (`mycluely-store`), owner-scoped security rules, and empty index manifest. |
| [landing-page/](landing-page/) | Standalone Next.js 16 + React 19 + Tailwind CSS v4 product and architecture web portal. |

## Active AI Model Catalog

Keep default and fallback model identifiers aligned across `Sources/Model/AppState.swift`, `Sources/AI/`, and `landing-page/`:

- **Provider UI labels (`AIProvider.shortName`):** `Gemini`, `OpenAI`, `OpenRouter`. In [SettingsPopoverView.swift](Sources/UI/SettingsPopoverView.swift) and [PreferencesVaultView.swift](Sources/UI/PreferencesVaultView.swift), **API CREDENTIALS** / **BYOK Credential Vault** renders the credential input scoped to the selected `appState.aiProvider`.
- **Google Gemini Live (WebSocket):**
  - `gemini-4-live` (default bidirectional audio/text stream with automatic `gemini-3.8-live` 404 fallback; enables `googleSearch` grounding and retains tools if `thinkingConfig` retry omits `thinkingConfig`)
  - `gemini-3.8-live-extended-thinking` (`thinkingBudget: 2048` tokens, `googleSearch` enabled with tool-rejection fallback)
- **Google Gemini REST (Local STT & Manual Fallback Chain):**
  1. `gemini-3.8-flash` (primary, `thinkingBudget: 0`, `googleSearch` enabled with non-auth HTTP 400 retry without tools)
  2. `gemini-3.8-flash-lite` (secondary low-latency fallback)
  3. `gemini-3.8-pro` (tertiary reasoning fallback)
- **OpenAI Live (WebSocket):**
  - `gpt-live-1.1` (primary 24 kHz bidirectional stream)
  - `gpt-realtime-2.1` (automatic realtime fallback)
- **OpenRouter (Local Speech + REST Chat Completions):**
  - Quick presets: `openrouter/auto` (default), `anthropic/claude-3.7-sonnet`, `openai/gpt-4.1-mini`
  - Grouped **Model Picker** + custom model ID input in [SettingsPopoverView.swift](Sources/UI/SettingsPopoverView.swift) and [PreferencesVaultView.swift](Sources/UI/PreferencesVaultView.swift) (shared `OpenRouterModelCatalog`, including **Web Search (Online)** models `openrouter/auto:online`, `perplexity/sonar-pro`, `perplexity/sonar`); fallback order tries `[preferred, "openrouter/auto", "openai/gpt-4.1-mini", "anthropic/claude-3.7-sonnet"]`
- **Shared instruction contract:** Gemini Live, Gemini REST, OpenAI Live, and OpenRouter REST all share `AnswerService.buildSystemPrompt(isLiveAudioStream:)` enforcing concrete facts, compact bullet points, and anti-refusal rules.

## Non-Obvious Invariants & Guardrails

### Session & Window Lifecycle

- **Regular Dock app:** Keep `NSApp.setActivationPolicy(.regular)` in `AppDelegate`. Keep `LSUIElement` absent from `Resources/Info.plist` so Dock and Cmd+Tab access remain active.
- **Single session owner:** Route every start, stop, pause, and configuration restart through `ListeningSessionController`. Opening or reopening windows, authenticating, or saving API keys must leave a stopped session stopped; audio capture starts only on explicit user action after consent, key validation, and macOS TCC authorization.
- **Retained standard windows:** `AppWindowCoordinator` retains one Main window and one Settings window (`isReleasedWhenClosed = false`). Reopening from the Dock reuses the existing Main window without starting capture.
- **Close vs. minimize:** Closing the Main window stops capture, cancels pending REST answers, and hides the HUD while keeping the app process alive. Minimizing the Main window preserves the active session.
- **Account isolation:** Signing out (revoking local session state synchronously before flushing pending Firestore writes via `signOutAsync()`), deleting an account (under `isDeletingAccount` barriers), or switching accounts must stop the active session and clear stale `ListeningSessionController.lastError`, clear in-memory transcript and shadow speech/live buffers (`clearLiveTranscript()`), Q&A history (capped at 30 items, never persisted to disk), and MyCluely-owned clipboard entries (`changeCount`-verified via `copySensitiveTextToClipboard(_:)`), isolate non-sensitive `UserDefaults` preferences per `SHA256(authProvider|accountID)` scope (`mycluely_acct_<hash>_*`) without first-signer claiming of unscoped legacy keys (`hudExcludeFromScreenShare` defaults to `true`), wipe deleted accounts' scoped preferences, and hydrate only the active account's API keys (Gemini, OpenAI, OpenRouter).

### UI Geometry & Floating HUD Mechanics

- **Main window content size & navigation:** `1020x720` pt default, `760x520` pt minimum, resizable with `.fullScreenPrimary` and `.darkAqua` chrome. Hosts a centered studio sign-in stage while signed out, and a 4-destination sidebar (`Live Session`, `Recent Answers`, `Floating HUD View`, `Settings`) with a live `StitchAudioRMSMeter` plus a bottom Quick Ask follow-up composer once signed in.
- **Settings window content size:** `420x640` pt default, `400x400` pt minimum, scrollable settings content (`Cmd+,` standalone window complementing in-window `PreferencesVaultView`, both offering live API key **Test** verification and cloud sync status).
- **Floating HUD geometry & behavior:** Exact `440` pt width in Full mode, exact `340` pt width in Pill mode (`340x52` pt pill frame), `52–680` pt height bounds. Supports persisted `HUDAnchorPosition` (`Top Right` default, `Top Center`, `Floating Free`), multi-display anchor-preserving resizing, backdrop opacity (`0.40–0.98`), `hudShowInAllSpaces`, and `hudExcludeFromScreenShare` (`NSWindow.SharingType.none` vs `.readOnly`). Summoning the authenticated HUD uses `orderFrontRegardless()` so it never steals keyboard focus from the active meeting or IDE.
- **Shared form width:** Exact `372` pt content width across `AuthView`, `ApiKeyPromptView`, and `SettingsPopoverView`; hide HUD-only chrome when rendered inside standard windows.
- **Non-activating panel dismissal:** `FloatingHUDWindow` is an `NSPanel` with `.nonactivatingPanel`, `.isFloatingPanel = true`, and `.floating` level. Because AppKit ignores `miniaturize(nil)` on non-activating panels, always hide the HUD via `orderOut(nil)` inside `FloatingHUDWindow.minimizeWindow()` and resolve the instance via `FloatingHUDWindow.shared ?? FloatingHUDWindow.current`.
- **HUD sizing & hit targets:** Observe targeted layout/content publishers (excluding `$audioLevel` so audio metering never triggers 60 Hz HUD layout passes) and measure HUD content via `NSHostingController.sizeThatFits(in:)` (using the secondary un-scrolled measurement controller for body viewport height). Keep HUD header action buttons as `22x22` pt circles (`HUDCircleIconButton`) with `.contentShape(Circle())`, and apply `.lineLimit(1).fixedSize(horizontal: true, vertical: false)` to HUD header titles and status badges.
- **Menu & shortcut synchronization:** Keep `NSMenuDelegate.menuNeedsUpdate(_:)` dynamically toggling `"Minimize HUD"` and `"Show Floating HUD"`. When `FloatingHUDWindow` is key, route both `Cmd+M` and `Cmd+W` to hide the HUD without closing the Main window or stopping capture.

### Active Keyboard Shortcuts

| Shortcut | Scope | Action | Handler |
| --- | --- | --- | --- |
| `Cmd + Shift + P` | Global (Carbon) & Local | Start, pause, or resume listening | `AppDelegate.togglePauseHearing()` |
| `Cmd + Shift + H` | Global (Carbon) & Local | Show or hide Floating HUD | `AppDelegate.toggleHUD()` |
| `Cmd + Shift + C` | Session Menu / Local Monitor | Copy latest active or recent answer | `AppDelegate.copyLatestAnswer()` |
| `Cmd + 1` | App Menu / Status Bar | Show Main window | `AppDelegate.showMainWindow()` |
| `Cmd + ,` | App Menu / Status Bar | Open Settings window | `AppDelegate.openSettings()` |
| `Cmd + M` | App Menu / Local Monitor | Minimize focused standard window, or hide focused HUD | `AppDelegate.minimizeKeyWindow()` |
| `Cmd + W` | File Menu / Local Monitor | Close focused standard window (stops session on Main), or hide focused HUD | `AppDelegate.closeKeyWindow()` |
| `Cmd + Q` | App Menu / Status Bar | Flush pending cloud sync, settle session teardown (`beginShutdown()`), and quit | `NSApplication.terminate(_:)` |

### Security, Privacy & Build Hygiene

- **Zero macOS Keychain & encrypted Firebase/Firestore secrets:** Never link `Security.framework` or call `SecItem*` / `SecKeychain*`. `FirebaseConfig` loads strictly from `Bundle.main` resources (no CWD fallback) with strict ASCII path-segment allowlists and zero force-unwrapped URLs. When Firebase (`GoogleService-Info.plist` + [firebase.json](firebase.json)) is configured, authenticate via verified Firebase Auth (`email_verified == true`, `sign_in_provider` binding, immutable `authProvider` in [firestore.rules](firestore.rules), ephemeral Google OAuth `prefersEphemeralWebBrowserSession = true`, fail-closed `sessionRevoked` handling, and `currentDocument.exists=true` update syncs), store Gemini/OpenAI/OpenRouter API keys encrypted with AES-GCM-256 (`HKDF<SHA256>`, `aes-gcm-hkdf-sha256-v2` with per-field HKDF + GCM AAD and v1 read compatibility) in Cloud Firestore (`mycluely-store`, `users/{uid}`), and hold decrypted keys only in RAM for the active session. Local session metadata uses `CryptoKit` AES-GCM via `CredentialStore` (`com.mycluely.local_session.`) keyed from an owner-only `0600` CSPRNG 256-bit master key in `~/Library/Application Support/MyCluely/vault_master.key` (`0700` dir, `O_NOFOLLOW`, backup-excluded) + `HKDF<SHA256>` + GCM AAD (`service:key`), purging `legacy_*` entries via `AuthStorage.purgeLegacyKeys()` after Firebase migration, key clear, or last-account deletion. Keep `Resources/GoogleService-Info.plist` untracked via [.gitignore](.gitignore).
- **Header authentication, bounded I/O & safe Markdown:** Pass Gemini API keys via the `x-goog-api-key` header (never URL query parameters) and OpenAI/OpenRouter keys via `Authorization` Bearer headers over `URLSessionConfiguration.ephemeral`. Enforce 1 MB streaming HTTP caps (`session.bytes(for:)`), 32k answer caps, bounded Live client `TurnState` / `64`-buffer playback queues, FIFO `<= 40` OpenAI transcript eviction, and bounded `GeminiLiveClient` `goAway` reconnects. Strip all `.link`/`.imageURL` attributes in `MarkdownAnswerView` with `.environment(\.openURL, .discarded)` and linear `64,000`-char block parsing, sanitize exported Markdown in `RecentAnswersView`, and fence `NSSavePanel` writes with `sessionID` without clipboard fallback.
- **Redacted diagnostics:** Log only fixed event labels, counts, and numeric HTTP/OSStatus codes—never spoken transcripts, detected questions, raw provider payloads, emails, or key prefixes.
- **Clean repository tree:** Keep generated outputs and local caches (`build/`, `.build/`, `.tmp/`, `.spm-test/`, `*.swiftmodule`, `*.pcm`, `modules.timestamp`, `node_modules/`, `landing-page/.next/`) untracked as configured in [.gitignore](.gitignore).

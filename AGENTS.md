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
- **Authentication, Keychain persistence, OAuth PKCE, logging redaction, ignore rules, or secret scanning:** Read [SECURITY_AUDIT.md](SECURITY_AUDIT.md).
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
| **Offline unit suites** | `./Scripts/test_security.sh` | Compiles and runs 9 isolated offline suites (auth, OpenAI client, question detection, audio conversion, audio mixer, async epochs, REST lifecycle, session controller, presentation state) with zero real Keychain, mic, or network calls. |
| **Visual layout preview** | `./Scripts/preview_native.sh` | Renders native windows and HUD states with fake capture and in-memory credentials; asserts HUD frame dimensions and saves screenshots to `.tmp/native-preview/screenshots/`. Pass `--interactive` to keep open. |
| **Keychain migration check** | `./Scripts/verify_auth.sh` | Read-only check reporting presence/count of legacy preference keys vs. Keychain items without printing values. |
| **Optional desktop window fixture** | `MYCLUELY_RUN_NATIVE_WINDOW_TESTS=1 ./Scripts/test_windows.sh` | Optional desktop AppKit window fixture. Manual native minimize verification is approved for the current migration (see [docs/MACOS_MIGRATION.md](docs/MACOS_MIGRATION.md)); keep fixture failures visible when enabled. |
| **Companion web portal** | `cd landing-page && npm run lint && npm run build` | Run whenever files under `landing-page/` change. |

Review redacted `REVIEW` lines printed by `Scripts/security_scan.py` separately from its `0` exit status: a zero exit means scanning completed without I/O errors, not that newly added candidates are cleared.

## Source Map

| Path | Responsibility |
| --- | --- |
| [Sources/App/](Sources/App/) | `@main` entrypoint ([Main.swift](Sources/App/Main.swift)), menus/shortcuts/status bar ([AppDelegate.swift](Sources/App/AppDelegate.swift)), and production session wiring ([ListeningSessionRuntime.swift](Sources/App/ListeningSessionRuntime.swift)). |
| [Sources/Model/](Sources/Model/) | Shared `@MainActor` observable presentation state ([AppState.swift](Sources/Model/AppState.swift)), serialized session state machine ([ListeningSessionController.swift](Sources/Model/ListeningSessionController.swift)), and Q&A value model ([QAItem.swift](Sources/Model/QAItem.swift)). |
| [Sources/UI/](Sources/UI/) | Standard main & Settings window coordinator ([AppWindowCoordinator.swift](Sources/UI/AppWindowCoordinator.swift)), optional `NSPanel` HUD ([FloatingHUDWindow.swift](Sources/UI/FloatingHUDWindow.swift)), SwiftUI views, and design tokens ([Theme.swift](Sources/UI/Theme.swift)). |
| [Sources/Audio/](Sources/Audio/) | Capture coordinator & 16 kHz unity-gain mixer ([AudioManager.swift](Sources/Audio/AudioManager.swift)), sample-rate/RMS converter ([AudioBufferConverter.swift](Sources/Audio/AudioBufferConverter.swift)), `AVAudioEngine` mic tap ([MicrophoneCapture.swift](Sources/Audio/MicrophoneCapture.swift)), and `ScreenCaptureKit` system audio ([SystemAudioCapture.swift](Sources/Audio/SystemAudioCapture.swift)). |
| [Sources/Speech/](Sources/Speech/) | On-device `SFSpeechRecognizer` session rollover ([SpeechTranscriber.swift](Sources/Speech/SpeechTranscriber.swift)) and interrogative/imperative parser with silence debounce ([QuestionDetector.swift](Sources/Speech/QuestionDetector.swift)). |
| [Sources/AI/](Sources/AI/) | Bi-directional WebSocket clients ([GeminiLiveClient.swift](Sources/AI/GeminiLiveClient.swift), [OpenAILiveClient.swift](Sources/AI/OpenAILiveClient.swift)), cascading REST fallback ([AnswerService.swift](Sources/AI/AnswerService.swift)), lock-based cancellation token ([AsyncOperationEpoch.swift](Sources/AI/AsyncOperationEpoch.swift)), and `CredentialStore` ([KeychainHelper.swift](Sources/AI/KeychainHelper.swift)). |
| [Sources/Auth/](Sources/Auth/) | Account lifecycle ([AuthManager.swift](Sources/Auth/AuthManager.swift)), PBKDF2-HMAC-SHA256 + Keychain persistence ([AuthStorage.swift](Sources/Auth/AuthStorage.swift)), Google OAuth 2.0 PKCE ([GoogleOAuthService.swift](Sources/Auth/GoogleOAuthService.swift)), and auth models ([AuthModels.swift](Sources/Auth/AuthModels.swift)). |
| [Resources/](Resources/) | Bundle manifest ([Info.plist](Resources/Info.plist)), Hardened Runtime entitlements ([MyCluely.entitlements](Resources/MyCluely.entitlements)), and app icon assets. |
| [Scripts/](Scripts/) | Build, launch, offline test, native preview, Keychain status, and redacted secret-scanning scripts. |
| [Tests/](Tests/) | Executable Swift test suites and UI layout fixtures compiled directly via `swiftc`. |
| [.agents/skills/](.agents/skills/) | Workspace-scoped portable agent skills (`project-docs`). |
| [landing-page/](landing-page/) | Standalone Next.js 16 + React 19 + Tailwind CSS v4 product and architecture web portal. |

## Active AI Model Catalog

Keep default and fallback model identifiers aligned across `Sources/Model/AppState.swift`, `Sources/AI/`, and `landing-page/`:

- **Google Gemini Live (WebSocket):**
  - `gemini-3.8-live` (default bidirectional audio/text stream)
  - `gemini-3.8-live-extended-thinking` (`thinkingBudget: 2048` tokens)
- **Google Gemini REST (Local STT & Manual Fallback Chain):**
  1. `gemini-3.8-flash` (primary, `thinkingBudget: 0`)
  2. `gemini-3.8-flash-lite` (secondary low-latency fallback)
  3. `gemini-3.8-pro` (tertiary reasoning fallback)
- **OpenAI Live (WebSocket):**
  - `gpt-live-1.1` (primary 24 kHz bidirectional stream)
  - `gpt-realtime-2.1` (automatic realtime fallback)

## Non-Obvious Invariants & Guardrails

### Session & Window Lifecycle

- **Regular Dock app:** Keep `NSApp.setActivationPolicy(.regular)` in `AppDelegate`. Keep `LSUIElement` absent from `Resources/Info.plist` so Dock and Cmd+Tab access remain active.
- **Single session owner:** Route every start, stop, pause, and configuration restart through `ListeningSessionController`. Opening or reopening windows, authenticating, or saving API keys must leave a stopped session stopped; audio capture starts only on explicit user action after consent, key validation, and macOS TCC authorization.
- **Retained standard windows:** `AppWindowCoordinator` retains one Main window and one Settings window (`isReleasedWhenClosed = false`). Reopening from the Dock reuses the existing Main window without starting capture.
- **Close vs. minimize:** Closing the Main window stops capture, cancels pending REST answers, and hides the HUD while keeping the app process alive. Minimizing the Main window preserves the active session.
- **Account isolation:** Signing out, deleting an account, or switching accounts must stop the active session, clear in-memory transcript and Q&A history (capped at 30 items, never persisted to disk), and hydrate only the active account's Keychain-stored API keys.

### UI Geometry & Floating HUD Mechanics

- **Main window content size:** `1020x720` pt default, `760x520` pt minimum, resizable with `.fullScreenPrimary`.
- **Settings window content size:** `420x640` pt default, `400x400` pt minimum, scrollable settings content.
- **Floating HUD geometry:** Exact `440` pt width in Full mode, exact `340` pt width in Pill mode (`340x52` pt pill frame), `52–680` pt height bounds, anchored to the top-right visible screen frame.
- **Shared form width:** Exact `372` pt content width across `AuthView`, `ApiKeyPromptView`, and `SettingsPopoverView`; hide HUD-only chrome when rendered inside standard windows.
- **Non-activating panel dismissal:** `FloatingHUDWindow` is an `NSPanel` with `.nonactivatingPanel`, `.isFloatingPanel = true`, and `.floating` level. Because AppKit ignores `miniaturize(nil)` on non-activating panels, always hide the HUD via `orderOut(nil)` inside `FloatingHUDWindow.minimizeWindow()` and resolve the instance via `FloatingHUDWindow.shared ?? FloatingHUDWindow.current`.
- **HUD sizing & hit targets:** Measure HUD content via `NSHostingController.sizeThatFits(in:)` (using the secondary un-scrolled measurement controller for body viewport height). Keep HUD header action buttons as `22x22` pt circles with `.contentShape(Circle())`, and apply `.lineLimit(1).fixedSize(horizontal: true, vertical: false)` to HUD header titles and status badges.
- **Menu & shortcut synchronization:** Keep `NSMenuDelegate.menuNeedsUpdate(_:)` dynamically toggling `"Minimize HUD"` and `"Show Floating HUD"`. When `FloatingHUDWindow` is key, route both `Cmd+M` and `Cmd+W` to hide the HUD without closing the Main window or stopping capture.

### Active Keyboard Shortcuts

| Shortcut | Scope | Action | Handler |
| --- | --- | --- | --- |
| `Cmd + Shift + P` | Global (Carbon) & Local | Start, pause, or resume listening | `AppDelegate.togglePauseHearing()` |
| `Cmd + Shift + H` | Global (Carbon) & Local | Show or hide Floating HUD | `AppDelegate.toggleHUD()` |
| `Cmd + 1` | App Menu / Status Bar | Show Main window | `AppDelegate.showMainWindow()` |
| `Cmd + ,` | App Menu / Status Bar | Open Settings window | `AppDelegate.openSettings()` |
| `Cmd + M` | App Menu / Local Monitor | Minimize focused standard window, or hide focused HUD | `AppDelegate.minimizeKeyWindow()` |
| `Cmd + W` | File Menu / Local Monitor | Close focused standard window (stops session on Main), or hide focused HUD | `AppDelegate.closeKeyWindow()` |
| `Cmd + Q` | App Menu / Status Bar | Settle session teardown (`beginShutdown()`) and quit | `NSApplication.terminate(_:)` |

### Security, Privacy & Build Hygiene

- **Keychain-only secrets:** Persist account records (`registered_accounts_v2`), PBKDF2-HMAC-SHA256 verifiers (`600,000` rounds, 128-bit random salt, 12-character minimum password), active session markers (`active_user_email`), and per-account Gemini/OpenAI keys exclusively through `CredentialStore` (`com.mycluely.apikeys`, `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`). Always verify read-back before removing legacy `UserDefaults` fields, and preserve existing bundle/Keychain/preference identifiers for backward compatibility.
- **Header authentication & ephemeral networking:** Pass Gemini API keys via the `x-goog-api-key` header (never URL query parameters) and OpenAI keys via `Authorization` headers over `URLSessionConfiguration.ephemeral`.
- **Redacted diagnostics:** Log only fixed event labels, counts, and numeric HTTP/OSStatus codes—never spoken transcripts, detected questions, raw provider payloads, emails, or key prefixes.
- **Clean repository tree:** Keep generated outputs and local caches (`build/`, `.build/`, `.tmp/`, `.spm-test/`, `*.swiftmodule`, `*.pcm`, `modules.timestamp`, `node_modules/`, `landing-page/.next/`) untracked as configured in [.gitignore](.gitignore).

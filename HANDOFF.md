# Session Handoff

## Context & Current Task
- **Date**: `2026-12-14`
- **Branch**: `main` (ahead of pushed commit `5c84057`; Stitch Precision Dark UI redesign, full engineering/product/UI-UX audit improvements, landing-page alignment, and docs sync are uncommitted in the working tree)
- **Current Task**: Completed full codebase audit/overhaul, upgraded default Gemini Live model to `gemini-4-live`, implemented per-account preference isolation + flush-before-sign-out, refreshed `/Applications/MyCluely.app`, and synced with GitHub (`origin/main`).

## Completed Changes
- **Runtime Reliability, Concurrency & Networking**:
  - Updated [Sources/AI/GeminiLiveClient.swift](Sources/AI/GeminiLiveClient.swift), [Sources/AI/OpenAILiveClient.swift](Sources/AI/OpenAILiveClient.swift), and [Sources/App/ListeningSessionRuntime.swift](Sources/App/ListeningSessionRuntime.swift) to pass immutable `ListeningSessionConfiguration` snapshots (`start(configuration:ownerSessionID:)`), remove `DispatchQueue.main.sync` calls, propagate permanent live failures into `ListeningSessionController.captureFailed(_:)`, guard `AVAudioPlayerNode` playback against stopped engines, send UTF-8 `.string` frames on Gemini Live, guard against duplicate `outputTranscription` + `modelTurn` text, support manual Quick Ask turns (`sendTextPrompt(_:qaID:)`), and stamp `providerLabel` + `sourceLabel` on every live/REST/speech `QAItem`.
  - Updated [Sources/Audio/AudioManager.swift](Sources/Audio/AudioManager.swift) to throttle `AppState.audioLevel` UI updates to ~22 Hz while keeping `onAudioLevelChange` unthrottled for tests.
  - Updated [Sources/Auth/FirebaseBackendService.swift](Sources/Auth/FirebaseBackendService.swift) and [Sources/Auth/AuthManager.swift](Sources/Auth/AuthManager.swift) with a single reusable ephemeral `URLSession`, observable `CloudSyncState` + `retryCloudSync()`, and bounded `waitForPendingCloudSync(timeoutSeconds:)` awaited during [AppDelegate.swift](Sources/App/AppDelegate.swift) termination.
  - Added header-authenticated live key testing (`AnswerService.verifyAPIKey(_:provider:)`) in [Sources/AI/AnswerService.swift](Sources/AI/AnswerService.swift) and `Cmd+Shift+C` ("Copy Latest Answer") in [Sources/App/AppDelegate.swift](Sources/App/AppDelegate.swift).
- **Floating HUD Performance & UX Overhaul**:
  - Updated [Sources/UI/FloatingHUDWindow.swift](Sources/UI/FloatingHUDWindow.swift) to observe targeted publishers (excluding `$audioLevel`), reveal authenticated HUDs via `orderFrontRegardless()` without stealing focus, resolve active displays cleanly, and preserve anchor alignment + screen bounds on resize.
  - Updated [Sources/UI/Theme.swift](Sources/UI/Theme.swift), [Sources/UI/QuestionAnswerCard.swift](Sources/UI/QuestionAnswerCard.swift), [Sources/UI/FloatingHUDView.swift](Sources/UI/FloatingHUDView.swift), and [Sources/UI/TranscriptLiveView.swift](Sources/UI/TranscriptLiveView.swift) with `HUDCircleIconButton` hover feedback, per-code-block copy buttons, OpenRouter regenerate fix, clickable HUD history copy, bookmark toggles, `LIVE` pill badge, and distinct stream-status chips.
- **Main Workspace, History, Settings, Onboarding & Landing Page**:
  - Updated [Sources/UI/MainWindowView.swift](Sources/UI/MainWindowView.swift) with a focused signed-out studio welcome screen, full-height responsive Live Session panes, bottom Quick Ask follow-up bar, truthful `Auto-Stream` indicator, live session timer, `⌘⇧C` shortcut badge, live bookmark button, and accurate `Speak` availability.
  - Updated [Sources/UI/RecentAnswersView.swift](Sources/UI/RecentAnswersView.swift) to show `activeQA` live at the top without mutating history, export `.md` via native `NSSavePanel`, support single-item removal and `↑`/`↓` keyboard navigation, and keep RAM counters consistent.
  - Updated [Sources/UI/FloatingHUDShowcaseView.swift](Sources/UI/FloatingHUDShowcaseView.swift), [Sources/UI/PreferencesVaultView.swift](Sources/UI/PreferencesVaultView.swift), [Sources/UI/SettingsPopoverView.swift](Sources/UI/SettingsPopoverView.swift), [Sources/UI/AuthView.swift](Sources/UI/AuthView.swift), [Sources/UI/ApiKeyPromptView.swift](Sources/UI/ApiKeyPromptView.swift), and [Resources/Info.plist](Resources/Info.plist) with live API key **Test** / **Clear**, live cloud sync state + retry, live macOS TCC permission diagnostics, and cleaner onboarding/settings states.
  - Updated [landing-page/src/app/layout.tsx](landing-page/src/app/layout.tsx), [landing-page/src/components/FAQ.tsx](landing-page/src/components/FAQ.tsx), [landing-page/src/app/privacy/page.tsx](landing-page/src/app/privacy/page.tsx), [Scripts/security_scan.py](Scripts/security_scan.py), and unit tests across [Tests/](Tests/).
  - Synchronized [AGENTS.md](AGENTS.md), [ARCHITECTURE.md](ARCHITECTURE.md), and [HANDOFF.md](HANDOFF.md).

## Verification Evidence
- `./Scripts/check.sh`: **PASS** — all 9 offline unit suites passed, signed `build/MyCluely.app` + `build/MyCluely.zip` compiled with `-warnings-as-errors`, and `python3 Scripts/security_scan.py` reviewed with zero new credential/path/email findings in modified files.
- `./Scripts/verify_auth.sh`: **PASS** — zero `Security.framework` / `SecItem` linkage, zero legacy preference fields.
- `./Scripts/preview_native.sh`: **PASS** — all 11 `.darkAqua` screenshots rendered and visually inspected (`hud-full` `440` pt and `hud-pill` `340x52` pt frame assertions passed).
- `cd landing-page && npm run lint && npm run build`: **PASS** — zero lint errors and zero Next.js metadata warnings.

## Remaining Work / Next Steps
1. Run manual interactive desktop verification via `./Scripts/run.sh`: verify live macOS TCC prompts, real Gemini/OpenAI/OpenRouter API key **Test** + live streaming sessions, Firebase Auth/Firestore sync badge, native `.md` export save dialog, non-activating `Cmd+Shift+H` HUD focus retention, and `Cmd+M` minimize behavior.
2. *(Security architecture follow-up)* If zero-knowledge end-to-end cloud key encryption is desired in a future milestone, plan a versioned vault upgrade (`aes-gcm-user-secret-v2`) with a user-held recovery passphrase rather than deriving the wrapping key solely from `projectId` + `uid`.
3. Review `git status` and `git diff`, then commit and push to `main` when ready.

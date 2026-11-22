# macOS application migration

## Approved scope

- Use one standard, resizable main window with Live Session and Recent Answers views.
- Provide a separate Settings window and an optional floating HUD.
- Require an explicit Start action after launch, sign-in, or window reopen.
- Stop capture and AI work when the main window closes. Keep the app running.
- Preserve the session when the main window minimizes.
- Keep the existing bundle identifier, Keychain identifiers, and preference keys.
- Keep recent answers in memory. Do not add persistent history.
- Retain macOS 14 support and the existing shell build pipeline.

## Phase gates

Each phase must pass its checks before the next phase starts. Treat compiler warnings as errors. Review scan candidates separately from the scan exit code.

| Phase | Scope | Completion condition |
|---|---|---|
| 1 | Inspect, preserve existing work, define behavior | Baseline check passes without compiler warnings. Existing scan candidates are recorded. |
| 2 | Main window and app lifecycle | Window tests and full check pass. Main window has standard controls and can reopen without a session start. |
| 3 | Shared session control | Offline lifecycle tests and full check pass. Stop cancels pending starts and releases resources. |
| 4 | Main interface and Settings | Full check and visual checks pass. Navigation, forms, and controls fit the window. |
| 5 | Optional HUD | HUD and main window share one session. Window geometry and controls pass checks. |
| 6 | Complete verification and documentation | All automated suites pass. Native GUI checks pass. Documentation describes the final behavior. |

## Baseline observations

The working tree contains earlier app, icon, model, and documentation changes. Preserve those changes throughout this migration.

The original test compiler did not specify the app deployment target. This produced SDK deprecation warnings in the baseline test build.

The scanner reports existing fixture, metadata, path, and Git-history candidates. Its successful exit does not certify that all candidates are absent.

## Session rules

One controller owns capture and AI lifecycle actions. Both interfaces use that controller.

Start requests must be idempotent. Stop must invalidate pending work before cleanup awaits. Configuration changes must restart only a requested session. Failed startup must release partially started resources.

Opening a window, activating the app, saving an API key, and authenticating must not start a stopped session.

## Current verification status

| Phase | Status | Evidence |
|---|---|---|
| 1 | Passed | Baseline check passed after deployment targets were aligned. Compiler warnings fail verification. |
| 2 | Passed | Standard window controls, retained windows, close, reopen, and independent Settings passed the initial check. |
| 3 | Passed | Lifecycle, account ownership, startup failure, shutdown, and cancellation tests passed. |
| 4 | Passed | Presentation tests and the signed build passed. Default and minimum layouts, history, Settings, and forms were rendered. |
| 5 | Passed | Full HUD and pill layouts passed frame assertions and visual review. The full HUD shows all content. Pill size is 340x52 pt. |
| 6 | Passed | Account replacement tests, final source review, documentation, eight offline suites, signed build, archive extraction, and preview completion passed. |

## Final implementation

`AppWindowCoordinator` retains standard main and Settings windows. `MainWindowView` contains Live Session and Recent Answers. `SettingsWindowView` hosts the shared settings fields in a scroll view.

`ListeningSessionController` owns session lifecycle and operation generations. `ListeningSessionRuntime` provides production capture and AI adapters. Both interfaces use the same state and session.

Stop cancels standalone answers even when capture is already stopped. Manual REST answers cannot overlap Cloud Live. Interrupted answers have a terminal status and remain retryable. Account replacement clears old presentation data and loads the new account keys.

The HUD measures content with `NSHostingController.sizeThatFits(in:)`. Its full width is 440 pt. Its pill width is 340 pt. It hides with `orderOut(nil)` and opens the independent Settings window.

The bundle identifier, Keychain identifiers, preference keys, macOS 14 target, and build pipeline remain intact. History stays in memory and contains up to 30 items. Earlier uncommitted work remains preserved on `main`.

## Verification rule and limits

The user confirmed that Cmd+M minimizes the current app. The user approved manual native checks after the automated fixture failed to complete minimize. The default full check runs offline suites, a signed build, and the scanner.

The optional strict desktop fixture remains available with `MYCLUELY_RUN_NATIVE_WINDOW_TESTS=1`. Its failure remains visible when enabled. It is not evidence of a successful minimize check in this environment.

`Scripts/preview_native.sh` renders the real interface with fake capture, in-memory credentials, and a local answer adapter. It checks actual HUD frame widths and pill height. Screenshots are stored in `.tmp/native-preview/screenshots/`. Add `--interactive` to keep the preview open.

No real microphone session or cloud provider request was used for these checks. Live provider connections require the user's credentials and device permissions.

The scanner still reports the baseline nine source candidates and 656 Git candidates. There are no new candidates from the migration. A successful scan exit does not certify that all historical candidates are absent.

The offline suites cover authentication and secure storage, OpenAI payload/audio fixtures, question detection, audio conversion, engine epochs, REST cancellation and fallback, session races and shutdown, and presentation state.

## Evidence

Logs and `results.json` are retained under `.tmp/macos-migration/`. Final verification completed on 4 October 2026 with zero compiler warnings and errors. The final check log and rendered layouts provide the current verification evidence. These local generated files can be rebuilt with the standard commands.

The distribution archive passed strict signature verification after extraction. The launch script removes transient Finder metadata before opening the Desktop-hosted app bundle.

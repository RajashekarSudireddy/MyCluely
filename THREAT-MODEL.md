# Threat model: MyCluely
<!-- threat-model-format: 1 -->

## System
MyCluely is a native Swift 6 macOS 14+ desktop application for live audio capture (`AVAudioEngine` microphone + `ScreenCaptureKit` system audio), on-device speech recognition (`SFSpeechRecognizer`), and real-time AI Q&A over Gemini Live, OpenAI Live, Gemini REST, and OpenRouter (BYOK). Accounts authenticate via Firebase Auth (Email/Password or Google OAuth 2.0 PKCE) with user profiles, preferences, and encrypted provider keys synced to Cloud Firestore (`mycluely-store`), plus an offline local fallback. The repository also contains Cloud Firestore security rules (`firestore.rules`), build/check scripts (`Scripts/`), and a static Next.js companion site (`landing-page/`). `Tests/`, `.agents/`, and `landing-page/public/assets/` do not ship in the macOS `.app` bundle.

## Principals
- P1 Remote call participant / ambient audio speaker: untrusted party heard over system audio or microphone. Controls: raw PCM audio streams, spoken words, and potential prompt-injection text. Trusted for: nothing.
- P2 Untrusted web / OAuth redirector or network attacker: active network or local-browser party interacting with OAuth callbacks, AI WebSocket/REST responses, or static landing-page visitors. Controls: OAuth redirect URLs/query parameters, remote HTTP/WebSocket payloads, and landing-page HTTP requests. Trusted for: nothing.
- P3 Malicious or compromised Firebase-authenticated tenant: another signed-in Firebase Auth user on the shared `mycluely-store` Firestore database (assumed multi-tenant Firebase project). Controls: direct Firestore REST/SDK reads and writes carrying their own Firebase ID token. Trusted for: reading and writing only their own `users/{uid}` document.
- P4 Local macOS account / another MyCluely user on the same Mac: another person sharing the same macOS account or signing into a second MyCluely account after sign-out. Controls: sign-in/sign-out flows, local UI inputs, and local `UserDefaults` access if running under the same macOS UID (assumed single-Mac multi-account switching). Trusted for: only their own MyCluely account after authenticating.
- P5 Local authenticated MyCluely owner: the signed-in macOS user running MyCluely with their own BYOK keys. Controls: provider API keys, audio source/model settings, Quick Ask prompts, and build/run commands. Trusted for: operating their own session and keys.

## Assets
- A1 User BYOK API keys (Gemini, OpenAI, OpenRouter): unauthorized disclosure lets an attacker spend paid API quota or access provider accounts.
- A2 Firebase session tokens (`idToken`, `refreshToken`) and offline password verifiers: theft or bypass grants account takeover or Firestore access to `users/{uid}`.
- A3 Live microphone/system audio, rolling transcripts, and Q&A history: unauthorized capture, persistence to disk, cross-account leakage, or screen-share exposure leaks private call contents.
- A4 Cross-tenant Firestore data isolation (`users/{uid}`): reading, listing, or mutating another user's document compromises credentials and account integrity.
- A5 macOS host integrity during build, signing, and runtime: command injection, unverified code execution, or unsafe file writes compromise the developer or user workstation.

## Wanted
- W1 Cross-tenant Firestore read, list, write, or deletion bypass across `users/{uid}`. Where: S2. Why: exposes or corrupts another user's encrypted keys and profile (assumed).
- W2 Authentication, OAuth PKCE, or Google identity-binding bypass allowing local or Firebase account takeover. Where: S1. Why: grants access to another user's account and keys (assumed).
- W3 Plaintext leakage, weak protection, or cross-account exposure of BYOK keys, refresh tokens, password hashes, or local session material in storage, logs, URLs, or memory. Where: S1, S3, S4, S5. Why: compromises A1 and A2 (assumed).
- W4 Unauthorized or unconsented audio capture, zombie capture surviving failure/window-close/sign-out, or cross-account leakage of audio/transcripts/preferences. Where: S3, S4, S5. Why: compromises A3 (assumed).
- W5 Unsafe handling of untrusted network/WebSocket/REST/audio payloads causing memory safety issues, injection, or cross-session corruption. Where: S3, S4. Why: compromises A3 and A5 (assumed).
- W6 Shell injection, unsafe temporary file handling, symlink attacks, or unverified packaging in build/verification scripts or static export tooling. Where: S6, S7. Why: compromises A5 (assumed).

## Not wanted
- N1 Absence of macOS App Sandbox entitlement (`com.apple.security.app-sandbox`).
  Reason: handled elsewhere / intentional platform trade-off required for `ScreenCaptureKit` and Carbon global hotkeys. Source: `ARCHITECTURE.md` section 5.1 and `SECURITY_AUDIT.md`.
- N2 Ad-hoc code signing (`--sign -`) in local `Scripts/build.sh` instead of Apple Developer ID signing and notarization.
  Reason: accepted risk for local source builds; release distribution uses Developer ID signing outside this repo. Source: `ARCHITECTURE.md` section 6 and `SECURITY_AUDIT.md`.
- N3 Static third-party web kit files under `landing-page/public/assets/`.
  Reason: out of audit scope per owner request. Source: owner audit scope selection.
- N4 Remote prompt injection in spoken audio altering only the non-privileged text content displayed to P5 (without executing code, exfiltrating secrets, or crossing a privilege boundary).
  Reason: inherent to transcribing untrusted speech to an LLM when no tool/action sink is exposed. Source: `ARCHITECTURE.md` section 4.3 (assumed).

## Validation
- V1 Every finding must name the untrusted principal (`P1`–`P4`), the controlled input or action, the missing or bypassed control with exact file and line, and the concrete affected asset (`A1`–`A5`).
- V2 Findings against `firestore.rules` must trace an exact Firestore request (`get`, `list`, `create`, `update`, `delete`) that passes the rule predicates while violating owner isolation or schema bounds.
- V3 Offline native checks in this repository run via `./Scripts/test_security.sh`, `./Scripts/verify_auth.sh`, and `python3 Scripts/security_scan.py` (unit review itself is read-only and executes no target code).

## Surfaces

### S1 Authentication, OAuth PKCE & Local Session Vault
- paths: `Sources/Auth/**`, `Sources/AI/KeychainHelper.swift`, `Sources/UI/AuthView.swift`, `Sources/UI/GoogleSignInSheet.swift`, `Sources/UI/ApiKeyPromptView.swift`
- reached by: P2, P4, P5
- input: email/password credentials, Google OAuth 2.0 callback URLs (`state`, `code`, `error`), Google userinfo/token responses, Firebase Auth REST JSON, and persisted local session/account records.
- invariants:
  - I1 Google OAuth validates `state`, scheme, `/oauth2callback` path, duplicate parameters, non-empty `code`, and `email_verified`, and enforces an ephemeral browser session (`ASWebAuthenticationSession.prefersEphemeralWebBrowserSession = true`). Enforced: `Sources/Auth/GoogleOAuthService.swift` `makeAuthenticationSession`, `parseCallback`, and `authenticateWithGoogleOAuth`.
  - I2 Local password accounts enforce minimum 12-character passwords and PBKDF2-HMAC-SHA256 (`600,000` rounds, 16-byte random salt, constant-time compare). Enforced: `Sources/Auth/AuthManager.swift` `signUpWithEmail`, `Sources/Auth/AuthStorage.swift` `hashPassword` and `verifyPassword`.
  - I3 Local Google accounts bind verified `googleSubjectId` and reject nil/empty subjects, email-only linking across auth providers, or mismatched subjects; Firebase accounts are stored separately in UID-keyed `firebase_accounts_v1` and local email/password migration requires UID match or verified password. Enforced: `Sources/Auth/AuthManager.swift` `signInWithEmail`, `signInWithGoogle`, `authenticateWithGoogle`, `Sources/Auth/AuthStorage.swift`.
  - I4 Zero `Security.framework` / macOS Keychain linkage; `KeychainCredentialStore` derives per-entry AES-256-GCM keys via `HKDF<SHA256>` from a CSPRNG 256-bit master key stored in an owner-only file (`~/Library/Application Support/MyCluely/vault_master.key`, `0700` dir, `0600` file, `O_NOFOLLOW`, backup-excluded) with GCM AAD (`service:key`) and v1 read-migration; Firebase mode clears local copies of API keys/password hashes and purges `legacy_*` recovery keys via `AuthStorage.purgeLegacyKeys()`; `FirebaseConfig.loadDefault` loads strictly from `Bundle.main` with strict allowlist URL validation. Enforced: `Sources/AI/KeychainHelper.swift`, `Sources/Auth/AuthStorage.swift`, `Sources/Auth/AuthManager.swift`, `Sources/Auth/FirebaseBackendService.swift`.
  - I5 Account switch, sign-out, or deletion rotates `AuthManager.sessionID`, revokes local session storage synchronously before network flushes (`signOutAsync`), cancels tracked cloud sync / launch refresh tasks, enforces monotonic `authAttemptID` and `isDeletingAccount` barriers, fails closed on `AuthError.sessionRevoked` / unverified emails, and updates Firestore with `currentDocument.exists=true`. Enforced: `Sources/Auth/AuthManager.swift`, `Sources/Auth/AuthStorage.swift`, `Sources/Auth/FirebaseBackendService.swift`, `Sources/UI/AuthView.swift`, `Sources/UI/ApiKeyPromptView.swift`.
- sinks: `UserDefaults` reads/writes, `ASWebAuthenticationSession` launch, Firebase Auth/Firestore HTTP requests, `EncryptedCloudCredentials.encrypt`/`decrypt`, and in-memory `UserProfile` hydration.

### S2 Cloud Firestore Security Rules & Config
- paths: `firestore.rules`, `firebase.json`, `firestore.indexes.json`
- reached by: P3, P5
- input: Firestore document paths and payloads for `users/{userId}` and arbitrary other paths.
- invariants:
  - I6 `users/{userId}` allows `get`, `create`, `update`, and `delete` only when `request.auth != null && request.auth.uid == userId && request.auth.token.email_verified == true` (plus email and `sign_in_provider` binding); `list` and all other collections are denied. Enforced: `firestore.rules` `isOwner` and `match /users/{userId}`.
  - I7 Writes enforce strict top-level/nested key allowlists, length/regex bounds, immutability of `uid`, `createdAt`, and `authProvider`, and `EncryptedCloudCredentials` v2 (`aes-gcm-hkdf-sha256-v2` with per-field HKDF + GCM AAD and v1 read compatibility). Enforced: `firestore.rules` `isValidUser`, `uidUnchanged`, `uidNotModified`, `createdAtNotModified`, `authProviderNotModified`, and `Sources/Auth/FirebaseBackendService.swift`.
- sinks: Cloud Firestore document read/write/delete operations.

### S3 AI Network Clients & Ephemeral Transport
- paths: `Sources/AI/GeminiLiveClient.swift`, `Sources/AI/OpenAILiveClient.swift`, `Sources/AI/AnswerService.swift`, `Sources/AI/AsyncOperationEpoch.swift`
- reached by: P1, P2, P5
- input: 16 kHz PCM audio buffers, spoken/typed prompts, provider API keys, and untrusted JSON/PCM WebSocket and REST payloads from Gemini, OpenAI, and OpenRouter.
- invariants:
  - I8 API keys travel only in HTTP headers (`x-goog-api-key`, `Authorization: Bearer`) over `URLSessionConfiguration.ephemeral`, never in URL query parameters; REST responses stream through a strict 1 MB byte cap (`session.bytes(for:)`) with `32,000`-char answer caps. Enforced: `Sources/AI/GeminiLiveClient.swift` `connectWebSocket`, `Sources/AI/OpenAILiveClient.swift` `connectWebSocket`, `Sources/AI/AnswerService.swift` `readBoundedResponseData` and extractors.
  - I9 In-flight async callbacks are fenced by `AsyncOperationEpoch` and `AuthManager.sessionID` so post-stop or post-logout callbacks cannot mutate active state; Live clients enforce `TurnState` character bounds (`800` rolling transcript, `1,000` question, `32,000` answer), FIFO `<= 40` OpenAI transcript eviction, epoch-fenced `64`-buffer PCM playback caps, and bounded `GeminiLiveClient` `goAway` reconnects with synchronous retiring-socket disconnect. Enforced: `Sources/AI/AsyncOperationEpoch.swift`, `Sources/AI/GeminiLiveClient.swift`, `Sources/AI/OpenAILiveClient.swift`.
  - I10 Diagnostics omit spoken text, prompts, raw provider bodies, emails, and key prefixes. Enforced: `Sources/AI/AnswerService.swift`, `Sources/AI/GeminiLiveClient.swift`, `Sources/AI/OpenAILiveClient.swift`.
- sinks: outbound `URLSession` HTTP/WebSocket requests, `JSONSerialization` decoding, `AVAudioPlayerNode` PCM playback, and `@MainActor` `AppState` updates.

### S4 Audio Capture, On-Device Speech & Session State Machine
- paths: `Sources/Audio/**`, `Sources/Speech/**`, `Sources/Model/**`, `Sources/App/**`
- reached by: P1, P4, P5
- input: `CMSampleBuffer` / `AVAudioPCMBuffer` audio frames, `SFSpeechRecognizer` hypotheses, user hotkeys/menus, and `UserDefaults` preference records.
- invariants:
  - I11 Capture starts only on explicit user action after consent, key validation, and macOS TCC checks; closing the Main window, permanent live failure, sign-out, or app quit stops capture via `ListeningSessionController`, and `stop()` clears stale `lastError` in both `.stopped` and `.stopping` phases. Enforced: `Sources/Model/ListeningSessionController.swift` `start`/`stop`/`captureFailed`, `Sources/App/ListeningSessionRuntime.swift`.
  - I12 Local STT enforces `requiresOnDeviceRecognition = true` without silent cloud fallback, and `AppState.clearLiveTranscript()` resets `SpeechTranscriber` and `GeminiLiveClient` shadow buffers (with recognition-task rollover and clear-epoch gating) so erased speech cannot resurrect. Enforced: `Sources/Speech/SpeechTranscriber.swift`, `Sources/AI/GeminiLiveClient.swift`, `Sources/Model/AppState.swift`.
  - I13 `CMBlockBuffer` audio data is deep-copied inside `withExtendedLifetime` before async processing. Enforced: `Sources/Audio/AudioBufferConverter.swift` `convert`.
  - I14 Non-sensitive preferences are isolated per `SHA256(authProvider|accountID)` scope (`mycluely_acct_<hash>_*`) without first-signer unscoped legacy claiming, Q&A history stays RAM-only (max 30 items), and account transitions clear active presentation and MyCluely-owned clipboard entries (`changeCount`-verified). Enforced: `Sources/Model/AppState.swift` `preferenceScope`, `synchronizeAuthentication`, `clearScopedPreferences`, `copySensitiveTextToClipboard`, `clearOwnedClipboardIfUnchanged`.
- sinks: `AVAudioEngine`, `SCStream`, `UnsafeMutablePointer` buffer copies, `SFSpeechRecognizer`, `UserDefaults`, and `NSPasteboard`.

### S5 Desktop Windows, Floating HUD & Settings UI
- paths: `Sources/UI/AppWindowCoordinator.swift`, `Sources/UI/FloatingHUDWindow.swift`, `Sources/UI/FloatingHUDView.swift`, `Sources/UI/MainWindowView.swift`, `Sources/UI/RecentAnswersView.swift`, `Sources/UI/FloatingHUDShowcaseView.swift`, `Sources/UI/PreferencesVaultView.swift`, `Sources/UI/SettingsPopoverView.swift`, `Sources/UI/SettingsWindowView.swift`, `Sources/UI/QuestionAnswerCard.swift`, `Sources/UI/TranscriptLiveView.swift`, `Sources/UI/Theme.swift`
- reached by: P1, P4, P5
- input: rendered AI Markdown/code text, live transcripts, clipboard paste actions, file save dialog paths, and HUD privacy toggles.
- invariants:
  - I15 Floating HUD defaults to `NSWindow.SharingType.none` to exclude overlay contents from screen sharing/capture tools; `MarkdownAnswerView` strips all `.link` and `.imageURL` attributes with `.environment(\.openURL, .discarded)` and linear `O(n)` block parsing capped at `64,000` chars; `MainWindowView` tracks copied state via SHA-256 fingerprint instead of plaintext answer text. Enforced: `Sources/UI/FloatingHUDWindow.swift` `syncWindowBehavior`, `Sources/UI/QuestionAnswerCard.swift`, `Sources/UI/MainWindowView.swift`.
  - I16 Markdown export writes only sanitized Markdown (escaping questions/HTML, neutralizing images/non-`https` links, closing dangling code fences) to a user-selected path from `NSSavePanel`, fenced by `AuthManager.sessionID` / `isAuthenticated` / `!isDeletingAccount` after modal dismissal and without silent clipboard fallback on write failure. Enforced: `Sources/UI/RecentAnswersView.swift` `buildSanitizedMarkdownExport`, `canCommitExport`, `exportMarkdown`.
- sinks: `NSPasteboard`, `NSSavePanel` file writes, `NSWorkspace.shared.open` URL launches, and `NSWindow`/`NSPanel` presentation.

### S6 Build, Packaging, Security Scan & macOS Bundle Metadata
- paths: `Scripts/**`, `Resources/Info.plist`, `Resources/MyCluely.entitlements`
- reached by: P5 (local developer/CI runner; assumed trusted operator, untrusted workspace filenames or tampered artifacts)
- input: repository file paths, environment variables, plist/entitlements XML, and build staging directories.
- invariants:
  - I17 Production builds compile with `-warnings-as-errors`, stage in `/private/tmp` via `mktemp -d`, strip extended attributes, sign with Hardened Runtime, and verify via `codesign --verify --deep --strict`. Enforced: `Scripts/build.sh`.
  - I18 Secret scanner prints only category, file path, and line number, never raw matched values, rejects symlinked `.git` directories and metadata files (`O_NOFOLLOW`), and bounds metadata reads. Enforced: `Scripts/security_scan.py`.
- sinks: shell command execution (`swiftc`, `codesign`, `ditto`, `open`, `xattr`), temporary directory creation, and file packaging.

### S7 Companion Static Web Portal
- paths: `landing-page/src/**`, `landing-page/scripts/**`, `landing-page/next.config.ts`, `landing-page/eslint.config.mjs`, `landing-page/package.json`
- reached by: P2 (public web visitors; static HTML/CSS/JS deployment assumed)
- input: browser navigation, static build HTML processing in `finalize-export.mjs`.
- invariants:
  - I19 Static portal executes no authentication, credential handling, or user-input server routes (`output: "export"`). Enforced: `landing-page/next.config.ts` and `landing-page/scripts/finalize-export.mjs`.
- sinks: HTML attribute/body rewriting in `finalize-export.mjs` and client DOM rendering.

## Global invariants
- G1 No user audio, live transcript, or Q&A answer history is persisted to disk except on explicit user `NSSavePanel` Markdown export. Enforced: `Sources/Model/AppState.swift`, `Sources/UI/RecentAnswersView.swift`.
- G2 No provider API key or session credential is placed in URL query strings, plaintext log output, or committed repository files. Enforced: `Sources/AI/`, `Sources/Auth/`, `.gitignore`.
- G3 Signing out, switching accounts, or deleting an account invalidates active listening, clears RAM transcripts/shadow buffers/history/keys/stale session errors and MyCluely-owned clipboard entries, and isolates subsequent account state. Enforced: `Sources/Auth/AuthManager.swift`, `Sources/Model/AppState.swift`, `Sources/Model/ListeningSessionController.swift`, `Sources/Speech/SpeechTranscriber.swift`, `Sources/AI/GeminiLiveClient.swift`.

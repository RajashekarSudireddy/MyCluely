# MyCluely

Native Swift 6 macOS application with a standard desktop workspace, an optional non-activating Floating HUD, and real-time AI audio question answering.

MyCluely captures microphone audio, driverless macOS system audio (`ScreenCaptureKit`), or both mixed in real time, and answers spoken questions through either **24/7 Cloud Live** bi-directional WebSockets (**Gemini** and **OpenAI**), **On-Device Local STT + Fast REST** (`SFSpeechRecognizer` paired with cascading Gemini 3.8 REST models), or **OpenRouter** (`SFSpeechRecognizer` paired with OpenRouter Chat Completions). Built directly with `AppKit`, `SwiftUI`, and `swiftc`, it ships as a lightweight Hardened Runtime signed `.app` bundle with zero Electron runtime, zero macOS Keychain linkage, and zero external Swift package dependencies.

---

## Key Capabilities

- **Native macOS Workspace + Optional Floating HUD**
  - Resizable dark-mode Main window (`1020x720` default, `760x520` min) with a 4-destination sidebar (**Live Session**, **Recent Answers**, **Floating HUD View**, and **Settings**) and a live **Audio Input RMS** meter.
  - **Live Session** pairs a rolling **Speech Ingestion Feed** with an **Instant AI Response** panel (styled Markdown & code blocks, source/engine switcher, Auto-Answer, Copy, Regenerate, and Speak Aloud).
  - **Recent Answers** retains up to 30 Q&A items in volatile session RAM with live search, filter chips (`All`, `Completed`, `Errors`, `Bookmarked`), pinning, `Copy All`, `Export Markdown`, and one-click `Re-synthesize`.
  - **Preferences & BYOK Vault** (both in-window **Settings** and the standalone `Cmd+,` Settings window) provides **Gemini**, **OpenAI**, and **OpenRouter** selection, an OpenRouter **Model Picker** (grouped presets + `Web Search (Online)` models + custom slug entry), provider-scoped encrypted API key management, audio/privacy controls, and a Global Hotkeys reference, paired with a macOS menu bar status item (`ear.and.waveform`).
  - Optional translucent **Floating HUD** (`440 pt` Full mode / `340x52 pt` Pill mode) built on a non-activating `NSPanel`, configurable from **Floating HUD View** with Anchor Position (`Top Right`, `Top Center`, `Floating Free`), backdrop translucency (`40%–98%`), all-Spaces visibility, and screen-share invisibility (`NSWindow.SharingType.none`).
- **Multi-Provider Answering Modes (Bring Your Own Key)**
  - **Gemini & OpenAI Cloud Live (`WebSockets`):** Low-latency bi-directional audio and text streaming with **Google Gemini Live** (`gemini-4-live` with automatic `gemini-3.8-live` fallback and `gemini-3.8-live-extended-thinking`, plus `googleSearch` grounding) or **OpenAI Live** (`gpt-live-1.1` with automatic `gpt-realtime-2.1` fallback), plus optional spoken voice replies.
  - **Local STT + Fast REST (Gemini / OpenRouter):** Strictly on-device speech transcription via Apple `SFSpeechRecognizer` (with seamless ~60-second session rollover), syntactic question detection with silence debouncing, and grounded REST answers across **Gemini 3.8** (`gemini-3.8-flash` -> `gemini-3.8-flash-lite` -> `gemini-3.8-pro` with `googleSearch`) or **OpenRouter** (`openrouter/auto`, Web Search `:online` / Perplexity Sonar presets, Anthropic, OpenAI, DeepSeek, Llama, Qwen, xAI, or any custom model ID).
- **Driverless Audio Capture & Real-Time Mixing**
  - Select **Microphone** (`AVAudioEngine` with automatic device route-change recovery), **System Audio** (`ScreenCaptureKit` `SCStream` with current-process audio exclusion—no virtual audio driver required), or **System + Mic** mixed in real time at 16 kHz mono.
- **Firebase Cloud Auth, Encrypted Credentials & Privacy**
  - Supports **Firebase Auth** (Email/Password and native **Google Sign-In OAuth 2.0 PKCE** via `ASWebAuthenticationSession`) synced with **Cloud Firestore** (`mycluely-store`), plus an offline PBKDF2-HMAC-SHA256 fallback (`600,000` rounds).
  - Zero macOS Keychain / `Security.framework` linkage: Gemini, OpenAI, and OpenRouter API keys are encrypted client-side with `AES-GCM-256` (`HKDF<SHA256>`) before storage in Cloud Firestore `users/{uid}`, kept in RAM only during active sessions, and transmitted via HTTP headers (`x-goog-api-key` / `Authorization: Bearer`) over ephemeral `URLSession`s.
  - Explicit user **Start** action and consent required per session; audio and transcript history are never written to disk.

---

## Requirements

- **Operating System:** macOS 14.0 (Sonoma) or later
- **Toolchain:** Xcode Command Line Tools / Xcode with Swift 6 (`swiftc`, `codesign`, `ditto`) and Python 3 (for the redacted secret scanner)
- **API Keys (BYOK):**
  - Google Gemini API key — required for **Gemini** Live and **Local STT + Fast REST**
  - OpenAI API key — required when selecting **OpenAI** Live (`gpt-live-1.1`)
  - OpenRouter API key — required when selecting **OpenRouter**
- **Firebase Configuration *(for synced accounts & Google Sign-In)*:** [firebase.json](firebase.json) plus a local untracked `Resources/GoogleService-Info.plist`
- **Companion Web Portal *(Optional)*:** Node.js 20+ and `npm` (for `landing-page/`)

---

## Quick Start

### 1. Verify, Build, and Launch

From the repository root, run the offline verification gate and launch the signed application:

```bash
./Scripts/check.sh
./Scripts/run.sh
```

`./Scripts/build.sh` (run automatically by `check.sh` and `run.sh`) produces:

- `build/MyCluely.app` — Ad-hoc Hardened Runtime signed macOS bundle
- `build/MyCluely.zip` — Metadata-free signed distribution archive

### 2. First-Run Setup

1. **Sign In:** Sign up / sign in with Email & Password or **Continue with Google** (Firebase Auth + OAuth 2.0 PKCE) in the Main window.
2. **Select Provider & Save API Key:** Open **Settings** (`Cmd+,`), select **Gemini**, **OpenAI**, or **OpenRouter**, pick your model, and save that provider's API key (encrypted with AES-GCM-256 and synced to Cloud Firestore when Firebase is configured).
3. **Configure Session:** Choose your **Audio Source** (`Microphone`, `System Audio`, or `System + Mic`) and **Answering Mode** (`24/7 Cloud Live` or `Local STT + Fast REST` for Gemini/OpenAI; OpenRouter runs on-device Speech + REST).
4. **Start Listening:** Click **Start** (or press `Cmd+Shift+P`), confirm the session consent prompt, and approve the requested macOS permissions (**Microphone**, **Screen & System Audio Recording**, and/or **Speech Recognition**).

### 3. Offline UI Preview (No Keys or Permissions Needed)

To inspect the Main workspace, Settings window, Full HUD, and Pill HUD with synthetic audio capture and in-memory credentials:

```bash
./Scripts/preview_native.sh --interactive
```

---

## Window Behavior & Keyboard Shortcuts

- **Explicit Start:** Launching the app, reopening from the Dock, signing in, or saving an API key never starts audio capture automatically.
- **Close vs. Minimize:** Closing the Main window stops audio capture, cancels pending answer generation, and hides the HUD while keeping MyCluely in the Dock. Minimizing (`Cmd+M`) preserves the active listening session.
- **Floating HUD:** Toggle **Show HUD** from the Main window, menu bar, or `Cmd+Shift+H` to display a compact overlay above full-screen apps.

| Shortcut | Scope | Action |
| --- | --- | --- |
| `Cmd + Shift + P` | Global & In-App | Start, pause, or resume listening |
| `Cmd + Shift + H` | Global & In-App | Show or hide the Floating HUD |
| `Cmd + 1` | In-App | Show and focus the Main window |
| `Cmd + ,` | In-App | Open Settings |
| `Cmd + M` | In-App | Minimize the focused standard window, or hide the focused HUD |
| `Cmd + W` | In-App | Close the focused standard window, or hide the focused HUD |
| `Cmd + Q` | In-App | Stop active capture/AI work cleanly and quit |

---

## Development & Verification

### Native macOS Application

| Command | Description |
| --- | --- |
| `./Scripts/check.sh` | Full verification suite: runs offline unit tests, builds & verifies the signed `.app`/`.zip`, and runs the redacted secret scanner. Compiler warnings fail the build. |
| `./Scripts/build.sh` | Compiles `Sources/` via `swiftc -O -warnings-as-errors`, strips Finder extended attributes, and signs `build/MyCluely.app`. |
| `./Scripts/test_security.sh` | Runs 9 isolated offline test suites covering auth/Firebase AES-GCM sync, OpenAI/Gemini resampling & setup retry, question detection, audio conversion/mixing, async epochs, Gemini/OpenRouter REST fallback, session lifecycle, and presentation state. |
| `./Scripts/preview_native.sh` | Automated layout assertion pass rendering 11 native dark-mode views (`live-default`, `live-minimum`, `recent-answers`, `floating-hud-view`, `main-settings`, `settings`, `settings-openrouter`, `hud-full`, `hud-pill`, `api-key`, `sign-in`) into `.tmp/native-preview/screenshots/`. |
| `./Scripts/verify_auth.sh` | Read-only local inspector reporting legacy `UserDefaults` migration status, encrypted session markers, Firebase config presence, and `Security.framework` / `SecItem` absence in `build/MyCluely.app`. |
| `python3 Scripts/security_scan.py` | Heuristic, redacted scan of source files and Git objects for credential patterns, emails, and local paths. |

To clean local build outputs and temporary test artifacts:

```bash
rm -rf build .build .tmp
```

### Companion Web Portal (`landing-page/`)

The repository includes a Next.js 16 + React 19 + Tailwind CSS v4 product and architecture portal in [landing-page/](landing-page/) (serves on port `3000` in development):

```bash
cd landing-page
npm install
npm run dev
```

```bash
# Lint and production build verification
cd landing-page
npm run lint
npm run build
```

---

## Repository Structure

```text
MyCluely/
├── Sources/
│   ├── App/            # @main entrypoint, AppDelegate, menus, global hotkeys, runtime wiring
│   ├── Model/          # AppState, ListeningSessionController state machine, QAItem
│   ├── UI/             # AppWindowCoordinator, Main/RecentAnswers/HUDShowcase/PreferencesVault/Settings views, FloatingHUDWindow, Theme
│   ├── Audio/          # AudioManager mixer, AudioBufferConverter, Mic & ScreenCaptureKit taps
│   ├── Speech/         # On-device SpeechTranscriber & syntactic QuestionDetector
│   ├── AI/             # GeminiLiveClient, OpenAILiveClient, AnswerService (Gemini/OpenRouter), zero-Keychain store
│   └── Auth/           # AuthManager, FirebaseBackendService, AuthStorage, GoogleOAuthService (PKCE)
├── Resources/          # Info.plist, MyCluely.entitlements, AppIcon.icns
├── Scripts/            # Build, run, offline test, native preview, auth audit, and secret-scan automation
├── Tests/              # Offline unit test suites and native AppKit/SwiftUI layout fixtures
├── docs/               # macOS native window migration scope and verification record
├── .agents/skills/     # Portable agent skills (project-docs, brag) shared across coding agents
├── landing-page/       # Next.js 16 + React 19 + Tailwind CSS v4 companion showcase
├── firebase.json       # Cloud Firestore database config (mycluely-store)
├── firestore.rules     # Owner-scoped Cloud Firestore security rules
├── firestore.indexes.json
├── AGENTS.md           # Canonical working rules, UI frame budgets, and verification gates
├── CLAUDE.md           # Thin pointer shim importing AGENTS.md for Claude Code
├── ARCHITECTURE.md     # Deep technical architecture, runtime data flow, and boundary specs
├── HANDOFF.md          # Current-session task snapshot and handoff notes
├── SECURITY_AUDIT.md   # Security, credential vault, privacy, and publication audit report
├── THIRD_PARTY_NOTICES.md
└── LICENSE             # MIT License
```

*(Local build outputs such as `build/`, `.build/`, `.tmp/`, and untracked `Resources/GoogleService-Info.plist` or standalone `*.swiftmodule` / `*.pcm` caches are excluded via [.gitignore](.gitignore).)*

---

## Documentation & Security

- **[ARCHITECTURE.md](ARCHITECTURE.md):** End-to-end runtime data flow, concurrency epochs, audio mixing pipeline, WebSocket/REST engines, Firebase/Firestore schema, and direct `swiftc` packaging mechanics.
- **[AGENTS.md](AGENTS.md):** Operational rules, UI geometry budgets, session lifecycle invariants, and verification commands for contributors and coding agents.
- **[SECURITY_AUDIT.md](SECURITY_AUDIT.md):** Security review and baseline documentation alongside Firebase rule/credential boundaries in [firestore.rules](firestore.rules).
- **[docs/MACOS_MIGRATION.md](docs/MACOS_MIGRATION.md):** Native macOS workspace migration scope, phase gates, and verification evidence.
- **[landing-page/README.md](landing-page/README.md):** Section map and development commands for the companion web portal.

---

## License

Released under the [MIT License](LICENSE). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for included SIL Open Font License notices (`Inter` and `Roboto Mono`) and companion web dependency attributions.

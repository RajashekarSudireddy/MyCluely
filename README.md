# MyCluely

Native Swift 6 macOS application with a standard desktop workspace, an optional non-activating Floating HUD, and real-time AI audio question answering.

MyCluely captures microphone audio, driverless macOS system audio (`ScreenCaptureKit`), or both mixed in real time, and answers spoken questions through either **24/7 Cloud Live** bi-directional WebSockets (Google Gemini 3.8 Live and OpenAI Live) or **On-Device Local STT + Fast REST** (`SFSpeechRecognizer` paired with cascading Gemini 3.8 REST models). Built directly with `AppKit`, `SwiftUI`, and `swiftc`, it ships as a `~4.4 MB` Hardened Runtime signed `.app` bundle with zero Electron runtime and zero external Swift package dependencies.

---

## Key Capabilities

- **Native macOS Workspace + Optional Floating HUD**
  - Resizable Main window (`1020x720` default) with **Live Session** transcript/answer views and **Recent Answers** (up to 30 items retained in memory per session).
  - Dedicated scrollable **Settings** window (`Cmd+,`) and macOS menu bar status item (`ear.and.waveform`).
  - Optional glassmorphic **Floating HUD** (`440 pt` Full mode / `340x52 pt` Pill mode) built on a non-activating `NSPanel` that floats above full-screen spaces without stealing keyboard focus.
- **Dual Answering Modes (Bring Your Own Key)**
  - **24/7 Cloud Live (`WebSockets`):** Low-latency bi-directional audio and text streaming with **Google Gemini Live** (`gemini-3.8-live` and `gemini-3.8-live-extended-thinking`) or **OpenAI Live** (`gpt-live-1.1` with automatic `gpt-realtime-2.1` fallback), plus optional spoken voice replies.
  - **Local STT + Fast REST:** Strictly on-device speech transcription via Apple `SFSpeechRecognizer` (with seamless ~60-second session rollover), syntactic question detection with silence debouncing, and cascading **Gemini 3.8** REST answers (`gemini-3.8-flash` -> `gemini-3.8-flash-lite` -> `gemini-3.8-pro`).
- **Driverless Audio Capture & Real-Time Mixing**
  - Select **Microphone** (`AVAudioEngine` with automatic device route-change recovery), **System Audio** (`ScreenCaptureKit` `SCStream` with current-process audio exclusion—no virtual audio driver required), or **System + Mic** mixed in real time at 16 kHz mono.
- **Local-First Security & Privacy**
  - Local accounts use **PBKDF2-HMAC-SHA256** (`600,000` rounds, 128-bit random salt, 12-character minimum password) alongside native **Google OAuth 2.0 PKCE** (`ASWebAuthenticationSession`).
  - Account records and per-account API keys are isolated in **Apple Keychain** (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`); API keys authenticate via HTTP headers (`x-goog-api-key` / `Authorization`) over ephemeral `URLSession`s.
  - Explicit user **Start** action and consent required per session; audio and transcript history are never written to disk.

---

## Requirements

- **Operating System:** macOS 14.0 (Sonoma) or later
- **Toolchain:** Xcode Command Line Tools / Xcode with Swift 6 (`swiftc`, `codesign`, `ditto`) and Python 3 (for the redacted secret scanner)
- **API Keys (BYOK):**
  - Google Gemini API key — required for **Google Gemini Live** and **Local STT + Fast REST**
  - OpenAI API key — required when selecting **OpenAI Live**
  - *(Optional)* Google iOS/macOS OAuth 2.0 Client ID — only required if signing in via Google OAuth instead of a local email/password account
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

1. **Sign In:** Create a local account (12+ character password) or sign in with Google OAuth in the Main window.
2. **Save API Key:** Open **Settings** (`Cmd+,`) or use the onboarding prompt to save your Gemini and/or OpenAI API key to Apple Keychain.
3. **Configure Session:** Choose your **Audio Source** (`Microphone`, `System Audio`, or `System + Mic`) and **Answering Mode** (`24/7 Cloud Live` or `Local STT + Fast REST`).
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
| `./Scripts/test_security.sh` | Runs 9 isolated offline test suites covering auth/Keychain migration, OpenAI resampling/turn state, question detection, audio conversion/mixing, async epochs, REST fallback, session lifecycle, and presentation state. |
| `./Scripts/preview_native.sh` | Automated layout assertion pass rendering native windows and HUD frames into `.tmp/native-preview/screenshots/`. |
| `./Scripts/verify_auth.sh` | Read-only local inspector reporting legacy `UserDefaults` migration status and Keychain item presence without printing secrets. |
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
│   ├── UI/             # AppWindowCoordinator, Main/Settings views, FloatingHUDWindow, Theme
│   ├── Audio/          # AudioManager mixer, AudioBufferConverter, Mic & ScreenCaptureKit taps
│   ├── Speech/         # On-device SpeechTranscriber & syntactic QuestionDetector
│   ├── AI/             # GeminiLiveClient, OpenAILiveClient, AnswerService, KeychainHelper
│   └── Auth/           # AuthManager, PBKDF2 AuthStorage, GoogleOAuthService (PKCE)
├── Resources/          # Info.plist, MyCluely.entitlements, AppIcon.icns
├── Scripts/            # Build, run, offline test, native preview, and secret-scan automation
├── Tests/              # Offline unit test suites and native AppKit/SwiftUI layout fixtures
├── docs/               # macOS native window migration scope and verification record
├── .agents/skills/     # Portable agent skills (project-docs) shared across coding agents
├── landing-page/       # Next.js 16 + React 19 + Tailwind CSS v4 companion showcase
├── AGENTS.md           # Canonical working rules, UI frame budgets, and verification gates
├── CLAUDE.md           # Thin pointer shim importing AGENTS.md for Claude Code
├── ARCHITECTURE.md     # Deep technical architecture, runtime data flow, and boundary specs
├── HANDOFF.md          # Current-session task snapshot and handoff notes
├── SECURITY_AUDIT.md   # Security, credential vault, privacy, and publication audit report
├── THIRD_PARTY_NOTICES.md
└── LICENSE             # MIT License
```

*(Local build outputs such as `build/`, `.build/`, `.tmp/`, and any standalone `*.swiftmodule` / `*.pcm` compiler caches are excluded via [.gitignore](.gitignore).)*

---

## Documentation & Security

- **[ARCHITECTURE.md](ARCHITECTURE.md):** End-to-end runtime data flow, concurrency epochs, audio mixing pipeline, WebSocket/REST engines, Keychain schema, and direct `swiftc` packaging mechanics.
- **[AGENTS.md](AGENTS.md):** Operational rules, UI geometry budgets, session lifecycle invariants, and verification commands for contributors and coding agents.
- **[SECURITY_AUDIT.md](SECURITY_AUDIT.md):** Detailed security review covering Keychain credential isolation, OAuth PKCE validation, log redaction, privacy disclosures, and release checklists.
- **[docs/MACOS_MIGRATION.md](docs/MACOS_MIGRATION.md):** Native macOS workspace migration scope, phase gates, and verification evidence.
- **[landing-page/README.md](landing-page/README.md):** Section map and development commands for the companion web portal.

---

## License

Released under the [MIT License](LICENSE). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for included SIL Open Font License notices (`Inter` and `Roboto Mono`) and companion web dependency attributions.

# MyCluely Companion Web Portal (`landing-page/`)

Next.js 16 + React 19 + Tailwind CSS v4 marketing and technical showcase for **MyCluely**, the native Swift 6 macOS 14+ AI speech workspace and optional Floating HUD located in the parent repository.

## Alignment with Native App Specifications

All copy, architecture layers, keyboard shortcuts, and model catalogs in `src/` mirror the production Swift sources documented in `../AGENTS.md` and `../ARCHITECTURE.md`:

- **Windows & Shortcuts**: Resizable Main Workspace (`1020×720` default, `760×520` min), standalone scrollable Settings window (`420×640`, `⌘,`), optional non-activating Floating HUD (`440pt` full / `340pt` pill), and Carbon global hotkeys (`⌘⇧H` HUD toggle, `⌘⇧P` pause/resume).
- **Authentication & Vault**: Local PBKDF2-HMAC-SHA256 (600,000 iterations) and Google OAuth 2.0 PKCE accounts with per-account BYOK API keys isolated in Apple Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`).
- **AI Engines & Audio**: Gemini 3.8 Live (`gemini-3.8-live` and `gemini-3.8-live-extended-thinking` with 2,048-token budget), OpenAI Live (`gpt-live-1.1` with automatic `gpt-realtime-2.1` fallback), on-device Apple `SFSpeechRecognizer` with cascading Gemini 3.8 REST (`gemini-3.8-flash` -> `flash-lite` -> `pro`), and real-time 1.0x `AVAudioEngine` + `ScreenCaptureKit` audio mixing.
- **Packaging**: Direct `swiftc` CLI compilation into a `~4.4 MB` Hardened Runtime signed `build/MyCluely.app` (`1.7 MB` `build/MyCluely.zip`), with zero Electron.

## Page Sections & Anchors

| Section ID | Component | Purpose |
|---|---|---|
| `#top` | `src/app/page.tsx` + `src/components/Hero.tsx` | Hero overview, interactive HUD preview card, and verified bundle metrics. |
| `#features` | `src/components/Features.tsx` | Eight capability cards covering live engines, audio mixing, windows, and vault security. |
| `#how-it-works` | `src/components/HowItWorks.tsx` | Four-step local build, authentication, Keychain BYOK setup, and session workflow. |
| `#architecture` | `src/components/Architecture.tsx` | Four-layer Swift 6 architecture diagram and native framework stack. |
| `#pricing` | `src/components/Pricing.tsx` | Open-source MIT / BYOK operating modes (Local STT + REST, Cloud Live, Custom Fork). |
| `#faq` | `src/components/FAQ.tsx` | Interactive accordion answering security, audio, windowing, and model questions. |
| `#get-started` | `src/components/CTA.tsx` | Copyable `./Scripts/check.sh && ./Scripts/run.sh` quick-build terminal card. |

## Local Development

Install dependencies once when online, then start the development server (serves on port `3000` by default) or run a production build:

```bash
cd landing-page
npm install
npm run dev
```

```bash
# Lint and production build check
npm run lint
npm run build
```

To build and verify the native macOS application itself from the repository root:

```bash
./Scripts/check.sh && ./Scripts/run.sh
```

# MyCluely Web Portal

Static marketing and architecture portal for **MyCluely** (macOS 14.0+ / Swift 6), built with Next.js 16 (`output: "export"`), React 19, and the `design-taste-frontend` (`tasteskill 2.5.1`) component system.

## Architecture & Visual System

- **Static HTML Pipeline:** `next build --webpack && node scripts/finalize-export.mjs` renders React Server Components (`src/app/`) into `out/index.html`, `out/privacy.html`, and `out/terms.html`, strips React runtime hydration payloads so `public/assets/system.js`, `motion.js`, `layout.js`, and `diagrams/mount.js` run cleanly, and syncs kit stylesheets and `:root` tokens.
- **Dealt Visual Contract:** `forest-pale-lime` dark theme (`#0f1f10` base, `#162a17` surface, `#c6f19d` accent), `Instrument Sans` + `DM Mono` (`instrument` pairing), `sharp` radii, `sky` lit ground, and `tonal` buttons.
- **Page Sections (`src/components/`):**
  1. `Navbar.tsx` + `Hero.tsx` — `hero--centred` layout with `gradient-mesh` WebGL backdrop and a live dark Floating HUD preview (`440 pt`, `NSWindow.SharingType.none`, `Cmd+Shift+H`, `Cmd+Shift+P`).
  2. `WorkspaceApp.tsx` — Two-pane `.app.ui` workspace (`Live Session`, `Recent Answers`, `Floating HUD`, `Settings`) reflecting the `1020x720` AppKit window (`close` stops capture; `minimize` preserves active listening).
  3. `Features.tsx` — Four `features-2x2` cards covering 16 kHz unity-gain mixing (`4,800`-frame buffer, `180 ms` mic-stall drain), the non-activating Floating HUD (`440 pt` / `340x52 pt` Pill), Zero macOS Keychain storage (`Security.framework` unlinked, Cloud Firestore `mycluely-store` AES-GCM-256 + `HKDF-SHA256`, RAM-only secrets), and a pulsing `lanes` provider routing diagram.
  4. `StatementMoment.tsx` — Scroll-scrubbed `letters-assemble` statement (`No Keychain prompts`) on `.bg-dusk`.
  5. `BuildArchitecture.tsx` — Split `swiftc` build card (`~4.4 MB` `.app`, `1.7 MB` `.zip`, `9` offline security/unit suites, `420x640` `Cmd+,` Settings) paired with an animated `terminal-run` panel (`./Scripts/check.sh`).
  6. `ModesPricing.tsx` — Three BYOK provider mode cards: **Local STT + REST** (`SFSpeechRecognizer` `1.1s` debounce + `gemini-3.8-flash` → `flash-lite` → `pro`), **Cloud Live Streaming** (`gemini-4-live` → `gemini-3.8-live` fallback, `gemini-3.8-live-extended-thinking` 2,048-token budget, `gpt-live-1.1` → `gpt-realtime-2.1`), and **OpenRouter Multi-Model** (`openrouter/auto`, `anthropic/claude-3.7-sonnet`, `openai/gpt-4.1-mini`, `openrouter/auto:online`, `perplexity/sonar-pro`, `perplexity/sonar`).
  7. `FAQ.tsx` + `Footer.tsx` — Open `.faq` split on `.bg-band.bg-bleed` (no accordions) followed by `footer--dark` (`close--type` CTA + `privacy.html` and `terms.html`).

## Development & Verification

Run from inside `landing-page/`:

```bash
npm ci
npm run lint
npm run build
```

Static checks and headless Chrome verification (via `design-taste-frontend`):

- `copy-lint.mjs out/index.html --kind software`
- `public/assets/layout/check.mjs --url out/index.html --root out --profile .taste-skill/chrome-layout-check --sizes 1440x900,1024x768,820x1180,768x1024,390x844 --shots shots/layout`
- `shoot.mjs --url out/index.html --root out --profile .taste-skill/chrome-shoot --w 1440 --h 900 --out shots/1440.png --tiles shots/tiles-1440`
- `perf.mjs out/index.html --root out`
- `consistency.mjs out/index.html --root out --profile .taste-skill/chrome-consistency`
- `gate.mjs out/index.html --root out`

# MyCluely icon

The concept is **listening → clarity**: an open conversation bubble forms a C,
three audio bars represent live listening, and a cyan spark represents an answer
arriving. The electric blue comes from the native app's `Theme.accentColor`;
soft lighting and continuous tile corners echo its floating glass HUD.

## Files

- `MyCluely.svg` — the primary app icon, with a 1024 × 1024 viewBox and a
  transparent canvas surrounding the inset macOS-style tile.
- `MyCluely-symbol.svg` — the same mark without the tile or effects. Uses
  `currentColor` when embedded inline, and defaults to black when opened alone.
- `MyCluely-preview.png` — a 1024 × 1024 transparent PNG preview of the primary SVG.

Both SVGs contain editable vector geometry, accessible titles and descriptions,
and no fonts, scripts, embedded bitmaps, or external assets. The primary icon
uses standard SVG gradients and shadows; the symbol uses only filled shapes.

The artwork was visually checked at 16, 24, 32, 64, and 128 pixels. Keep the
monochrome version for compact UI contexts that do not need the blue tile.
When inlining multiple copies of the primary SVG on one page, give each copy's
definition IDs and references a unique prefix.

These are design assets. Native macOS bundle installation uses an `.icns`
export and a `CFBundleIconFile` entry; the app's packaging has not been changed.

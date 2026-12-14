import fs from "node:fs";
import path from "node:path";

const root = path.resolve(import.meta.dirname, "..");
const outDir = path.join(root, "out");
const pageCss = fs.readFileSync(path.join(root, "src", "app", "globals.css"), "utf8").trim();

const TOKEN_CSS = `:root {
  --p-bg: #0f1f10; --p-surface: #162a17; --p-ink: #ffffff; --p-muted: #9aa39a;
  --p-accent: #c6f19d; --p-accent-ink: #0f1f10; --p-action: #c6f19d; --p-action-ink: #0f1f10;
  --p-inv-bg: #ffffff; --p-inv-surface: #ecedec; --p-inv-ink: #0f1f10; --p-inv-muted: #606c60;
  --p-inv-accent: #0f1f10; --p-inv-accent-ink: #ffffff; --p-inv-action: #0f1f10; --p-inv-action-ink: #ffffff;
  --font-display: "Instrument Sans", system-ui, sans-serif;
  --font-text: "Instrument Sans", system-ui, sans-serif;
  --font-mono: "DM Mono", ui-monospace, "SFMono-Regular", Menlo, Consolas, monospace;
  --display-weight: 500;
  --display-tracking: -0.028em;
  --display-tracking-xl: -0.036em;
  --display-stretch: 96%;
  --ly-scale: 1.04;
}`;

const ROUTE_META = {
  "index.html": {
    title: "MyCluely — macOS AI speech workspace for live calls",
    description:
      "Signed ~4.4 MB Swift 6 macOS 14+ AI speech workspace and optional Floating HUD for live calls using Gemini 4 Live, OpenAI Live, OpenRouter, and Apple Speech.",
  },
  "privacy.html": {
    title: "Privacy — MyCluely",
    description:
      "How MyCluely processes live microphone and ScreenCaptureKit audio in RAM, encrypts BYOK keys in Cloud Firestore, and avoids macOS Keychain.",
  },
  "terms.html": {
    title: "Terms — MyCluely",
    description:
      "Usage terms for the MyCluely native Swift 6 macOS workspace, local build scripts, and bring-your-own API keys.",
  },
};

function escapeAttr(val) {
  return String(val).replace(/&/g, "&amp;").replace(/"/g, "&quot;");
}

function escapeHtml(val) {
  return String(val).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

function buildHead(meta, isHome) {
  const fragmentLinks = isHome
    ? `<link rel="stylesheet" href="assets/ui/base.css">
<link rel="stylesheet" href="assets/ui/window/fragment.css">
<link rel="stylesheet" href="assets/ui/chat/fragment.css">
<link rel="stylesheet" href="assets/ui/voice/fragment.css">
<link rel="stylesheet" href="assets/ui/toggles/fragment.css">
<link rel="stylesheet" href="assets/ui/notify/fragment.css">
<link rel="stylesheet" href="assets/ui/terminal-run/fragment.css">
<link rel="stylesheet" href="assets/diagrams/diagram.css">
`
    : `<link rel="stylesheet" href="assets/ui/base.css">
`;

  const momentPreloads = isHome
    ? `<script>document.documentElement.classList.add('mo-js');setTimeout(()=>document.documentElement.classList.add('mo-safe'),2500)</script>
<link rel="modulepreload" href="assets/moments/moments.js">
<link rel="modulepreload" href="assets/moments/lib.js">
<link rel="modulepreload" href="assets/moments/letters-assemble/moment.js">
`
    : "";

  return `<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="site-kind" content="software">
<meta name="page-type" content="software">
<title>${escapeHtml(meta.title)}</title>
<meta name="description" content="${escapeAttr(meta.description)}">
<meta name="theme-color" content="#0f1f10">
<meta property="og:type" content="website">
<meta property="og:title" content="${escapeAttr(meta.title)}">
<meta property="og:description" content="${escapeAttr(meta.description)}">
<meta property="og:image" content="share.jpg">
<meta name="twitter:card" content="summary_large_image">
<link rel="icon" href="favicon.svg" type="image/svg+xml">
<link rel="preconnect" href="https://fonts.googleapis.com">
<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link href="https://fonts.googleapis.com/css2?family=Instrument+Sans:wdth,wght@75..100,400..700&family=DM+Mono:wght@400;500&display=swap" rel="stylesheet">
<link rel="stylesheet" href="assets/system.css">
<link rel="stylesheet" href="assets/ui/cards.css">
<link rel="stylesheet" href="assets/motion/motion.css">
<link rel="stylesheet" href="assets/backgrounds/backgrounds.css">
<link rel="stylesheet" href="assets/layout/layout.css">
<link rel="stylesheet" href="assets/icons/icon.css">
<style>
${TOKEN_CSS}
</style>
${fragmentLinks}<style>
${pageCss}
</style>
<script>document.documentElement.classList.add('m-enter');setTimeout(()=>document.documentElement.classList.add('m-enter-done'),700)</script>
<script src="assets/backgrounds/backgrounds.js"></script>
${momentPreloads}`.trim();
}

function finalizeHtml(filename) {
  const filePath = path.join(outDir, filename);
  if (!fs.existsSync(filePath)) {
    throw new Error(`Missing exported HTML file: ${filePath}`);
  }
  const raw = fs.readFileSync(filePath, "utf8");
  const bodyMatch = raw.match(/<body\b[^>]*>([\s\S]*?)<\/body>/i);
  if (!bodyMatch) {
    throw new Error(`Could not find <body> in ${filename}`);
  }

  let bodyInner = bodyMatch[1]
    .replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, "")
    .replace(/<link\b[^>]*href=["'][^"']*\/_next\/[^"']*["'][^>]*>/gi, "")
    .replace(/<!--\$?\/?-->/g, "")
    .replace(/<div hidden="">\s*<\/div>/gi, "")
    .replace(/data-diagram="([^"]*)"/g, (_, val) => {
      const decoded = val
        .replace(/&quot;/g, '"')
        .replace(/&amp;/g, "&")
        .replace(/&lt;/g, "<")
        .replace(/&gt;/g, ">")
        .replace(/'/g, "&#39;");
      return `data-diagram='${decoded}'`;
    })
    .trim();

  const isHome = filename === "index.html";
  const tailScripts = isHome
    ? `<script type="module" src="assets/system.js"></script>
<script type="module" src="assets/motion/motion.js"></script>
<script type="module" src="assets/layout/layout.js"></script>
<script type="module" src="assets/diagrams/mount.js"></script>`
    : `<script type="module" src="assets/system.js"></script>
<script type="module" src="assets/motion/motion.js"></script>
<script type="module" src="assets/layout/layout.js"></script>`;

  const meta = ROUTE_META[filename];
  const html = `<!doctype html>
<html lang="en" data-type="software" data-radius="sharp" data-ground="sky" data-buttons="tonal" data-motion>
<head>
${buildHead(meta, isHome)}
</head>
<body>
${bodyInner}
${tailScripts}
</body>
</html>
`;

  fs.writeFileSync(filePath, html, "utf8");
}

for (const name of Object.keys(ROUTE_META)) {
  finalizeHtml(name);
}

const nextStaticDir = path.join(outDir, "_next");
if (fs.existsSync(nextStaticDir)) {
  fs.rmSync(nextStaticDir, { recursive: true, force: true });
}
console.log("Finalized static HTML export:", Object.keys(ROUTE_META).join(", "));

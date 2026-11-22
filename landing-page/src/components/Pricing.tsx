import SectionHead from "./SectionHead";

const plans = [
  {
    name: "Local STT + REST",
    badge: "On-device speech",
    priceLabel: "$0",
    period: "open-source app + BYOK Gemini key",
    description:
      "Keep speech-to-text strictly on your Mac and send only detected question text over HTTPS.",
    features: [
      "On-device Apple SFSpeechRecognizer (en-US fallback)",
      "Seamless 60-second recognition rollover",
      "Grammar + 0.8s silence debounce question detector",
      "Gemini 3.8 REST cascade (3.8-flash → flash-lite → pro)",
      "Bounded live transcript context per prompt",
      "Main Workspace (1020×720), Settings (⌘,), & HUD (⌘⇧H)",
    ],
    cta: "Build & Run Local Mode",
    href: "#get-started",
    highlighted: false,
  },
  {
    name: "Cloud Live Streaming",
    badge: "Default real-time mode",
    priceLabel: "$0",
    period: "open-source app + BYOK provider usage",
    description:
      "Stream bi-directional PCM audio over WebSockets for token-by-token live transcripts and answers.",
    features: [
      "Gemini 3.8 Live & Extended Thinking (2,048-token budget)",
      "OpenAI Live (gpt-live-1.1 with gpt-realtime-2.1 fallback)",
      "Mic, System Audio, or 1.0x mixed System + Mic",
      "Optional spoken audio answers with instant ⌘⇧P cutoff",
      "Per-account keys isolated in Apple Keychain",
      "Up to 30 in-memory Recent Answers per session",
    ],
    cta: "Get Started with Live Mode",
    href: "#get-started",
    highlighted: true,
  },
  {
    name: "Self-Built Custom Fork",
    badge: "MIT source tree",
    priceLabel: "MIT",
    period: "direct swiftc toolchain",
    description:
      "Inspect, audit, and customize every Swift module, security test, and UI frame budget locally.",
    features: [
      "~4.4 MB signed MyCluely.app & 1.7 MB MyCluely.zip",
      "Hardened Runtime ad-hoc codesigning out of the box",
      "Offline auth, audio, lifecycle & presentation test suites",
      "Redacted secret & path scanner (Scripts/security_scan.py)",
      "Native layout preview harness (Scripts/preview_native.sh)",
      "Zero SaaS lock-in, zero telemetry servers",
    ],
    cta: "Explore Architecture",
    href: "#architecture",
    highlighted: false,
  },
];

function CheckIcon() {
  return (
    <svg
      className="w-4 h-4 mt-1 shrink-0 text-structural"
      fill="none"
      viewBox="0 0 24 24"
      stroke="currentColor"
      aria-hidden="true"
    >
      <path
        strokeLinecap="round"
        strokeLinejoin="round"
        strokeWidth={2}
        d="M5 13l4 4L19 7"
      />
    </svg>
  );
}

export default function Pricing() {
  return (
    <section id="pricing" className="section">
      <div className="wrap">
        <SectionHead
          index="04"
          label="Modes & BYOK"
          title="Open-source software, bring your own key"
          copy="MyCluely has no subscription wall, no middleman proxy servers, and no synthetic SaaS tiers. Build the native macOS app for free under the MIT License and pay only your chosen AI provider directly."
        />

        <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
          {plans.map((plan) => (
            <div
              key={plan.name}
              className={
                plan.highlighted
                  ? "content-card"
                  : "panel p-6 grid gap-4 content-start"
              }
            >
              <p className="label text-paper">{plan.badge}</p>
              <h3 className="type-h2">{plan.name}</h3>
              <p className="text-sm text-muted leading-relaxed">
                {plan.description}
              </p>

              <div className="flex items-baseline gap-2">
                <span className="type-h1">{plan.priceLabel}</span>
                <span className="text-sm text-muted">/ {plan.period}</span>
              </div>

              <a
                href={plan.href}
                className={`btn w-full ${
                  plan.highlighted ? "btn-primary" : "btn-secondary"
                }`}
              >
                {plan.cta}
              </a>

              <ul className="space-y-3 pt-2 border-t border-hairline">
                {plan.features.map((feature) => (
                  <li key={feature} className="flex items-start gap-3">
                    <CheckIcon />
                    <span className="text-sm text-paper">{feature}</span>
                  </li>
                ))}
              </ul>
            </div>
          ))}
        </div>
      </div>
    </section>
  );
}

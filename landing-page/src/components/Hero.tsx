const eqHeights = [
  42, 68, 30, 55, 80, 48, 62, 35, 72, 50, 88, 44, 60, 28, 66, 52, 76, 40,
  58, 46,
];
const hotBarIndex = 10;

const metrics = [
  { label: "Signed .app", value: "~4.4 MB" },
  { label: "Signed .zip", value: "1.7 MB" },
  { label: "Audio Frame", value: "100ms" },
  { label: "Electron", value: "Zero" },
];

export default function Hero() {
  return (
    <section className="section">
      <div className="wrap pt-16 sm:pt-20">
        <div className="hero-grid">
          {/* Intro */}
          <div>
            <p className="kicker">
              Native Swift 6 workspace + floating HUD for macOS 14+
            </p>
            <h1 className="type-display mt-4">
              Your AI ear for every conversation.
            </h1>
            <p className="lede mt-6">
              A resizable macOS workspace (1020×720), dedicated Settings window
              (⌘,), and optional non-activating Floating HUD (⌘⇧H) that captures
              mic and system audio, then streams answers via Gemini 3.8 Live,
              OpenAI Live, or on-device Apple Speech.
            </p>
            <div className="flex flex-col sm:flex-row gap-3 mt-6">
              <a href="#get-started" className="btn btn-primary">
                <span className="flex items-center gap-2">
                  Build &amp; Run on macOS
                  <svg
                    className="w-4 h-4"
                    fill="none"
                    viewBox="0 0 24 24"
                    stroke="currentColor"
                    aria-hidden="true"
                  >
                    <path
                      strokeLinecap="round"
                      strokeLinejoin="round"
                      strokeWidth={2}
                      d="M17 8l4 4m0 0l-4 4m4-4H3"
                    />
                  </svg>
                </span>
              </a>
              <a href="#how-it-works" className="btn btn-secondary">
                See how it works
              </a>
            </div>
          </div>

          {/* HUD mockup */}
          <aside className="panel p-6" aria-label="MyCluely HUD preview">
            <div className="flex items-center justify-between mb-4">
              <div className="flex items-center gap-2">
                <span
                  className="flex items-center justify-center w-6 h-6 rounded-lg bg-accent text-ink"
                  aria-hidden="true"
                >
                  <svg
                    className="w-3.5 h-3.5"
                    viewBox="0 0 24 24"
                    fill="none"
                    stroke="currentColor"
                    strokeWidth={2.4}
                    strokeLinecap="round"
                    strokeLinejoin="round"
                  >
                    <path d="M5 13v-2" />
                    <path d="M9 17V7" />
                    <path d="M13 19V5" />
                    <path d="M17 15V9" />
                  </svg>
                </span>
                <span className="text-paper text-sm font-semibold">
                  MyCluely
                </span>
                <span className="label text-muted">440pt HUD</span>
              </div>
              <span className="flex items-center gap-2">
                <span
                  className="w-2 h-2 rounded-lg bg-accent"
                  aria-hidden="true"
                />
                <span className="label">Listening · ⌘⇧P</span>
              </span>
            </div>

            {/* Equalizer */}
            <div className="flex items-end gap-1 h-8 mb-4" aria-hidden="true">
              {eqHeights.map((height, i) => (
                <div
                  key={i}
                  className={`eq-bar flex-1 ${
                    i === hotBarIndex ? "eq-bar-hot" : ""
                  }`}
                  style={{ height: `${height}%` }}
                />
              ))}
            </div>

            {/* Transcript */}
            <div className="rounded-lg border border-hairline bg-coal p-3 mb-3">
              <p className="label mb-1">Live Transcript · System + Mic</p>
              <p className="text-sm text-paper leading-relaxed">
                &ldquo;…can you explain how OAuth 2.0 PKCE protects native
                desktop apps without a client secret?&rdquo;
              </p>
            </div>

            {/* Answer */}
            <div className="rounded-lg border border-hairline bg-coal p-3">
              <p className="label mb-1">Streaming Answer · gemini-3.8-live</p>
              <p className="text-sm text-muted leading-relaxed">
                PKCE generates a per-login cryptographic code verifier and sends
                only its SHA-256 challenge during authorization, preventing
                authorization-code interception without embedding a static
                secret in the binary.
              </p>
            </div>
          </aside>
        </div>

        {/* Metric strip */}
        <div className="metric-grid mt-8">
          {metrics.map((metric) => (
            <div key={metric.label} className="metric">
              <span className="label">{metric.label}</span>
              <strong>{metric.value}</strong>
            </div>
          ))}
        </div>
      </div>
    </section>
  );
}

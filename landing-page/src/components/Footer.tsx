const footerLinks = {
  Product: [
    { label: "Overview", href: "#top" },
    { label: "Features", href: "#features" },
    { label: "How It Works", href: "#how-it-works" },
    { label: "Modes & BYOK", href: "#pricing" },
    { label: "Build & Run", href: "#get-started" },
  ],
  Architecture: [
    { label: "4-Layer Pipeline", href: "#architecture" },
    { label: "Gemini 3.8 & OpenAI Live", href: "#architecture" },
    { label: "Audio Capture & Mixer", href: "#features" },
    { label: "Workspace & HUD Windows", href: "#features" },
    { label: "Technical FAQ", href: "#faq" },
  ],
  "Verification & Docs": [
    { label: "check.sh Pipeline", href: "#get-started" },
    { label: "Keychain & PBKDF2 Vault", href: "#faq" },
    { label: "On-Device STT Privacy", href: "#faq" },
    { label: "MIT Source Terms", href: "#pricing" },
  ],
};

const docRefs = [
  "AGENTS.md",
  "ARCHITECTURE.md",
  "SECURITY_AUDIT.md",
  "LICENSE",
];

export default function Footer() {
  return (
    <footer className="border-t border-hairline">
      <div className="wrap py-12">
        <div className="grid grid-cols-2 md:grid-cols-4 gap-8">
          {/* Brand */}
          <div className="col-span-2 md:col-span-1">
            <a
              href="#top"
              className="inline-flex items-center gap-3 mb-4"
              aria-label="Back to MyCluely top"
            >
              <span
                className="flex items-center justify-center w-8 h-8 rounded-lg bg-accent text-ink"
                aria-hidden="true"
              >
                <svg
                  className="w-4 h-4"
                  viewBox="0 0 24 24"
                  fill="none"
                  stroke="currentColor"
                  strokeWidth={2.2}
                  strokeLinecap="round"
                  strokeLinejoin="round"
                >
                  <path d="M4 13v-2" />
                  <path d="M8 17V7" />
                  <path d="M12 20V4" />
                  <path d="M16 16V8" />
                  <path d="M20 13v-2" />
                </svg>
              </span>
              <span className="text-lg font-bold text-paper tracking-tight">
                MyCluely
              </span>
            </a>
            <p className="text-sm text-muted max-w-xs mb-5">
              Native Swift 6 macOS 14+ workspace, standalone Settings window,
              and optional Floating HUD for real-time speech monitoring and BYOK
              AI question answering.
            </p>
            <div className="flex flex-wrap gap-1.5" aria-label="Repository documentation files">
              {docRefs.map((doc) => (
                <span
                  key={doc}
                  className="font-mono text-[11px] text-structural rounded-lg border border-hairline px-2.5 py-1"
                >
                  {doc}
                </span>
              ))}
            </div>
          </div>

          {/* Link columns */}
          {Object.entries(footerLinks).map(([category, links]) => (
            <div key={category}>
              <h4 className="label mb-4">{category}</h4>
              <ul className="space-y-3">
                {links.map((link) => (
                  <li key={link.label}>
                    <a
                      href={link.href}
                      className="text-sm text-muted hover:text-paper transition-colors"
                    >
                      {link.label}
                    </a>
                  </li>
                ))}
              </ul>
            </div>
          ))}
        </div>

        {/* Bottom bar */}
        <div className="mt-12 pt-8 border-t border-hairline flex flex-col sm:flex-row items-center justify-between gap-4">
          <p className="text-sm text-muted">
            © {new Date().getFullYear()} MyCluely. Native Swift 6, AppKit,
            SwiftUI, Gemini 3.8 Live &amp; OpenAI Live.
          </p>
          <div className="flex items-center gap-6">
            <a
              href="#get-started"
              className="text-sm text-muted hover:text-paper transition-colors"
            >
              Quick Build
            </a>
            <a
              href="#faq"
              className="text-sm text-muted hover:text-paper transition-colors"
            >
              Privacy &amp; BYOK
            </a>
            <a
              href="#pricing"
              className="text-sm text-muted hover:text-paper transition-colors"
            >
              MIT License
            </a>
          </div>
        </div>
      </div>
    </footer>
  );
}

"use client";

import { useState } from "react";

const BUILD_COMMAND = "./Scripts/check.sh && ./Scripts/run.sh";

const trustItems = [
  "PBKDF2 & Apple Keychain vault",
  "BYOK Gemini 3.8 & OpenAI Live",
  "~4.4 MB signed .app · MIT License",
];

export default function CTA() {
  const [copied, setCopied] = useState(false);

  const handleCopy = async () => {
    try {
      await navigator.clipboard.writeText(BUILD_COMMAND);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 2000);
    } catch {
      setCopied(false);
    }
  };

  return (
    <section id="get-started" className="section section-plain">
      <div className="wrap">
        <div className="panel p-8 sm:p-12 md:p-16 text-center">
          <p className="eyebrow mb-4">06 / Get started on macOS 14+</p>
          <h2 className="type-h1 max-w-2xl mx-auto">
            Build, verify, and launch in one command.
          </h2>
          <p className="section-copy mx-auto mt-4 mb-8 text-center">
            Run the offline security suites, compile the Hardened Runtime signed{" "}
            <span className="token-name">build/MyCluely.app</span> (~4.4 MB) and{" "}
            <span className="token-name">build/MyCluely.zip</span> (1.7 MB), and
            launch the native workspace directly from your terminal.
          </p>

          {/* Quick-build command block */}
          <div className="max-w-2xl mx-auto mb-8 rounded-lg border border-hairline bg-coal p-4 text-left">
            <div className="flex items-center justify-between gap-4 pb-3 mb-3 border-b border-hairline">
              <span className="label">macOS 14+ · Apple Silicon · Swift 6</span>
              <button
                type="button"
                onClick={handleCopy}
                className="label text-paper hover:text-accent transition-colors cursor-pointer"
                aria-label="Copy build and run command"
              >
                {copied ? "Copied" : "Copy command"}
              </button>
            </div>
            <pre className="m-0 overflow-x-auto font-mono text-sm text-paper">
              <code>{BUILD_COMMAND}</code>
            </pre>
            <p className="text-xs text-muted mt-3">
              Outputs signed{" "}
              <span className="font-mono text-paper">build/MyCluely.app</span>,
              verifies bundle signatures, runs{" "}
              <span className="font-mono text-paper">
                Scripts/security_scan.py
              </span>
              , and opens the main window (preview offline anytime with{" "}
              <span className="font-mono text-paper">
                ./Scripts/preview_native.sh
              </span>
              ).
            </p>
          </div>

          <div className="flex flex-col sm:flex-row items-center justify-center gap-3">
            <a href="#how-it-works" className="btn btn-primary w-full sm:w-auto">
              <span className="flex items-center gap-2">
                Follow 4-Step Setup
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
            <a
              href="#architecture"
              className="btn btn-secondary w-full sm:w-auto"
            >
              Inspect Swift 6 Architecture
            </a>
          </div>

          <div className="flex flex-wrap items-center justify-center gap-x-6 gap-y-2 mt-8">
            {trustItems.map((item) => (
              <span key={item} className="flex items-center gap-2">
                <svg
                  className="w-4 h-4 text-structural"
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
                <span className="text-sm text-muted">{item}</span>
              </span>
            ))}
          </div>
        </div>
      </div>
    </section>
  );
}

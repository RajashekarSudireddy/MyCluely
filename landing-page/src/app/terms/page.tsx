import type { Metadata } from "next";
import { Navbar } from "../../components/Navbar";
import { Footer } from "../../components/Footer";

export const metadata: Metadata = {
  title: "Terms — MyCluely",
  description:
    "Usage terms for the MyCluely native Swift 6 macOS workspace, local build scripts, and bring-your-own API keys.",
};

export default function TermsPage() {
  return (
    <>
      <Navbar isSubpage />
      <main id="top">
        <section className="section legal-page" aria-labelledby="terms-h">
          <div className="wrap">
            <div className="section-head">
              <h1 id="terms-h">Terms</h1>
              <p className="muted t-lead">
                MyCluely is self-built open source software running directly on macOS 14.0+ with your
                own model provider credentials.
              </p>
            </div>
            <div className="legal-prose">
              <div>
                <h2>1. Bring-your-own API credentials</h2>
                <p>
                  You supply your own Google Gemini, OpenAI, or OpenRouter credentials. Audio frames,
                  transcripts, and prompts sent to those providers remain governed by your respective
                  provider agreements and usage limits.
                </p>
              </div>
              <div>
                <h2>2. Call consent and recording permissions</h2>
                <p>
                  Audio capture begins only after explicit in-app consent and macOS Screen Recording,
                  Microphone, and Speech Recognition authorization. Follow applicable consent laws
                  whenever transcribing live conversations.
                </p>
              </div>
              <div>
                <h2>3. Software scope</h2>
                <p>
                  Provided as-is under the repository MIT license for macOS 14.0+ on Apple Silicon and
                  Intel targets compiled via swiftc and Scripts/build.sh.
                </p>
              </div>
            </div>
          </div>
        </section>
      </main>
      <Footer isSubpage />
    </>
  );
}

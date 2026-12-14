import type { Metadata } from "next";
import { Navbar } from "../../components/Navbar";
import { Footer } from "../../components/Footer";

export const metadata: Metadata = {
  title: "Privacy — MyCluely",
  description:
    "How MyCluely processes live microphone and ScreenCaptureKit audio in RAM, encrypts BYOK keys in Cloud Firestore, and avoids macOS Keychain.",
};

export default function PrivacyPage() {
  return (
    <>
      <Navbar isSubpage />
      <main id="top">
        <section className="section legal-page" aria-labelledby="privacy-h">
          <div className="wrap">
            <div className="section-head">
              <h1 id="privacy-h">Privacy</h1>
              <p className="muted t-lead">
                Audio capture stays local, session history remains in RAM only, and BYOK secrets
                encrypt client-side before leaving your Mac.
              </p>
            </div>
            <div className="legal-prose">
              <div>
                <h2>1. Audio capture and memory bounds</h2>
                <p>
                  MicrophoneCapture and SystemAudioCapture mix audio into a 16 kHz PCM ring buffer
                  locally inside the app process. Spoken transcripts and up to 30 Q&amp;A turns live
                  exclusively in volatile memory and clear on sign-out, account deletion, or quit.
                </p>
              </div>
              <div>
                <h2>2. Zero macOS Keychain usage</h2>
                <p>
                  MyCluely does not link Security.framework or invoke SecItem APIs. Signed-in
                  accounts store Gemini, OpenAI, and OpenRouter keys encrypted with AES-GCM-256
                  (HKDF-SHA256) under Cloud Firestore mycluely-store, while local metadata uses
                  CryptoKit AES-GCM.
                </p>
              </div>
              <div>
                <h2>3. Ephemeral provider requests</h2>
                <p>
                  API calls execute over URLSessionConfiguration.ephemeral using header
                  authentication (x-goog-api-key for Gemini; Authorization Bearer headers for OpenAI
                  and OpenRouter). No API key is placed in URL query strings.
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

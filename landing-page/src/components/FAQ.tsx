const FAQS = [
  {
    q: "Why does MyCluely omit macOS Keychain?",
    a: "MyCluely leaves Security.framework unlinked to avoid Keychain password dialogs. API keys encrypt client-side via AES-GCM-256 (HKDF-SHA256) inside Cloud Firestore mycluely-store, while local metadata uses CryptoKit AES-GCM.",
  },
  {
    q: "Does closing MyCluely keep listening?",
    a: "No. Closing the 1020x720 window stops capture, cancels pending REST calls, and hides the HUD while keeping the app open in the Dock. Signing out or quitting clears the 30-turn volatile RAM history, while minimizing keeps listening.",
  },
  {
    q: "How does MyCluely mix mic and system audio?",
    a: "MicrophoneCapture and SystemAudioCapture feed a 16 kHz unity-gain ring buffer sized for 4,800 frames. Buffered system frames drain cleanly whenever microphone callbacks stall past 180 ms.",
  },
  {
    q: "Is the Floating HUD hidden in screen shares?",
    a: "Yes. The non-activating panel defaults to NSWindow.SharingType.none, excluding the 440 pt overlay and 340x52 pt Pill from video call captures while keeping them visible locally.",
  },
  {
    q: "How do Gemini, OpenAI, and OpenRouter fall back?",
    a: "Gemini Live falls back from gemini-4-live to gemini-3.8-live, and OpenAI Live drops back from gpt-live-1.1 to gpt-realtime-2.1. Gemini REST steps across gemini-3.8-flash, flash-lite, and pro, and OpenRouter walks its ordered fallback list.",
  },
];

export function FAQ() {
  return (
    <section className="section bg-band bg-bleed" id="faq" aria-labelledby="faq-h">
      <div className="wrap">
        <div className="grid grid--top">
          <div className="span-5">
            <h2 id="faq-h">MyCluely Questions</h2>
            <p className="mt-4">
              Keychain exclusion, capture permissions, RAM limits, and provider fallback behavior.
            </p>
            <p className="mt-5">
              <a className="link" href="#contact">
                Read privacy and terms
              </a>
            </p>
          </div>
          <div className="span-6 start-7 faq">
            {FAQS.map((item) => (
              <div className="faq__item" key={item.q}>
                <h3>{item.q}</h3>
                <p>{item.a}</p>
              </div>
            ))}
          </div>
        </div>
      </div>
    </section>
  );
}

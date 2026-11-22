import SectionHead from "./SectionHead";

const features = [
  {
    index: "01",
    title: "Dual live WebSocket engines",
    description:
      "Stream bi-directional audio and text over Gemini 3.8 Live (gemini-3.8-live & gemini-3.8-live-extended-thinking with a 2,048-token budget) or OpenAI Live (gpt-live-1.1 with automatic gpt-realtime-2.1 fallback).",
  },
  {
    index: "02",
    title: "Mic + system audio mixing",
    description:
      "Capture microphone input via AVAudioEngine, driverless system audio via ScreenCaptureKit, or real-time 1.0x mixed System + Mic with hardware route-change recovery and smooth RMS decay.",
  },
  {
    index: "03",
    title: "Main workspace + floating HUD",
    description:
      "Work in a standard resizable macOS main window (1020×720) with Live Session and 30-item Recent Answers, or toggle the optional non-activating Floating HUD (440pt full / 340pt pill).",
  },
  {
    index: "04",
    title: "On-device STT + REST cascade",
    description:
      "Switch to Local STT mode for on-device Apple SFSpeechRecognizer transcription with seamless 60s rollover, grammar + debounce question detection, and Gemini 3.8 REST failover (3.8-flash → flash-lite → pro).",
  },
  {
    index: "05",
    title: "PBKDF2 & Keychain account vault",
    description:
      "Local accounts use PBKDF2-HMAC-SHA256 (600,000 iterations) or Google OAuth 2.0 PKCE. Per-account BYOK API keys stay isolated in Apple Keychain — capture stays locked until signed in and explicitly started.",
  },
  {
    index: "06",
    title: "Compact Swift 6 bundle",
    description:
      "Compiled directly via swiftc with AppKit and SwiftUI into a ~4.4 MB signed .app (1.7 MB .zip) with Hardened Runtime. Zero Electron, zero Chromium webviews, and zero .xcodeproj bloat.",
  },
  {
    index: "07",
    title: "Global & native shortcuts",
    description:
      "Carbon global hotkeys let you toggle the Floating HUD (⌘⇧H) or pause and resume capture (⌘⇧P) while focused in Zoom or Meet, paired with native ⌘1, ⌘,, ⌘M, and ⌘W window controls.",
  },
  {
    index: "08",
    title: "Dedicated Settings window",
    description:
      "Open the standalone scrollable Settings window (420×640, ⌘,) to configure Gemini or OpenAI keys, models, audio sources, spoken output, and account controls cleanly outside the HUD.",
  },
];

export default function Features() {
  return (
    <section id="features" className="section">
      <div className="wrap">
        <SectionHead
          index="01"
          label="Features"
          title="Native macOS craft, dual AI engines"
          copy="Built with AppKit, SwiftUI, ScreenCaptureKit, Gemini 3.8, and OpenAI Live for low-latency audio monitoring without heavy cross-platform runtimes."
        />

        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-4">
          {features.map((feature) => (
            <article key={feature.index} className="panel p-6">
              <p className="rule-marker mb-4">{feature.index}</p>
              <h3 className="type-h2 mb-2">{feature.title}</h3>
              <p className="text-sm text-muted leading-relaxed">
                {feature.description}
              </p>
            </article>
          ))}
        </div>
      </div>
    </section>
  );
}

import SectionHead from "./SectionHead";

const steps = [
  {
    number: "01",
    title: "Verify, build, and launch locally",
    description:
      "Run ./Scripts/check.sh && ./Scripts/run.sh on macOS 14+. Direct swiftc compilation builds and signs build/MyCluely.app (~4.4 MB) and build/MyCluely.zip (1.7 MB) with zero Xcode project bloat.",
  },
  {
    number: "02",
    title: "Unlock your local account vault",
    description:
      "Create a local account protected by PBKDF2-HMAC-SHA256 (600,000 iterations, 128-bit salt) or sign in with Google OAuth 2.0 PKCE. Audio hardware and AI clients stay locked until authenticated.",
  },
  {
    number: "03",
    title: "Configure BYOK keys in Settings (⌘,)",
    description:
      "Open the standalone Settings window (420×640) or onboarding card to save your Google Gemini or OpenAI API key into Apple Keychain, then choose Microphone, System Audio, or mixed System + Mic.",
  },
  {
    number: "04",
    title: "Click Start and monitor anywhere",
    description:
      "Capture never starts unprompted on window reopen or sign-in. Click Start (or press ⌘⇧P) to stream answers in the 1020×720 Main Workspace or toggle the non-activating Floating HUD (⌘⇧H) over meetings.",
  },
];

export default function HowItWorks() {
  return (
    <section id="how-it-works" className="section">
      <div className="wrap">
        <SectionHead
          index="02"
          label="How it works"
          title="From Swift source to live HUD in seconds"
          copy="Compile locally on macOS 14+, sign in to your hardware-backed Apple Keychain vault, connect your own Gemini or OpenAI API key, and start an explicit listening session."
        />

        <div>
          {steps.map((step) => (
            <div
              key={step.number}
              className="grid grid-cols-[64px_minmax(0,1fr)] sm:grid-cols-[120px_minmax(0,1fr)] gap-4 items-baseline border-t border-hairline py-6"
            >
              <p className="rule-marker text-sm">{step.number}</p>
              <div>
                <h3 className="type-h2 mb-2">{step.title}</h3>
                <p className="type-body text-muted max-w-2xl">
                  {step.description}
                </p>
              </div>
            </div>
          ))}
          <div className="border-t border-hairline" aria-hidden="true" />
        </div>
      </div>
    </section>
  );
}

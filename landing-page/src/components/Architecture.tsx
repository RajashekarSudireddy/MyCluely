import SectionHead from "./SectionHead";

const layers = [
  {
    index: "L1",
    title: "Audio capture & mixing layer",
    items: [
      { name: "MicrophoneCapture", tech: "AVAudioEngine + route recovery" },
      { name: "SystemAudioCapture", tech: "ScreenCaptureKit SCStream" },
      { name: "AudioManager", tech: "1.0x real-time PCM mixer" },
    ],
  },
  {
    index: "L2",
    title: "Signal conversion, session & vault",
    items: [
      { name: "AudioBufferConverter", tech: "Owned 16kHz mono Float32" },
      { name: "ListeningSessionController", tech: "Serialized lifecycle & epochs" },
      { name: "AuthManager + Keychain", tech: "PBKDF2 600k & OAuth 2.0 PKCE" },
    ],
  },
  {
    index: "L3",
    title: "Dual intelligence & fallback engines",
    items: [
      { name: "Gemini 3.8 Live", tech: "gemini-3.8-live / extended-thinking" },
      { name: "OpenAI Live", tech: "gpt-live-1.1 → gpt-realtime-2.1" },
      { name: "Local STT + Gemini REST", tech: "SFSpeech + 3.8-flash → lite → pro" },
    ],
  },
  {
    index: "L4",
    title: "Native AppKit + SwiftUI presentation",
    items: [
      { name: "AppWindowCoordinator", tech: "Main (1020×720) + Settings (420×640)" },
      { name: "FloatingHUDWindow", tech: "NSPanel (440pt / 340pt) + sizeThatFits" },
      { name: "Carbon EventHotKeys", tech: "Global ⌘⇧H HUD & ⌘⇧P Pause" },
    ],
  },
];

const techStack = [
  "Swift 6",
  "AppKit",
  "SwiftUI",
  "ScreenCaptureKit",
  "AVAudioEngine",
  "SFSpeechRecognizer",
  "Gemini 3.8 Live",
  "OpenAI Live",
  "CryptoKit & Keychain",
];

export default function Architecture() {
  return (
    <section id="architecture" className="section">
      <div className="wrap">
        <SectionHead
          index="03"
          label="Architecture"
          title="Engineered for native performance"
          copy="A pure Swift 6 runtime compiled directly via swiftc: owned PCM conversion, serialized session epochs, dual WebSocket engines, and shared AppKit + SwiftUI window coordination."
        />

        <div>
          {layers.map((layer, layerIndex) => (
            <div key={layer.index}>
              {layerIndex > 0 && (
                <div
                  className="w-px h-6 bg-line mx-auto"
                  aria-hidden="true"
                />
              )}
              <div className="panel p-6">
                <div className="flex items-baseline gap-4 pb-4 mb-4 border-b border-hairline">
                  <p className="rule-marker">{layer.index}</p>
                  <h3 className="text-sm font-semibold text-paper uppercase tracking-wider">
                    {layer.title}
                  </h3>
                </div>
                <div className="grid grid-cols-1 sm:grid-cols-3 gap-3">
                  {layer.items.map((item) => (
                    <div
                      key={item.name}
                      className="rounded-lg border border-hairline bg-coal p-4"
                    >
                      <p className="text-[15px] font-medium text-paper">
                        {item.name}
                      </p>
                      <p className="label mt-1">{item.tech}</p>
                    </div>
                  ))}
                </div>
              </div>
            </div>
          ))}
        </div>

        <div className="flex flex-wrap gap-2 mt-8">
          {techStack.map((tech) => (
            <span
              key={tech}
              className="label rounded-lg border border-hairline px-4 py-2"
            >
              {tech}
            </span>
          ))}
        </div>
      </div>
    </section>
  );
}

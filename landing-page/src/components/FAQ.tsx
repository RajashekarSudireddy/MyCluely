"use client";

import { useState } from "react";
import SectionHead from "./SectionHead";

const faqs = [
  {
    question: "Do I need an account and my own API key?",
    answer:
      "Yes. MyCluely protects access with a local account vault — either email and password hashed locally via PBKDF2-HMAC-SHA256 (600,000 iterations) or Google OAuth 2.0 PKCE using your own Google Cloud OAuth Client ID. You bring your own Google Gemini or OpenAI API key, which is isolated per account inside macOS Keychain (WhenUnlockedThisDeviceOnly).",
  },
  {
    question: "Which macOS versions and hardware are supported?",
    answer:
      "MyCluely targets macOS 14.0 (Sonoma) or newer on Apple Silicon (arm64-apple-macos14.0), linking directly against native AppKit, SwiftUI, AVAudioEngine, ScreenCaptureKit, Speech, and CryptoKit.",
  },
  {
    question: "How does System + Mic audio capture work without virtual drivers?",
    answer:
      "SystemAudioCapture uses Apple's native ScreenCaptureKit (SCStream) to capture system output from Zoom, Google Meet, browsers, or media players without BlackHole or kernel extensions. MicrophoneCapture taps AVAudioEngine with hardware route-change recovery, and AudioManager mixes both streams in real time at 1.0x 16kHz mono Float32.",
  },
  {
    question: "Is my audio or transcript data sent to the cloud?",
    answer:
      "In Cloud Live mode, 16kHz/24kHz PCM audio streams directly over TLS WebSockets to Google Gemini Live or OpenAI Live under your own API key. In Local STT mode, transcription runs on-device via Apple SFSpeechRecognizer, and only detected questions (plus bounded recent transcript context) are sent to Gemini 3.8 REST. Session Q&A history (capped at 30 items) stays in memory and clears on sign-out or account switch.",
  },
  {
    question: "How do the Main Workspace, Settings Window, and Floating HUD fit together?",
    answer:
      "MyCluely runs as a regular Dock application with a resizable 1020×720 Main Workspace (⌘1), an independent scrollable 420×640 Settings window (⌘,), and an optional non-activating Floating HUD (440pt full / 340pt pill). Closing the main window stops active capture while keeping the app available; minimizing preserves the active session.",
  },
  {
    question: "Do keyboard shortcuts work while I am focused in Zoom or Google Meet?",
    answer:
      "Yes for session and HUD control: MyCluely registers Carbon global hotkeys for ⌘⇧H (show or minimize the Floating HUD) and ⌘⇧P (start, pause, or resume listening) without requiring Accessibility TCC permissions, alongside standard ⌘1, ⌘,, ⌘M, ⌘W, and ⌘Q shortcuts when MyCluely is active.",
  },
  {
    question: "Which AI models and automatic fallbacks are built in?",
    answer:
      "Cloud Live supports Gemini 3.8 Live (gemini-3.8-live and gemini-3.8-live-extended-thinking with a 2,048-token thinking budget) and OpenAI Live (gpt-live-1.1 with automatic fallback to gpt-realtime-2.1). Local STT + REST uses a three-tier Gemini 3.8 cascade: gemini-3.8-flash → gemini-3.8-flash-lite → gemini-3.8-pro.",
  },
  {
    question: "How is the signed app bundle ~4.4 MB instead of hundreds of megabytes?",
    answer:
      "MyCluely is written in pure Swift 6 and compiled directly via swiftc -O without Electron, Chromium webviews, or third-party SDK dependencies — producing a ~4.4 MB ad-hoc signed MyCluely.app with Hardened Runtime and a 1.7 MB MyCluely.zip archive.",
  },
];

export default function FAQ() {
  const [openIndex, setOpenIndex] = useState<number | null>(null);

  return (
    <section id="faq" className="section">
      <div className="wrap">
        <SectionHead index="05" label="FAQ" title="Questions, answered" />

        <div>
          {faqs.map((faq, index) => {
            const open = openIndex === index;
            return (
              <div key={faq.question} className="border-t border-hairline">
                <button
                  type="button"
                  onClick={() => setOpenIndex(open ? null : index)}
                  className="w-full grid grid-cols-[48px_minmax(0,1fr)_24px] items-baseline gap-4 py-5 text-left"
                  aria-expanded={open}
                >
                  <span className="label">
                    {String(index + 1).padStart(2, "0")}
                  </span>
                  <span className="text-base font-medium text-paper">
                    {faq.question}
                  </span>
                  <span
                    className="font-mono text-lg leading-none text-structural text-right"
                    aria-hidden="true"
                  >
                    {open ? "−" : "+"}
                  </span>
                </button>
                <div
                  className={`grid transition-all duration-200 ${
                    open
                      ? "grid-rows-[1fr] opacity-100"
                      : "grid-rows-[0fr] opacity-0"
                  }`}
                >
                  <div className="overflow-hidden">
                    <p className="text-sm text-muted leading-relaxed pb-5 pl-16 pr-10 max-w-3xl">
                      {faq.answer}
                    </p>
                  </div>
                </div>
              </div>
            );
          })}
          <div className="border-t border-hairline" aria-hidden="true" />
        </div>
      </div>
    </section>
  );
}

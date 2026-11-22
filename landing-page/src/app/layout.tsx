import type { Metadata, Viewport } from "next";
import localFont from "next/font/local";
import "./globals.css";

const inter = localFont({
  src: "./fonts/Inter-Variable.woff2",
  variable: "--font-inter",
  weight: "100 900",
  display: "swap",
});

const robotoMono = localFont({
  src: "./fonts/RobotoMono-Variable.woff2",
  variable: "--font-roboto-mono",
  weight: "100 700",
  display: "swap",
});

export const metadata: Metadata = {
  title: "MyCluely — Native macOS 14+ AI Speech Workspace & Floating HUD",
  description:
    "Compact Swift 6 macOS workspace and optional non-activating Floating HUD (~4.4 MB signed bundle) for real-time audio capture and streaming Q&A via Gemini 3.8 Live, OpenAI Live, and on-device Apple Speech.",
  keywords: [
    "MyCluely",
    "macOS 14",
    "Swift 6",
    "ScreenCaptureKit",
    "Gemini 3.8 Live",
    "OpenAI Live",
    "gpt-live-1.1",
    "SFSpeechRecognizer",
    "floating HUD",
    "real-time speech assistant",
  ],
  openGraph: {
    title: "MyCluely — Native macOS 14+ AI Speech Workspace & Floating HUD",
    description:
      "Resizable macOS main workspace, dedicated Settings window, and optional Floating HUD powered by Gemini 3.8 Live, OpenAI Live, and on-device Apple Speech.",
    type: "website",
  },
};

export const viewport: Viewport = {
  themeColor: "#020202",
};

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="en">
      <body
        className={`${inter.variable} ${robotoMono.variable} font-sans antialiased`}
      >
        {children}
      </body>
    </html>
  );
}

import type { Metadata, Viewport } from "next";
import "./globals.css";

export const metadata: Metadata = {
  metadataBase: new URL("https://mycluely.app"),
  title: "MyCluely — macOS AI speech workspace for live calls",
  description:
    "Signed ~4.4 MB Swift 6 macOS 14+ AI speech workspace and optional Floating HUD for live calls using Gemini 4 Live, OpenAI Live, OpenRouter, and Apple Speech.",
  openGraph: {
    title: "MyCluely — macOS AI speech workspace for live calls",
    description:
      "Capture mic and ScreenCaptureKit audio at 16 kHz, detect live questions, and stream answers via your own Gemini, OpenAI, or OpenRouter keys.",
    type: "website",
    images: ["share.jpg"],
  },
  twitter: {
    card: "summary_large_image",
  },
  icons: {
    icon: [{ url: "favicon.svg", type: "image/svg+xml" }],
  },
};

export const viewport: Viewport = {
  themeColor: "#0f1f10",
};

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html
      lang="en"
      data-type="software"
      data-radius="sharp"
      data-ground="sky"
      data-buttons="tonal"
      data-motion=""
    >
      <body>{children}</body>
    </html>
  );
}

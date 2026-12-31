import type { Metadata } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "sgb7000 — Google Cloud Gemini Platform Game Builder",
  description:
    "Direct Next.js Game Studio UI streaming thoughts, tool calls, managed sessions, and playable vanilla JS games with sound effects from an ADK agent on Google Cloud Gemini Platform (fka Gemini Enterprise Agent Platform / GEAP).",
};

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}

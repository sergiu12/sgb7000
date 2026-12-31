import type { Metadata } from "next";
import { CopilotKitProvider } from "@copilotkit/react-core/v2";
import "@copilotkit/react-core/v2/styles.css";
import "./globals.css";

export const metadata: Metadata = {
  title: "sgb7000 — AG-UI + Google Cloud Gemini Platform Game Builder",
  description:
    "CopilotKit v2 frontend streaming thoughts, actions, and playable vanilla JS games with sound effects from an ADK agent on Google Cloud Gemini Platform (fka Gemini Enterprise Agent Platform / GEAP).",
};

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="en">
      <body>
        <CopilotKitProvider runtimeUrl="/api/copilotkit">
          {children}
        </CopilotKitProvider>
      </body>
    </html>
  );
}

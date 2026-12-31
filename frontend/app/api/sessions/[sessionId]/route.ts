import { NextRequest, NextResponse } from "next/server";
import { getAuthMode, resolveRequestUser } from "@/lib/auth";
import { getUserSession } from "@/lib/agent-runtime";
import { replaySessionEvents } from "@/lib/adk-events";

export const dynamic = "force-dynamic";

export async function GET(
  req: NextRequest,
  context: { params: Promise<{ sessionId: string }> }
) {
  const user = await resolveRequestUser(req);
  if (getAuthMode() === "iap" && !user.authenticated) {
    return NextResponse.json(
      { error: "Unauthorized: valid X-Goog-IAP-JWT-Assertion header required." },
      { status: 401 }
    );
  }

  const { sessionId } = await context.params;
  if (!sessionId?.trim()) {
    return NextResponse.json({ error: "Missing sessionId." }, { status: 400 });
  }

  try {
    const effectiveUserId = user.email ?? user.userId ?? "local-user";
    const session = await getUserSession(effectiveUserId, sessionId.trim());
    const replay = replaySessionEvents(session.id, session.events, session.state);
    return NextResponse.json(replay, {
      headers: { "Cache-Control": "no-store" },
    });
  } catch (err) {
    const message = err instanceof Error ? err.message : "Failed to load session.";
    return NextResponse.json({ error: message }, { status: 502 });
  }
}

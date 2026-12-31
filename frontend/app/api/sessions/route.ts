import { NextRequest, NextResponse } from "next/server";
import { getAuthMode, resolveRequestUser } from "@/lib/auth";
import {
  createUserSession,
  getBackendMode,
  listUserSessions,
} from "@/lib/agent-runtime";

export const dynamic = "force-dynamic";

function resolveEffectiveUserId(
  email: string | null,
  userId: string | null
): string {
  return email ?? userId ?? "local-user";
}

export async function GET(req: NextRequest) {
  const user = await resolveRequestUser(req);
  if (getAuthMode() === "iap" && !user.authenticated) {
    return NextResponse.json(
      { error: "Unauthorized: valid X-Goog-IAP-JWT-Assertion header required." },
      { status: 401 }
    );
  }

  try {
    const effectiveUserId = resolveEffectiveUserId(user.email, user.userId);
    const sessions = await listUserSessions(effectiveUserId);
    return NextResponse.json(
      { sessions, backendMode: getBackendMode() },
      { headers: { "Cache-Control": "no-store" } }
    );
  } catch (err) {
    const message = err instanceof Error ? err.message : "Failed to list sessions.";
    return NextResponse.json({ error: message }, { status: 502 });
  }
}

export async function POST(req: NextRequest) {
  const user = await resolveRequestUser(req);
  if (getAuthMode() === "iap" && !user.authenticated) {
    return NextResponse.json(
      { error: "Unauthorized: valid X-Goog-IAP-JWT-Assertion header required." },
      { status: 401 }
    );
  }

  try {
    const effectiveUserId = resolveEffectiveUserId(user.email, user.userId);
    const session = await createUserSession(effectiveUserId);
    return NextResponse.json(
      { session, backendMode: getBackendMode() },
      { status: 201, headers: { "Cache-Control": "no-store" } }
    );
  } catch (err) {
    const message = err instanceof Error ? err.message : "Failed to create session.";
    return NextResponse.json({ error: message }, { status: 502 });
  }
}

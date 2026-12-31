import { NextRequest, NextResponse } from "next/server";
import { LOCAL_USER_COOKIE, getAuthMode } from "@/lib/auth";

export const dynamic = "force-dynamic";

const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export async function POST(req: NextRequest) {
  if (getAuthMode() !== "local") {
    return NextResponse.json(
      { error: "Local sign-in is only enabled when AUTH_MODE=local." },
      { status: 403 }
    );
  }

  let body: { email?: unknown };
  try {
    body = (await req.json()) as { email?: unknown };
  } catch {
    return NextResponse.json({ error: "Invalid JSON payload." }, { status: 400 });
  }

  const email = typeof body.email === "string" ? body.email.trim().toLowerCase() : "";
  if (!email || !EMAIL_PATTERN.test(email) || email.length > 128) {
    return NextResponse.json(
      { error: "Please enter a valid email address." },
      { status: 400 }
    );
  }

  const resp = NextResponse.json(
    {
      authenticated: true,
      email,
      userId: email,
      mode: "local",
      signOutUrl: null,
    },
    {
      headers: { "Cache-Control": "no-store" },
    }
  );
  resp.cookies.set(LOCAL_USER_COOKIE, email, {
    httpOnly: true,
    sameSite: "lax",
    path: "/",
    maxAge: 60 * 60 * 24 * 7,
  });
  return resp;
}

export async function DELETE() {
  if (getAuthMode() !== "local") {
    return NextResponse.json(
      { error: "Local sign-out is only enabled when AUTH_MODE=local." },
      { status: 403 }
    );
  }

  const resp = NextResponse.json(
    {
      authenticated: false,
      email: null,
      userId: null,
      mode: "local",
      signOutUrl: null,
    },
    {
      headers: { "Cache-Control": "no-store" },
    }
  );
  resp.cookies.set(LOCAL_USER_COOKIE, "", {
    httpOnly: true,
    sameSite: "lax",
    path: "/",
    maxAge: 0,
  });
  return resp;
}

import { NextRequest, NextResponse } from "next/server";
import { getAuthMode, resolveRequestUser } from "@/lib/auth";
import { createUserSession, streamAgentTurn } from "@/lib/agent-runtime";

export const dynamic = "force-dynamic";

interface ChatRequestBody {
  sessionId?: string | null;
  message?: string;
  model?: string;
}

export async function POST(req: NextRequest) {
  const user = await resolveRequestUser(req);
  if (getAuthMode() === "iap" && !user.authenticated) {
    return NextResponse.json(
      { error: "Unauthorized: valid X-Goog-IAP-JWT-Assertion header required." },
      { status: 401 }
    );
  }

  let body: ChatRequestBody;
  try {
    body = (await req.json()) as ChatRequestBody;
  } catch {
    return NextResponse.json({ error: "Invalid JSON body." }, { status: 400 });
  }

  const message = typeof body.message === "string" ? body.message.trim() : "";
  if (!message) {
    return NextResponse.json({ error: "Message is required." }, { status: 400 });
  }

  const model =
    typeof body.model === "string" && body.model.trim()
      ? body.model.trim()
      : "gemini-4-neon";
  const effectiveUserId = user.email ?? user.userId ?? "local-user";

  const encoder = new TextEncoder();

  const stream = new ReadableStream({
    async start(controller) {
      const send = (eventName: string, data: unknown) => {
        controller.enqueue(
          encoder.encode(`event: ${eventName}\ndata: ${JSON.stringify(data)}\n\n`)
        );
      };

      try {
        let sessionId =
          typeof body.sessionId === "string" && body.sessionId.trim()
            ? body.sessionId.trim()
            : "";

        if (!sessionId) {
          const created = await createUserSession(effectiveUserId);
          sessionId = created.id;
        }
        send("session", { sessionId });

        for await (const adkEvent of streamAgentTurn({
          userId: effectiveUserId,
          sessionId,
          message,
          model,
        })) {
          send("adk", adkEvent);
        }

        send("done", { sessionId });
      } catch (err) {
        const msg = err instanceof Error ? err.message : "Agent request failed.";
        console.error("[chat] Stream error:", err);
        send("error", { message: msg });
      } finally {
        controller.close();
      }
    },
  });

  return new Response(stream, {
    headers: {
      "Content-Type": "text/event-stream; charset=utf-8",
      "Cache-Control": "no-cache, no-transform",
      Connection: "keep-alive",
      "X-Accel-Buffering": "no",
    },
  });
}

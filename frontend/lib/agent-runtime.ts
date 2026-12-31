import { GoogleAuth } from "google-auth-library";
import pkg from "@/package.json";
import type { SessionSummary } from "@/lib/adk-events";

export type BackendMode = "agent-runtime" | "local-adk" | "mock";

interface MockSessionRecord {
  id: string;
  userId: string;
  lastUpdateTime: number;
  state: Record<string, unknown>;
  events: Record<string, unknown>[];
}

const globalStore = globalThis as unknown as {
  __sgb7000MockSessions?: Map<string, MockSessionRecord>;
  __sgb7000GoogleAuth?: GoogleAuth;
};

function getMockStore(): Map<string, MockSessionRecord> {
  if (!globalStore.__sgb7000MockSessions) {
    globalStore.__sgb7000MockSessions = new Map();
  }
  return globalStore.__sgb7000MockSessions;
}

export function getBackendMode(): BackendMode {
  if (process.env.MOCK_MODE?.trim().toLowerCase() === "true") {
    return "mock";
  }
  if (process.env.LOCAL_ADK_URL?.trim()) {
    return "local-adk";
  }
  if (process.env.AGENT_RESOURCE_NAME?.trim()) {
    return "agent-runtime";
  }
  if (process.env.NODE_ENV !== "production") {
    return "mock";
  }
  return "agent-runtime";
}

function getAgentEndpoints(): {
  queryUrl: string;
  streamUrl: string;
  requiresAuth: boolean;
} {
  const mode = getBackendMode();
  if (mode === "local-adk") {
    const base = process.env.LOCAL_ADK_URL!.trim().replace(/\/+$/, "");
    return {
      queryUrl: `${base}/api/reasoning_engine`,
      streamUrl: `${base}/api/stream_reasoning_engine`,
      requiresAuth: false,
    };
  }

  const resourceName = process.env.AGENT_RESOURCE_NAME?.trim();
  if (!resourceName) {
    throw new Error(
      "AGENT_RESOURCE_NAME is not configured. Set AGENT_RESOURCE_NAME, LOCAL_ADK_URL, or MOCK_MODE=true."
    );
  }
  const regionMatch = resourceName.match(/\/locations\/([^/]+)\//);
  const region =
    regionMatch?.[1] || process.env.GOOGLE_CLOUD_REGION?.trim() || "us-central1";
  const baseUrl = `https://${region}-aiplatform.googleapis.com/v1/${resourceName}`;
  return {
    queryUrl: `${baseUrl}:query`,
    streamUrl: `${baseUrl}:streamQuery?alt=sse`,
    requiresAuth: true,
  };
}

async function getAccessToken(): Promise<string> {
  if (!globalStore.__sgb7000GoogleAuth) {
    globalStore.__sgb7000GoogleAuth = new GoogleAuth({
      scopes: ["https://www.googleapis.com/auth/cloud-platform"],
    });
  }
  const client = await globalStore.__sgb7000GoogleAuth.getClient();
  const tokenResp = await client.getAccessToken();
  const token = typeof tokenResp === "string" ? tokenResp : tokenResp?.token;
  if (!token) {
    throw new Error("Failed to obtain Google Cloud ADC OAuth2 access token.");
  }
  return token;
}

async function buildHeaders(requiresAuth: boolean): Promise<Record<string, string>> {
  const headers: Record<string, string> = {
    "Content-Type": "application/json",
  };
  if (requiresAuth) {
    const token = await getAccessToken();
    headers.Authorization = `Bearer ${token}`;
  }
  return headers;
}

async function callReasoningEngineQuery(
  classMethod: string,
  input: Record<string, unknown>
): Promise<unknown> {
  const { queryUrl, requiresAuth } = getAgentEndpoints();
  const headers = await buildHeaders(requiresAuth);
  const resp = await fetch(queryUrl, {
    method: "POST",
    headers,
    body: JSON.stringify({ class_method: classMethod, input }),
    cache: "no-store",
  });
  if (!resp.ok) {
    const detail = (await resp.text()).slice(0, 300);
    throw new Error(`Agent Runtime ${classMethod} failed (${resp.status}): ${detail}`);
  }
  const json = (await resp.json()) as { output?: unknown };
  return json.output ?? json;
}

function buildMockPongHtml(title: string): string {
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1" />
<title>${title}</title>
<style>
  body { margin: 0; background: #070b14; color: #e2e8f0; font-family: system-ui, sans-serif; display: flex; flex-direction: column; align-items: center; justify-content: center; height: 100vh; }
  .hud { display: flex; gap: 16px; align-items: center; margin-bottom: 10px; font-size: 14px; }
  canvas { border: 2px solid #38bdf8; border-radius: 10px; background: #0b1120; }
  button { background: #1e293b; color: #e2e8f0; border: 1px solid #38bdf8; border-radius: 6px; padding: 4px 10px; cursor: pointer; }
</style>
</head>
<body>
  <div class="hud">
    <strong id="score">Score: 0</strong>
    <button id="muteBtn" type="button">Mute (M)</button>
    <button id="restartBtn" type="button">Restart</button>
  </div>
  <canvas id="game" width="560" height="320"></canvas>
  <script>
    const canvas = document.getElementById("game");
    const ctx = canvas.getContext("2d");
    let audioCtx = null;
    let muted = false;
    let score = 0;
    let paddleY = 120;
    let ball = { x: 280, y: 160, vx: 3.4, vy: 2.3 };
    function beep(freq) {
      if (muted) return;
      if (!audioCtx) audioCtx = new (window.AudioContext || window.webkitAudioContext)();
      if (audioCtx.state === "suspended") audioCtx.resume();
      const osc = audioCtx.createOscillator();
      const gain = audioCtx.createGain();
      osc.type = "square";
      osc.frequency.value = freq;
      gain.gain.setValueAtTime(0.08, audioCtx.currentTime);
      gain.gain.exponentialRampToValueAtTime(0.001, audioCtx.currentTime + 0.08);
      osc.connect(gain); gain.connect(audioCtx.destination);
      osc.start(); osc.stop(audioCtx.currentTime + 0.08);
    }
    window.addEventListener("keydown", (e) => {
      if (e.key === "ArrowUp" || e.key === "w") paddleY = Math.max(8, paddleY - 24);
      if (e.key === "ArrowDown" || e.key === "s") paddleY = Math.min(232, paddleY + 24);
      if (e.key.toLowerCase() === "m") { muted = !muted; document.getElementById("muteBtn").textContent = muted ? "Unmute (M)" : "Mute (M)"; }
    });
    document.getElementById("muteBtn").addEventListener("click", () => { muted = !muted; document.getElementById("muteBtn").textContent = muted ? "Unmute (M)" : "Mute (M)"; });
    document.getElementById("restartBtn").addEventListener("click", () => { score = 0; ball = { x: 280, y: 160, vx: 3.4, vy: 2.3 }; document.getElementById("score").textContent = "Score: 0"; });
    function loop() {
      ctx.fillStyle = "#0b1120"; ctx.fillRect(0, 0, canvas.width, canvas.height);
      ball.x += ball.vx; ball.y += ball.vy;
      if (ball.y < 10 || ball.y > canvas.height - 10) { ball.vy *= -1; beep(420); }
      if (ball.x > canvas.width - 10) { ball.vx *= -1; beep(520); }
      if (ball.x < 30 && ball.y > paddleY && ball.y < paddleY + 80) { ball.vx = Math.abs(ball.vx); score += 1; document.getElementById("score").textContent = "Score: " + score; beep(760); }
      if (ball.x < 0) { ball = { x: 280, y: 160, vx: 3.4, vy: 2.3 }; beep(200); }
      ctx.fillStyle = "#38bdf8"; ctx.fillRect(16, paddleY, 10, 80);
      ctx.fillStyle = "#34d399"; ctx.beginPath(); ctx.arc(ball.x, ball.y, 8, 0, Math.PI * 2); ctx.fill();
      requestAnimationFrame(loop);
    }
    requestAnimationFrame(loop);
  </script>
</body>
</html>`;
}

export async function listUserSessions(userId: string): Promise<SessionSummary[]> {
  if (getBackendMode() === "mock") {
    const store = getMockStore();
    return Array.from(store.values())
      .filter((s) => s.userId === userId)
      .sort((a, b) => b.lastUpdateTime - a.lastUpdateTime)
      .map((s) => {
        const currentGame = s.state.current_game as { title?: string } | undefined;
        return {
          id: s.id,
          lastUpdateTime: s.lastUpdateTime,
          title: currentGame?.title ?? null,
        };
      });
  }

  const out = (await callReasoningEngineQuery("async_list_sessions", {
    user_id: userId,
  })) as { sessions?: Array<Record<string, unknown>> } | Array<Record<string, unknown>>;

  const list = Array.isArray(out)
    ? out
    : Array.isArray(out?.sessions)
      ? out.sessions
      : [];

  return list
    .map((item) => {
      const id = String(item.id ?? "");
      const rawTs = item.last_update_time ?? item.lastUpdateTime;
      const lastUpdateTime = typeof rawTs === "number" ? rawTs : null;
      const state = item.state as { current_game?: { title?: string } } | undefined;
      return {
        id,
        lastUpdateTime,
        title: state?.current_game?.title ?? null,
      };
    })
    .filter((s) => Boolean(s.id))
    .sort((a, b) => (b.lastUpdateTime ?? 0) - (a.lastUpdateTime ?? 0));
}

export async function createUserSession(userId: string): Promise<{ id: string }> {
  if (getBackendMode() === "mock") {
    const id = `mock-session-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
    getMockStore().set(id, {
      id,
      userId,
      lastUpdateTime: Date.now() / 1000,
      state: {},
      events: [],
    });
    return { id };
  }

  const out = (await callReasoningEngineQuery("async_create_session", {
    user_id: userId,
  })) as { id?: string };
  if (!out?.id) {
    throw new Error("Agent Runtime did not return a session ID.");
  }
  return { id: String(out.id) };
}

export async function getUserSession(
  userId: string,
  sessionId: string
): Promise<{
  id: string;
  events: Record<string, unknown>[];
  state: Record<string, unknown>;
}> {
  if (getBackendMode() === "mock") {
    const rec = getMockStore().get(sessionId);
    if (!rec || rec.userId !== userId) {
      throw new Error(`Session ${sessionId} not found.`);
    }
    return {
      id: rec.id,
      events: rec.events,
      state: rec.state,
    };
  }

  const out = (await callReasoningEngineQuery("async_get_session", {
    user_id: userId,
    session_id: sessionId,
  })) as {
    id?: string;
    events?: Record<string, unknown>[];
    state?: Record<string, unknown>;
  };

  return {
    id: String(out?.id ?? sessionId),
    events: Array.isArray(out?.events) ? out.events : [],
    state: (out?.state && typeof out.state === "object" ? out.state : {}) as Record<
      string,
      unknown
    >,
  };
}

export async function* streamAgentTurn(params: {
  userId: string;
  sessionId: string;
  message: string;
  model: string;
}): AsyncGenerator<Record<string, unknown>> {
  const { userId, sessionId, message, model } = params;

  if (getBackendMode() === "mock") {
    const store = getMockStore();
    let rec = store.get(sessionId);
    if (!rec) {
      rec = {
        id: sessionId,
        userId,
        lastUpdateTime: Date.now() / 1000,
        state: {},
        events: [],
      };
      store.set(sessionId, rec);
    }

    const nowSec = Date.now() / 1000;
    rec.events.push({
      id: `user-${Date.now()}`,
      author: "user",
      timestamp: nowSec,
      content: { role: "user", parts: [{ text: message }] },
    });

    const wantsGame =
      /build|game|pong|snake|platformer|flower|shooter|arcade|create/i.test(message);

    const thoughtEv: Record<string, unknown> = {
      id: `thought-${Date.now()}`,
      author: "sgb7000",
      timestamp: Date.now() / 1000,
      content: {
        role: "model",
        parts: [
          {
            thought: true,
            text: wantsGame
              ? `Designing a single-file HTML5 Canvas game with Web Audio API SFX using ${model}.`
              : `Responding concisely to the user's question using ${model}.`,
          },
        ],
      },
    };
    rec.events.push(thoughtEv);
    yield thoughtEv;

    if (wantsGame) {
      const title = /flower|meadow/i.test(message)
        ? "Meadow Bloom"
        : /snake/i.test(message)
          ? "Neon Snake"
          : "Neon Pong";
      const html = buildMockPongHtml(title);
      const callId = `call-publish-${Date.now()}`;

      const callEv: Record<string, unknown> = {
        id: `fc-${Date.now()}`,
        author: "sgb7000",
        timestamp: Date.now() / 1000,
        content: {
          role: "model",
          parts: [
            {
              function_call: {
                id: callId,
                name: "publish_game",
                args: {
                  title,
                  description: "Playable single-file HTML5 Canvas arcade game with Web Audio SFX.",
                  controls: "Arrow Up/Down or W/S, M to mute",
                  html_code: html,
                },
              },
            },
          ],
        },
      };
      rec.events.push(callEv);
      yield callEv;

      const gamePayload = {
        title,
        description: "Playable single-file HTML5 Canvas arcade game with Web Audio SFX.",
        controls: "Arrow Up/Down or W/S, M to mute",
        html_code: html,
        version: pkg.version,
        deployment: "mock",
        model,
      };
      rec.state.current_game = gamePayload;

      const respEv: Record<string, unknown> = {
        id: `fr-${Date.now()}`,
        author: "sgb7000",
        timestamp: Date.now() / 1000,
        content: {
          role: "user",
          parts: [
            {
              function_response: {
                id: callId,
                name: "publish_game",
                response: {
                  status: "published",
                  title,
                  version: pkg.version,
                  deployment: "mock",
                  model,
                },
              },
            },
          ],
        },
        actions: {
          state_delta: {
            current_game: gamePayload,
          },
        },
      };
      rec.events.push(respEv);
      yield respEv;

      const finalEv: Record<string, unknown> = {
        id: `msg-${Date.now()}`,
        author: "sgb7000",
        timestamp: Date.now() / 1000,
        content: {
          role: "model",
          parts: [
            {
              text: `I built **${title}** for you! Use **Arrow Up/Down** (or **W/S**) to move the paddle and press **M** anytime to mute or unmute the synthesized Web Audio sound effects.`,
            },
          ],
        },
      };
      rec.events.push(finalEv);
      rec.lastUpdateTime = Date.now() / 1000;
      yield finalEv;
      return;
    }

    const replyEv: Record<string, unknown> = {
      id: `msg-${Date.now()}`,
      author: "sgb7000",
      timestamp: Date.now() / 1000,
      content: {
        role: "model",
        parts: [
          {
            text: `Hello from sgb7000 (${model}, mock mode)! Ask me to build any HTML5 game like Neon Pong or Meadow Bloom.`,
          },
        ],
      },
    };
    rec.events.push(replyEv);
    rec.lastUpdateTime = Date.now() / 1000;
    yield replyEv;
    return;
  }

  const { streamUrl, requiresAuth } = getAgentEndpoints();
  const headers = await buildHeaders(requiresAuth);

  const resp = await fetch(streamUrl, {
    method: "POST",
    headers,
    body: JSON.stringify({
      class_method: "async_stream_query",
      input: {
        user_id: userId,
        session_id: sessionId,
        message,
        run_config: {
          streaming_mode: "sse",
          custom_metadata: { model },
        },
      },
    }),
    cache: "no-store",
  });

  if (!resp.ok || !resp.body) {
    const detail = (await resp.text()).slice(0, 400);
    throw new Error(`Agent Runtime streamQuery failed (${resp.status}): ${detail}`);
  }

  const reader = resp.body.getReader();
  const decoder = new TextDecoder();
  let buffer = "";

  const tryParseLine = (line: string): Record<string, unknown> | null => {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith(":") || trimmed.startsWith("event:")) {
      return null;
    }
    const payload = trimmed.startsWith("data:")
      ? trimmed.slice(5).trim()
      : trimmed;
    if (!payload || payload === "[DONE]") {
      return null;
    }
    try {
      const parsed = JSON.parse(payload);
      return parsed && typeof parsed === "object"
        ? (parsed as Record<string, unknown>)
        : null;
    } catch {
      return null;
    }
  };

  while (true) {
    const { done, value } = await reader.read();
    if (done) {
      break;
    }
    buffer += decoder.decode(value, { stream: true });
    const lines = buffer.split(/\r?\n/);
    buffer = lines.pop() ?? "";
    for (const line of lines) {
      const ev = tryParseLine(line);
      if (ev) {
        yield ev;
      }
    }
  }

  if (buffer.trim()) {
    const ev = tryParseLine(buffer);
    if (ev) {
      yield ev;
    }
  }
}

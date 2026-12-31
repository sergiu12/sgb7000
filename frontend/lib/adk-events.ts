import type { BuiltGame } from "@/components/game-stage";

export interface ToolCallItem {
  id: string;
  name: string;
  title?: string;
  controls?: string;
  lineCount?: number;
  status: "running" | "complete";
}

export interface ChatMessage {
  id: string;
  role: "user" | "assistant";
  text: string;
  thought?: string;
  toolCalls?: ToolCallItem[];
}

export interface RawAdkEventEntry {
  seq: number;
  timestamp: string;
  event: Record<string, unknown>;
}

export interface SessionSummary {
  id: string;
  lastUpdateTime: number | null;
  title?: string | null;
}

export interface SessionReplay {
  id: string;
  messages: ChatMessage[];
  currentGame: BuiltGame | null;
  rawEvents: RawAdkEventEntry[];
}

export interface TurnAccumulator {
  messageId: string;
  thought: string;
  text: string;
  sawPartialThought: boolean;
  sawPartialText: boolean;
  toolCalls: ToolCallItem[];
}

interface RawPart {
  text?: unknown;
  thought?: unknown;
  function_call?: { id?: unknown; name?: unknown; args?: Record<string, unknown> };
  functionCall?: { id?: unknown; name?: unknown; args?: Record<string, unknown> };
  function_response?: { id?: unknown; name?: unknown; response?: Record<string, unknown> };
  functionResponse?: { id?: unknown; name?: unknown; response?: Record<string, unknown> };
}

function asRecord(value: unknown): Record<string, unknown> | null {
  return value && typeof value === "object" && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : null;
}

export function extractGameFromState(state: unknown): BuiltGame | null {
  const rec = asRecord(state);
  if (!rec) {
    return null;
  }
  const game = asRecord(rec.current_game);
  if (!game || typeof game.html_code !== "string" || !game.html_code.trim()) {
    return null;
  }
  return {
    title: typeof game.title === "string" && game.title ? game.title : "Web Game",
    description: typeof game.description === "string" ? game.description : "",
    controls: typeof game.controls === "string" ? game.controls : "",
    html_code: game.html_code,
    version: typeof game.version === "string" ? game.version : undefined,
    deployment: typeof game.deployment === "string" ? game.deployment : undefined,
    model: typeof game.model === "string" ? game.model : undefined,
  };
}

export function extractGameFromEvent(event: Record<string, unknown>): BuiltGame | null {
  const actions = asRecord(event.actions);
  if (!actions) {
    return null;
  }
  const delta = asRecord(actions.state_delta) ?? asRecord(actions.stateDelta);
  return extractGameFromState(delta);
}

/**
 * Truncates long HTML5 game blobs inside raw ADK events so the Raw ADK Event
 * Inspector stays crisp and never stalls the DOM.
 */
export function sanitizeEventForInspector(
  value: unknown,
  depth = 0
): unknown {
  if (depth > 8 || value === null || value === undefined) {
    return value;
  }
  if (typeof value === "string") {
    if (value.length > 400 && /<!doctype|<html|<script/i.test(value)) {
      return `[HTML5 game: ${value.length} chars]`;
    }
    return value;
  }
  if (Array.isArray(value)) {
    return value.map((item) => sanitizeEventForInspector(item, depth + 1));
  }
  if (typeof value === "object") {
    const out: Record<string, unknown> = {};
    for (const [key, val] of Object.entries(value as Record<string, unknown>)) {
      if (key === "html_code" && typeof val === "string" && val.length > 160) {
        out[key] = `[HTML5 game: ${val.length} chars]`;
      } else {
        out[key] = sanitizeEventForInspector(val, depth + 1);
      }
    }
    return out;
  }
  return value;
}

function getEventParts(event: Record<string, unknown>): RawPart[] {
  const content = asRecord(event.content);
  const parts = content?.parts ?? event.parts;
  return Array.isArray(parts) ? (parts as RawPart[]) : [];
}

function getEventRole(event: Record<string, unknown>): string {
  const content = asRecord(event.content);
  if (typeof content?.role === "string") {
    return content.role;
  }
  if (typeof event.role === "string") {
    return event.role;
  }
  if (event.author === "user") {
    return "user";
  }
  return "model";
}

export function applyAdkEventToTurn(
  acc: TurnAccumulator,
  event: Record<string, unknown>
): {
  game: BuiltGame | null;
  activityStatus: string | null;
} {
  let activityStatus: string | null = null;
  const isPartial = event.partial === true;
  const parts = getEventParts(event);

  for (const part of parts) {
    const fc = part.function_call ?? part.functionCall;
    if (fc && typeof fc.name === "string") {
      const id =
        typeof fc.id === "string" && fc.id
          ? fc.id
          : `${fc.name}-${acc.toolCalls.length + 1}`;
      const args = asRecord(fc.args) ?? {};
      const title =
        typeof args.title === "string" && args.title ? args.title : undefined;
      const controls =
        typeof args.controls === "string" && args.controls
          ? args.controls
          : undefined;
      const htmlCode =
        typeof args.html_code === "string" ? args.html_code : "";
      const lineCount = htmlCode ? htmlCode.split("\n").length : undefined;

      const existing = acc.toolCalls.find((t) => t.id === id);
      if (existing) {
        existing.title = title ?? existing.title;
        existing.controls = controls ?? existing.controls;
        existing.lineCount = lineCount ?? existing.lineCount;
      } else {
        acc.toolCalls.push({
          id,
          name: fc.name,
          title,
          controls,
          lineCount,
          status: "running",
        });
      }
      activityStatus =
        fc.name === "publish_game"
          ? "Publishing game & Web Audio SFX to stage…"
          : `Running ${fc.name}…`;
      continue;
    }

    const fr = part.function_response ?? part.functionResponse;
    if (fr && typeof fr.name === "string") {
      const target =
        acc.toolCalls.find((t) => typeof fr.id === "string" && t.id === fr.id) ??
        [...acc.toolCalls].reverse().find((t) => t.name === fr.name);
      if (target) {
        target.status = "complete";
      }
      continue;
    }

    if (typeof part.text === "string" && part.text.length > 0) {
      if (part.thought === true) {
        if (isPartial) {
          acc.thought += part.text;
          acc.sawPartialThought = true;
        } else if (!acc.sawPartialThought) {
          acc.thought = acc.thought ? `${acc.thought}\n${part.text}` : part.text;
        } else {
          // Final non-partial consolidated thought replaces streamed partials cleanly.
          acc.thought = part.text;
          acc.sawPartialThought = false;
        }
        activityStatus = "Thinking through game design & mechanics…";
      } else {
        if (isPartial) {
          acc.text += part.text;
          acc.sawPartialText = true;
        } else if (!acc.sawPartialText) {
          acc.text = acc.text ? `${acc.text}\n\n${part.text}` : part.text;
        } else {
          // Avoid duplicating text already accumulated from partial chunks.
          if (!acc.text.includes(part.text)) {
            acc.text = part.text;
          }
          acc.sawPartialText = false;
        }
        activityStatus = "Streaming response…";
      }
    }
  }

  const game = extractGameFromEvent(event);
  return { game, activityStatus };
}

export function replaySessionEvents(
  sessionId: string,
  rawEventsList: unknown[],
  sessionState: unknown
): SessionReplay {
  const messages: ChatMessage[] = [];
  const rawEvents: RawAdkEventEntry[] = [];
  let currentGame = extractGameFromState(sessionState);
  let activeTurn: TurnAccumulator | null = null;
  let seq = 0;

  const flushTurn = () => {
    if (!activeTurn) {
      return;
    }
    if (
      activeTurn.text.trim() ||
      activeTurn.thought.trim() ||
      activeTurn.toolCalls.length > 0
    ) {
      messages.push({
        id: activeTurn.messageId,
        role: "assistant",
        text: activeTurn.text.trim(),
        thought: activeTurn.thought.trim() || undefined,
        toolCalls:
          activeTurn.toolCalls.length > 0 ? [...activeTurn.toolCalls] : undefined,
      });
    }
    activeTurn = null;
  };

  for (const raw of rawEventsList) {
    const ev = asRecord(raw);
    if (!ev) {
      continue;
    }
    seq += 1;
    const ts =
      typeof ev.timestamp === "number"
        ? new Date(ev.timestamp * 1000).toISOString()
        : new Date().toISOString();
    rawEvents.push({
      seq,
      timestamp: ts,
      event: sanitizeEventForInspector(ev) as Record<string, unknown>,
    });

    const role = getEventRole(ev);
    const parts = getEventParts(ev);
    const hasToolResponse = parts.some(
      (p) => Boolean(p.function_response ?? p.functionResponse)
    );

    if (role === "user" && !hasToolResponse) {
      flushTurn();
      const userText = parts
        .map((p) => (typeof p.text === "string" ? p.text : ""))
        .filter(Boolean)
        .join("\n")
        .trim();
      if (userText) {
        messages.push({
          id: typeof ev.id === "string" ? ev.id : `user-${seq}`,
          role: "user",
          text: userText,
        });
      }
      continue;
    }

    if (!activeTurn) {
      activeTurn = {
        messageId: typeof ev.id === "string" ? ev.id : `assistant-${seq}`,
        thought: "",
        text: "",
        sawPartialThought: false,
        sawPartialText: false,
        toolCalls: [],
      };
    }
    const { game } = applyAdkEventToTurn(activeTurn, ev);
    if (game) {
      currentGame = game;
    }
  }

  flushTurn();

  return {
    id: sessionId,
    messages,
    currentGame,
    rawEvents: rawEvents.slice(-50),
  };
}

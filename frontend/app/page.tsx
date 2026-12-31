"use client";

import { FormEvent, Fragment, KeyboardEvent, useCallback, useEffect, useRef, useState } from "react";
import { BuiltGame, GameStage } from "@/components/game-stage";
import { AuthBar } from "@/components/auth-bar";
import {
  applyAdkEventToTurn,
  ChatMessage,
  RawAdkEventEntry,
  sanitizeEventForInspector,
  SessionReplay,
  SessionSummary,
  TurnAccumulator,
} from "@/lib/adk-events";

const MODEL_OPTIONS = [
  { id: "gemini-3.8-flash", label: "Gemini 3.8 Flash" },
  { id: "gemini-4-hydrogen", label: "Gemini 4 Hydrogen" },
  { id: "gemini-4-neon", label: "Gemini 4 Neon" },
  { id: "gemini-4-carbon", label: "Gemini 4 Carbon" },
] as const;

const DEFAULT_MODEL = "gemini-4-neon";
const WELCOME_MESSAGE =
  "Hi! I'm sgb7000. Chat with me or ask me to build a playable vanilla JS web game with sound effects.";

function renderFormattedText(text: string) {
  const tokens = text.split(/(\*\*[^*]+\*\*|`[^`]+`)/g);
  return tokens.map((tok, i) => {
    if (tok.startsWith("**") && tok.endsWith("**") && tok.length > 4) {
      return <strong key={i}>{tok.slice(2, -2)}</strong>;
    }
    if (tok.startsWith("`") && tok.endsWith("`") && tok.length > 2) {
      return (
        <code key={i} className="msg-inline-code">
          {tok.slice(1, -1)}
        </code>
      );
    }
    return <Fragment key={i}>{tok}</Fragment>;
  });
}

function formatSessionLabel(session: SessionSummary, index: number): string {
  const shortId = session.id.length > 10 ? session.id.slice(-8) : session.id;
  if (session.title) {
    return `${session.title} (${shortId})`;
  }
  if (session.lastUpdateTime) {
    const dt = new Date(session.lastUpdateTime * 1000);
    const timeStr = dt.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
    return `Session #${index + 1} · ${timeStr} (${shortId})`;
  }
  return `Session ${shortId}`;
}

export default function HomePage() {
  const [selectedModel, setSelectedModel] = useState<string>(DEFAULT_MODEL);
  const [sessions, setSessions] = useState<SessionSummary[]>([]);
  const [sessionId, setSessionId] = useState<string | null>(null);
  const [messages, setMessages] = useState<ChatMessage[]>([]);
  const [currentGame, setCurrentGame] = useState<BuiltGame | null>(null);
  const [rawEvents, setRawEvents] = useState<RawAdkEventEntry[]>([]);
  const [showRawEvents, setShowRawEvents] = useState(false);
  const [inputText, setInputText] = useState("");
  const [isRunning, setIsRunning] = useState(false);
  const [loadingSession, setLoadingSession] = useState(false);
  const [activityStatus, setActivityStatus] = useState<string | null>(null);
  const [runError, setRunError] = useState<string | null>(null);

  const eventSeqRef = useRef(0);
  const messagesEndRef = useRef<HTMLDivElement | null>(null);

  const refreshSessions = useCallback(async () => {
    try {
      const resp = await fetch("/api/sessions", { cache: "no-store" });
      if (!resp.ok) {
        return;
      }
      const data = (await resp.json()) as { sessions?: SessionSummary[] };
      if (Array.isArray(data.sessions)) {
        setSessions(data.sessions);
      }
    } catch {
      // Non-fatal; session picker stays usable even if initial listing fails.
    }
  }, []);

  useEffect(() => {
    void refreshSessions();
  }, [refreshSessions]);

  useEffect(() => {
    messagesEndRef.current?.scrollIntoView({ behavior: "smooth" });
  }, [messages, isRunning]);

  const handleNewSession = () => {
    if (isRunning) {
      return;
    }
    setSessionId(null);
    setMessages([]);
    setCurrentGame(null);
    setRawEvents([]);
    setRunError(null);
    setActivityStatus(null);
  };

  const handleSelectSession = async (targetSessionId: string) => {
    if (!targetSessionId) {
      handleNewSession();
      return;
    }
    if (isRunning || targetSessionId === sessionId) {
      return;
    }
    setLoadingSession(true);
    setRunError(null);
    try {
      const resp = await fetch(
        `/api/sessions/${encodeURIComponent(targetSessionId)}`,
        { cache: "no-store" }
      );
      const data = (await resp.json()) as SessionReplay & { error?: string };
      if (!resp.ok) {
        setRunError(data.error || `Failed to load session (${resp.status}).`);
        return;
      }
      setSessionId(data.id);
      setMessages(data.messages);
      setCurrentGame(data.currentGame);
      setRawEvents(data.rawEvents);
      eventSeqRef.current = data.rawEvents.length;
    } catch (err) {
      setRunError(err instanceof Error ? err.message : "Failed to load session.");
    } finally {
      setLoadingSession(false);
    }
  };

  const submitMessage = async (rawText: string) => {
    const trimmed = rawText.trim();
    if (!trimmed || isRunning) {
      return;
    }

    setInputText("");
    setRunError(null);
    setIsRunning(true);
    setActivityStatus("Connecting to sgb7000…");

    const userMsgId = `user-${Date.now()}`;
    const assistantMsgId = `assistant-${Date.now() + 1}`;

    setMessages((prev) => [
      ...prev,
      { id: userMsgId, role: "user", text: trimmed },
      { id: assistantMsgId, role: "assistant", text: "" },
    ]);

    const acc: TurnAccumulator = {
      messageId: assistantMsgId,
      thought: "",
      text: "",
      sawPartialThought: false,
      sawPartialText: false,
      toolCalls: [],
    };

    const syncAssistantMessage = () => {
      setMessages((prev) =>
        prev.map((m) =>
          m.id === assistantMsgId
            ? {
                ...m,
                text: acc.text,
                thought: acc.thought || undefined,
                toolCalls: acc.toolCalls.length > 0 ? [...acc.toolCalls] : undefined,
              }
            : m
        )
      );
    };

    try {
      const resp = await fetch("/api/chat", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          sessionId,
          message: trimmed,
          model: selectedModel,
        }),
      });

      if (!resp.ok || !resp.body) {
        let errorMessage = `Agent request failed (${resp.status}).`;
        try {
          const errJson = (await resp.json()) as { error?: string };
          if (errJson.error) {
            errorMessage = errJson.error;
          }
        } catch {
          // Use fallback HTTP error message.
        }
        setRunError(errorMessage);
        setMessages((prev) => prev.filter((m) => m.id !== assistantMsgId));
        return;
      }

      const reader = resp.body.getReader();
      const decoder = new TextDecoder();
      let buffer = "";

      const handleSseBlock = (block: string) => {
        let eventName = "message";
        const dataLines: string[] = [];
        for (const line of block.split(/\r?\n/)) {
          if (line.startsWith("event:")) {
            eventName = line.slice(6).trim();
          } else if (line.startsWith("data:")) {
            dataLines.push(line.slice(5).trim());
          }
        }
        if (dataLines.length === 0) {
          return;
        }
        let parsed: Record<string, unknown>;
        try {
          parsed = JSON.parse(dataLines.join("\n")) as Record<string, unknown>;
        } catch {
          return;
        }

        if (eventName === "session" && typeof parsed.sessionId === "string") {
          setSessionId(parsed.sessionId);
          return;
        }

        if (eventName === "error") {
          setRunError(
            typeof parsed.message === "string"
              ? parsed.message
              : "Agent execution failed."
          );
          return;
        }

        if (eventName === "adk") {
          eventSeqRef.current += 1;
          const sanitized = sanitizeEventForInspector(parsed) as Record<
            string,
            unknown
          >;
          setRawEvents((prev) =>
            [
              ...prev,
              {
                seq: eventSeqRef.current,
                timestamp: new Date().toISOString(),
                event: sanitized,
              },
            ].slice(-50)
          );

          const { game, activityStatus: nextStatus } = applyAdkEventToTurn(
            acc,
            parsed
          );
          if (nextStatus) {
            setActivityStatus(nextStatus);
          }
          if (game) {
            setCurrentGame(game);
          }
          syncAssistantMessage();
        }
      };

      while (true) {
        const { done, value } = await reader.read();
        if (done) {
          break;
        }
        buffer += decoder.decode(value, { stream: true });
        const blocks = buffer.split(/\r?\n\r?\n/);
        buffer = blocks.pop() ?? "";
        for (const block of blocks) {
          if (block.trim()) {
            handleSseBlock(block);
          }
        }
      }

      if (buffer.trim()) {
        handleSseBlock(buffer);
      }

      if (!acc.text.trim() && !acc.thought.trim() && acc.toolCalls.length === 0) {
        setMessages((prev) => prev.filter((m) => m.id !== assistantMsgId));
      }
      await refreshSessions();
    } catch (err) {
      setRunError(err instanceof Error ? err.message : "Agent request failed.");
      setMessages((prev) => prev.filter((m) => m.id !== assistantMsgId));
    } finally {
      setIsRunning(false);
      setActivityStatus(null);
    }
  };

  const handleSubmit = (e: FormEvent) => {
    e.preventDefault();
    void submitMessage(inputText);
  };

  const handleKeyDown = (e: KeyboardEvent<HTMLTextAreaElement>) => {
    if (e.key === "Enter" && !e.shiftKey) {
      e.preventDefault();
      void submitMessage(inputText);
    }
  };

  return (
    <main className="studio-shell">
      <aside className="chat-pane" aria-label="sgb7000 Chat">
        <div className="pane-header">
          <div className="pane-title-group">
            <h1 className="pane-title">sgb7000 Game Builder</h1>
            <span className="badge">ADK Direct</span>
          </div>
          <AuthBar />
          <label className="model-picker" aria-label="Select Gemini model">
            <span className="model-picker-label">Model</span>
            <select
              data-testid="model-selector"
              className="model-select"
              value={selectedModel}
              onChange={(e) => setSelectedModel(e.target.value)}
              disabled={isRunning}
            >
              {MODEL_OPTIONS.map((m) => (
                <option key={m.id} value={m.id}>
                  {m.label}
                </option>
              ))}
            </select>
          </label>
          <div className="session-controls">
            <select
              data-testid="session-selector"
              aria-label="Select Agent Runtime session"
              className="model-select session-select"
              value={sessionId ?? ""}
              onChange={(e) => void handleSelectSession(e.target.value)}
              disabled={isRunning || loadingSession}
            >
              <option value="">
                {sessionId ? "— Switch session —" : "New session (unsaved)"}
              </option>
              {sessionId && !sessions.some((s) => s.id === sessionId) && (
                <option value={sessionId}>
                  Current session ({sessionId.slice(-8)})
                </option>
              )}
              {sessions.map((s, idx) => (
                <option key={s.id} value={s.id}>
                  {formatSessionLabel(s, idx)}
                </option>
              ))}
            </select>
            <button
              type="button"
              className="btn btn-sm"
              data-testid="new-session-button"
              disabled={isRunning || loadingSession}
              onClick={handleNewSession}
            >
              New Session
            </button>
            <button
              type="button"
              className={`btn btn-sm ${showRawEvents ? "btn-accent" : ""}`}
              data-testid="raw-events-toggle"
              aria-expanded={showRawEvents}
              onClick={() => setShowRawEvents((v) => !v)}
              title="Toggle Raw ADK SSE Event Inspector"
            >
              Events ({rawEvents.length})
            </button>
          </div>
        </div>

        {runError && (
          <div className="error-banner" role="alert" data-testid="chat-error-banner">
            <span>
              <strong>Agent error:</strong> {runError}
            </span>
            <button
              type="button"
              className="error-banner-dismiss"
              aria-label="Dismiss error"
              onClick={() => setRunError(null)}
            >
              &times;
            </button>
          </div>
        )}

        {showRawEvents && (
          <section
            className="raw-events-panel"
            aria-label="Raw ADK Event Inspector"
            data-testid="raw-events-panel"
          >
            <div className="raw-events-header">
              <span>Raw ADK Events (latest {rawEvents.length})</span>
              <button
                type="button"
                className="btn btn-sm"
                onClick={() => setRawEvents([])}
              >
                Clear
              </button>
            </div>
            <div className="raw-events-list">
              {rawEvents.length === 0 ? (
                <div className="raw-events-empty">
                  Send a message to inspect live Agent Runtime SSE JSON frames.
                </div>
              ) : (
                rawEvents.map((entry) => (
                  <pre key={entry.seq} className="raw-event-item">
                    <code>
                      #{entry.seq} {JSON.stringify(entry.event, null, 2)}
                    </code>
                  </pre>
                ))
              )}
            </div>
          </section>
        )}

        <div className="direct-chat-body">
          <div className="chat-messages" data-testid="chat-messages">
            <div className="msg-bubble msg-assistant">
              <div className="msg-text">{WELCOME_MESSAGE}</div>
            </div>

            {messages.map((msg) => (
              <div
                key={msg.id}
                className={`msg-bubble ${
                  msg.role === "user" ? "msg-user" : "msg-assistant"
                }`}
              >
                {msg.thought && (
                  <details className="thought-block" data-testid="thought-block">
                    <summary className="thought-summary">
                      Thought process ({msg.thought.length} chars)
                    </summary>
                    <pre className="thought-content">{msg.thought}</pre>
                  </details>
                )}

                {msg.toolCalls?.map((tc) => (
                  <div
                    key={tc.id}
                    className="tool-card"
                    data-testid={
                      tc.name === "publish_game"
                        ? "publish-game-card"
                        : `tool-card-${tc.name}`
                    }
                  >
                    <div className="tool-card-header">
                      <span
                        className={
                          tc.status === "complete"
                            ? "status-check"
                            : "pulse-dot pulse-dot-sm"
                        }
                        aria-hidden="true"
                      />
                      <span className="tool-card-title">
                        {tc.name === "publish_game"
                          ? tc.status === "complete"
                            ? `Published: ${tc.title || "Web Game"}`
                            : `Building: ${tc.title || "Web Game"}…`
                          : tc.status === "complete"
                            ? `Completed: ${tc.name}`
                            : `Running: ${tc.name}…`}
                      </span>
                    </div>
                    {tc.controls && (
                      <div className="tool-card-meta">Controls: {tc.controls}</div>
                    )}
                    {tc.lineCount && tc.lineCount > 0 && (
                      <div className="tool-card-meta">
                        Single-file HTML5 + Vanilla JS ({tc.lineCount} lines)
                      </div>
                    )}
                  </div>
                ))}

                {msg.text ? (
                  <div className="msg-text">{renderFormattedText(msg.text)}</div>
                ) : (
                  msg.role === "assistant" &&
                  isRunning && (
                    <div className="msg-thinking-inline">
                      <span className="pulse-dot pulse-dot-sm" aria-hidden="true" />
                      <span>{activityStatus || "Thinking…"}</span>
                    </div>
                  )
                )}
              </div>
            ))}
            <div ref={messagesEndRef} />
          </div>

          <form className="chat-composer" onSubmit={handleSubmit}>
            <textarea
              data-testid="chat-input"
              className="chat-textarea"
              rows={2}
              placeholder="Ask sgb7000 to build a game (e.g., Build a Neon Pong game)..."
              value={inputText}
              onChange={(e) => setInputText(e.target.value)}
              onKeyDown={handleKeyDown}
              disabled={isRunning || loadingSession}
            />
            <button
              type="submit"
              className="btn btn-accent chat-send-btn"
              data-testid="chat-send-button"
              disabled={isRunning || loadingSession || !inputText.trim()}
            >
              {isRunning ? "Running…" : "Send"}
            </button>
          </form>
        </div>
      </aside>
      <GameStage
        game={currentGame}
        isBuilding={isRunning}
        activityStatus={activityStatus}
        selectedModel={selectedModel}
        runError={runError}
      />
    </main>
  );
}

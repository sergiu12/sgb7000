"use client";

import { useEffect, useMemo, useRef, useState } from "react";

export interface BuiltGame {
  title: string;
  description: string;
  controls: string;
  html_code: string;
  version?: string;
  deployment?: string;
  model?: string;
}

interface GameStageProps {
  game: BuiltGame | null;
  isBuilding?: boolean;
  activityStatus?: string | null;
  selectedModel?: string;
  runError?: string | null;
}

function buildGameFilename(title: string): string {
  const slug = title
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "");
  return `${slug || "sgb7000-game"}.html`;
}

const IFRAME_ERROR_EVENT = "sgb7000-iframe-error";

/**
 * Injects a tiny error reporter into the iframe srcDoc without weakening
 * sandbox="allow-scripts", so runtime script exceptions surface visibly in the
 * studio instead of leaving dead buttons silently in the browser console.
 */
function withRuntimeErrorGuard(html: string): string {
  const guard =
    `<script>(function(){function r(m){try{parent.postMessage({type:"${IFRAME_ERROR_EVENT}",message:String(m||"Runtime script error")},"*")}catch(_){}}` +
    `window.addEventListener("error",function(e){r(e.message||(e.error&&e.error.message)||"Uncaught script error")});` +
    `window.addEventListener("unhandledrejection",function(e){var x=e.reason;r(x&&x.message?x.message:String(x||"Unhandled promise rejection"))});})();</script>`;
  if (/<head\b[^>]*>/i.test(html)) {
    return html.replace(/<head\b[^>]*>/i, (m) => `${m}${guard}`);
  }
  return `${guard}${html}`;
}

export function GameStage({
  game,
  isBuilding = false,
  activityStatus = null,
  selectedModel,
  runError = null,
}: GameStageProps) {
  const [reloadKey, setReloadKey] = useState(0);
  const [showCode, setShowCode] = useState(false);
  const [elapsedSec, setElapsedSec] = useState(0);
  const [iframeError, setIframeError] = useState<string | null>(null);
  const iframeRef = useRef<HTMLIFrameElement | null>(null);

  const guardedSrcDoc = useMemo(
    () => (game?.html_code ? withRuntimeErrorGuard(game.html_code) : ""),
    [game?.html_code]
  );

  useEffect(() => {
    setIframeError(null);
  }, [game?.html_code, reloadKey]);

  useEffect(() => {
    const onMessage = (event: MessageEvent) => {
      if (
        iframeRef.current &&
        event.source === iframeRef.current.contentWindow &&
        event.data &&
        typeof event.data === "object" &&
        event.data.type === IFRAME_ERROR_EVENT &&
        typeof event.data.message === "string"
      ) {
        setIframeError(event.data.message);
      }
    };
    window.addEventListener("message", onMessage);
    return () => window.removeEventListener("message", onMessage);
  }, []);

  useEffect(() => {
    if (!isBuilding) {
      setElapsedSec(0);
      return;
    }
    const startedAt = Date.now();
    const timer = window.setInterval(() => {
      setElapsedSec(Math.max(1, Math.floor((Date.now() - startedAt) / 1000)));
    }, 500);
    return () => window.clearInterval(timer);
  }, [isBuilding]);

  const statusText = activityStatus || "Working on your request…";

  const handleDownloadHtml = () => {
    if (!game?.html_code) {
      return;
    }
    const blob = new Blob([game.html_code], {
      type: "text/html;charset=utf-8",
    });
    const url = URL.createObjectURL(blob);
    const link = document.createElement("a");
    link.href = url;
    link.download = buildGameFilename(game.title);
    document.body.appendChild(link);
    link.click();
    link.remove();
    window.setTimeout(() => URL.revokeObjectURL(url), 1000);
  };

  if (!game || !game.html_code) {
    return (
      <section className="stage-pane" aria-label="Game Stage">
        <div className="stage-toolbar">
          <div className="stage-meta">
            <strong>Game Stage</strong>
            <span className="stage-controls">
              {isBuilding ? statusText : "Waiting for sgb7000 to publish a game"}
            </span>
          </div>
          <div className="stage-actions">
            {selectedModel && <span className="badge badge-muted">{selectedModel}</span>}
            <span className="badge">{isBuilding ? `Live · ${elapsedSec}s` : "ADK Live"}</span>
          </div>
        </div>
        {runError && (
          <div className="error-banner" role="alert" data-testid="agent-error-banner">
            <strong>Agent error:</strong> {runError}
          </div>
        )}
        <div className="stage-viewport">
          <div className="empty-stage" data-testid="empty-game-stage">
            {isBuilding ? (
              <div className="building-state" data-testid="stage-building-indicator">
                <div className="pulse-row">
                  <span className="pulse-dot" />
                  <h2>{statusText}</h2>
                </div>
                <p>
                  Streaming thoughts and tool actions in the chat panel ({elapsedSec}s elapsed)…
                </p>
              </div>
            ) : (
              <>
                <h2>No Game Built Yet</h2>
                <p>
                  Ask <strong>sgb7000</strong> in the chat to build a vanilla JS web game with
                  synthesized Web Audio sound effects — for example, &ldquo;Build a Neon Pong
                  game&rdquo; or &ldquo;Create a Mario-style platformer&rdquo;.
                </p>
              </>
            )}
          </div>
        </div>
      </section>
    );
  }

  return (
    <section className="stage-pane" aria-label="Game Stage">
      <div className="stage-toolbar">
        <div className="stage-meta">
          <strong data-testid="game-title">{game.title}</strong>
          <span className="stage-controls">
            {game.controls ? `Controls: ${game.controls}` : game.description}
          </span>
        </div>
        <div className="stage-actions">
          {isBuilding && (
            <span className="badge badge-live" data-testid="stage-building-indicator">
              <span className="pulse-dot pulse-dot-sm" /> {statusText} ({elapsedSec}s)
            </span>
          )}
          {(game.model || selectedModel) && (
            <span className="badge badge-muted" data-testid="game-model-badge">
              {game.model || selectedModel}
            </span>
          )}
          {game.deployment && game.deployment !== "local" && (
            <span className="badge badge-muted">{game.deployment}</span>
          )}
          {game.version && (
            <span className="badge">
              {game.version.startsWith("v") ? game.version : `v${game.version}`}
            </span>
          )}
          <button
            type="button"
            className="btn"
            onClick={() => setReloadKey((k) => k + 1)}
          >
            Restart
          </button>
          <button
            type="button"
            className="btn"
            data-testid="download-game-button"
            onClick={handleDownloadHtml}
          >
            Download HTML
          </button>
          <button
            type="button"
            className="btn"
            onClick={() => setShowCode((v) => !v)}
          >
            {showCode ? "Play Game" : "View Code"}
          </button>
        </div>
      </div>
      {runError && (
        <div className="error-banner" role="alert" data-testid="agent-error-banner">
          <strong>Agent error:</strong> {runError}
        </div>
      )}
      {iframeError && (
        <div className="error-banner" role="alert" data-testid="iframe-error-banner">
          <span>
            <strong>Game runtime error:</strong> {iframeError} — ask <code>sgb7000</code> in chat
            to fix it.
          </span>
          <button
            type="button"
            className="error-banner-dismiss"
            aria-label="Dismiss game error"
            onClick={() => setIframeError(null)}
          >
            &times;
          </button>
        </div>
      )}
      <div className="stage-viewport">
        {showCode ? (
          <pre className="code-view" data-testid="game-source-code">
            <code>{game.html_code}</code>
          </pre>
        ) : (
          <iframe
            ref={iframeRef}
            key={`${game.title}-${reloadKey}`}
            data-testid="game-iframe"
            className="game-iframe"
            title={game.title}
            sandbox="allow-scripts"
            srcDoc={guardedSrcDoc}
          />
        )}
      </div>
    </section>
  );
}

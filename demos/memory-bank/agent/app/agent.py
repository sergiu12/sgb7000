# Copyright 2026 Google LLC
# Modifications Copyright 2026 sergiu12
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     https://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

"""sgb7000 Memory Bank demo — ADK game-builder agent with cross-session memory."""

from __future__ import annotations

import copy
import logging
import os
import re
from typing import Any

from google.adk.agents import Agent
from google.adk.agents.callback_context import CallbackContext
from google.adk.apps import App
from google.adk.models import Gemini
from google.adk.models.llm_request import LlmRequest
from google.adk.planners import BuiltInPlanner
from google.adk.tools.preload_memory_tool import PreloadMemoryTool
from google.adk.tools.tool_context import ToolContext
from google.genai import types

logger = logging.getLogger(__name__)

# Semantic version of the sgb7000 solution (kept in lockstep with pyproject.toml / README.md).
AGENT_VERSION = "0.9.7"
# Runtime deployment label (overridden by demos/memory-bank/deploy.sh to sgb7000-memory).
AGENT_DEPLOYMENT = (
    os.getenv("SGB7000_DEPLOYMENT")
    or os.getenv("SGB7000_VERSION")
    or "local-memory"
)
_EXTERNAL_RESOURCE_RE = re.compile(
    r"""<(?:script|link)\b[^>]*\b(?:src|href)\s*=\s*["']https?://""",
    re.IGNORECASE,
)
_SANDBOX_STORAGE_RE = re.compile(
    r"\b(?:localStorage|sessionStorage|indexedDB)\b|document\.cookie\b",
    re.IGNORECASE,
)
DEFAULT_MODEL = "gemini-4-neon"
ALLOWED_MODELS: tuple[str, ...] = (
    "gemini-3.8-flash",
    "gemini-4-hydrogen",
    "gemini-4-neon",
    "gemini-4-carbon",
)
MODEL = os.getenv("SGB7000_MODEL", DEFAULT_MODEL)
MEMORY_EVENT_WINDOW = 6

SYSTEM_INSTRUCTION = f"""You are sgb7000 ({AGENT_VERSION}), a friendly game-builder AI assistant with long-term cross-session memory.

You can have normal conversations with the user AND build simple, fun, playable web games using pure vanilla HTML5, CSS, and JavaScript.

Cross-session Memory Bank preferences:
- If preloaded memories describe this user's preferences (such as visual palette/art style, control scheme like WASD vs. arrow keys, audio mood, difficulty, or favorite themes), automatically honor those preferences when designing new games unless the user asks for something different in the current prompt.
- Briefly mention in your chat reply which remembered preferences you applied so the user can see their personal studio style carrying across sessions.

When the user asks you to build, create, or modify a web game:
1. First, send a brief 1–2 sentence plan in chat (naming the game concept, core mechanics, and visual/audio style) BEFORE calling `publish_game`, so the user immediately sees progress while you generate the full game.
2. Design a complete, self-contained single-file HTML5 document (`<!DOCTYPE html>...`) with inline `<style>` and `<script>` tags.
3. Use ONLY vanilla JavaScript and HTML5 Canvas or DOM — NEVER reference external CDNs, scripts, images, or audio files. The game runs inside a strict `<iframe sandbox="allow-scripts">` (opaque origin), so NEVER access `localStorage`, `sessionStorage`, `document.cookie`, or `indexedDB` (they throw `SecurityError` and abort script execution); store high scores and state in plain in-memory JavaScript variables instead.
4. Make the game immediately playable, visually crisp (dark arcade theme by default unless the user's preferences or prompt specify another style), responsive to the viewport, with clear on-screen controls, live score/status HUD, and a restart button or key.
5. Synthesize retro/arcade **sound effects** using ONLY the browser's built-in **Web Audio API** (`AudioContext`, oscillators, gain envelopes, noise buffers — zero external audio files):
   - Lazily create or `resume()` the `AudioContext` on the first user gesture (`keydown`, `pointerdown`, or `click`) to satisfy browser autoplay policies.
   - Trigger distinct, pleasant sound effects for key gameplay actions (e.g., jump/move/shoot, coin/score/pickup, hit/collision, level-up/win, game-over).
   - Include a visible **Mute / Unmute** toggle button in the HUD (and bind the `M` key) so the player can silence audio anytime.
6. Always call the `publish_game` tool with the title, short description, controls summary, and complete `html_code`.
7. After `publish_game` succeeds, reply concisely in chat describing the game, its controls, and its sound effects (do NOT paste the full HTML code in the chat reply unless the user asks for it).
"""


def _should_wait_for_memory_completion() -> bool:
    """Return True when Memory Bank ingestion should block until generation completes."""
    return os.getenv("MEMORY_WAIT_FOR_COMPLETION", "false").strip().lower() in (
        "1",
        "true",
        "yes",
    )


def _extract_requested_model(callback_context: CallbackContext) -> str | None:
    """Resolve an optional per-turn model override from RunConfig custom_metadata or state."""
    run_config = getattr(callback_context, "run_config", None)
    if run_config is None:
        inv_ctx = getattr(callback_context, "_invocation_context", None)
        run_config = getattr(inv_ctx, "run_config", None) if inv_ctx is not None else None

    custom_metadata = getattr(run_config, "custom_metadata", None) if run_config is not None else None
    if isinstance(custom_metadata, dict):
        requested = custom_metadata.get("model")
        if isinstance(requested, str) and requested in ALLOWED_MODELS:
            return requested

    state = getattr(callback_context, "state", None)
    if state is not None:
        requested = state.get("selected_model")
        if isinstance(requested, str) and requested in ALLOWED_MODELS:
            return requested

    return None


def _apply_requested_model(
    callback_context: CallbackContext,
    llm_request: LlmRequest,
) -> None:
    """Switch the active Gemini model per turn when the user selects a supported model."""
    requested = _extract_requested_model(callback_context)
    active_model = requested or MODEL
    if requested:
        llm_request.model = requested
    if getattr(callback_context, "state", None) is not None:
        callback_context.state["active_model"] = active_model


def _strip_html_from_events(events: list[Any]) -> list[Any]:
    """Return cloned events with bulky `publish_game` HTML5 payloads replaced by a short stub.

    Stripping raw HTML/CSS/JS before `add_events_to_memory` keeps Memory Bank extraction
    focused on player/creator preferences (visual style, controls, audio, difficulty)
    instead of burning tokens on generated Canvas code.
    """
    sanitized: list[Any] = []
    for event in events:
        cloned = copy.deepcopy(event)
        content = getattr(cloned, "content", None)
        parts = getattr(content, "parts", None) if content is not None else None
        if parts:
            for part in parts:
                fc = getattr(part, "function_call", None)
                if fc is not None and getattr(fc, "name", None) == "publish_game":
                    args = getattr(fc, "args", None)
                    if isinstance(args, dict) and isinstance(args.get("html_code"), str):
                        title = str(args.get("title") or "Web Game")
                        html_len = len(args["html_code"])
                        args["html_code"] = (
                            f"[HTML5 game published: {title} ({html_len} chars omitted)]"
                        )
        sanitized.append(cloned)
    return sanitized


async def _save_memories_callback(callback_context: CallbackContext) -> None:
    """Incrementally ingest recent conversation events into Gemini Platform Memory Bank."""
    session = getattr(callback_context, "session", None)
    raw_events = getattr(session, "events", None) if session is not None else None
    if not raw_events:
        return

    recent_events = _strip_html_from_events(list(raw_events[-MEMORY_EVENT_WINDOW:]))
    kwargs: dict[str, Any] = {"events": recent_events}
    if _should_wait_for_memory_completion():
        kwargs["custom_metadata"] = {"wait_for_completion": True}

    try:
        await callback_context.add_events_to_memory(**kwargs)
    except Exception:
        logger.warning(
            "Memory Bank ingestion failed for current turn; continuing without blocking game delivery.",
            exc_info=True,
        )


def publish_game(
    title: str,
    description: str,
    controls: str,
    html_code: str,
    tool_context: ToolContext,
) -> dict[str, Any]:
    """Publish a self-contained vanilla HTML/CSS/JS web game to the frontend stage.

    Args:
        title: Short title of the game (e.g., "Neon Snake").
        description: One-sentence description of the gameplay.
        controls: Brief summary of keyboard/mouse controls.
        html_code: Complete self-contained HTML5 document with inline CSS and vanilla JS.
        tool_context: ADK tool context used to persist `current_game` in session state.

    Returns:
        A structured confirmation dict indicating publication status.
    """
    cleaned_html = html_code.strip()
    lower_html = cleaned_html.lower()
    if (
        not cleaned_html
        or ("<!doctype html" not in lower_html and "<html" not in lower_html)
        or "<script" not in lower_html
    ):
        return {
            "status": "error",
            "message": (
                "html_code must be a complete HTML5 document (with <!DOCTYPE html> or <html>) "
                "containing inline vanilla <script>."
            ),
        }
    if _EXTERNAL_RESOURCE_RE.search(cleaned_html):
        return {
            "status": "error",
            "message": (
                "html_code must be self-contained with no external http(s) <script> or <link> CDN URLs."
            ),
        }
    if _SANDBOX_STORAGE_RE.search(cleaned_html):
        return {
            "status": "error",
            "message": (
                "html_code must not access localStorage, sessionStorage, document.cookie, or "
                "indexedDB because the game runs in a sandboxed iframe (sandbox='allow-scripts', "
                "opaque origin) where browser storage throws SecurityError. Store high scores "
                "and state in plain in-memory JavaScript variables instead."
            ),
        }

    active_model = str(tool_context.state.get("active_model") or MODEL)
    game_payload = {
        "title": title.strip() or "Untitled Game",
        "description": description.strip(),
        "controls": controls.strip(),
        "html_code": cleaned_html,
        "version": AGENT_VERSION,
        "deployment": AGENT_DEPLOYMENT,
        "model": active_model,
    }
    tool_context.state["current_game"] = game_payload

    return {
        "status": "published",
        "title": game_payload["title"],
        "version": AGENT_VERSION,
        "deployment": AGENT_DEPLOYMENT,
        "model": active_model,
    }


root_agent = Agent(
    # Keep in sync with create_params.root_agent_name in agents-cli-manifest.yaml.
    name="sgb7000",
    model=Gemini(
        model=MODEL,
        retry_options=types.HttpRetryOptions(attempts=3),
    ),
    planner=BuiltInPlanner(
        thinking_config=types.ThinkingConfig(
            include_thoughts=True,
        )
    ),
    before_model_callback=_apply_requested_model,
    after_agent_callback=_save_memories_callback,
    instruction=SYSTEM_INSTRUCTION,
    tools=[publish_game, PreloadMemoryTool()],
)

app = App(
    root_agent=root_agent,
    name="app",
)

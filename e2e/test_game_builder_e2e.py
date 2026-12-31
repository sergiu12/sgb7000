"""Automated Playwright E2E tests for the Core direct Next.js <-> Agent Runtime Game Studio.

Runs against either:
1. A live or local URL via `E2E_FRONTEND_URL`,
2. A self-started production Next.js Core frontend with built-in `MOCK_MODE=true`
   (default when `E2E_FRONTEND_URL` is unset — zero external processes needed), or
3. A remote Gemini Platform Computer Use Sandbox over CDP when `CDP_WS_URL` is set.
"""

from __future__ import annotations

import json
import os
import socket
import subprocess
import threading
import time
import urllib.error
import urllib.request
from collections.abc import Iterator
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

from playwright.async_api import Page, async_playwright

REPO_ROOT = Path(__file__).resolve().parent.parent
CORE_FRONTEND_DIR = REPO_ROOT / "frontend"
SCREENSHOT_DIR = Path(os.getenv("E2E_SCREENSHOT_DIR", str(REPO_ROOT / ".local" / "qa" / "screenshots")))


def _free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return int(sock.getsockname()[1])


@contextmanager
def start_core_frontend_server(
    extra_env: dict[str, str] | None = None,
) -> Iterator[str]:
    """Start the production-built Core Next.js server on a free localhost port."""
    port = _free_port()
    env = os.environ.copy()
    env["PORT"] = str(port)
    env["HOSTNAME"] = "127.0.0.1"
    env.setdefault("MOCK_MODE", "true")
    if extra_env:
        env.update(extra_env)

    proc = subprocess.Popen(
        ["npx", "next", "start", "-H", "127.0.0.1", "-p", str(port)],
        cwd=str(CORE_FRONTEND_DIR),
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    base_url = f"http://127.0.0.1:{port}"
    try:
        deadline = time.time() + 30.0
        while time.time() < deadline:
            if proc.poll() is not None:
                out = proc.stdout.read() if proc.stdout else ""
                raise RuntimeError(f"Core Next.js server exited early ({proc.returncode}): {out}")
            try:
                with urllib.request.urlopen(base_url, timeout=1.5) as resp:
                    if resp.status < 500:
                        break
            except (urllib.error.URLError, TimeoutError, OSError):
                pass
            time.sleep(0.25)
        else:
            raise TimeoutError(f"Core Next.js server did not become ready at {base_url}")
        yield base_url
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()


async def run_game_builder_assertions(page: Page, target_url: str) -> Path:
    """Drive the Core direct Next.js UI and assert game rendering, sessions, and event inspector."""
    page_errors: list[str] = []
    page.on("pageerror", lambda exc: page_errors.append(str(exc)))

    await page.goto(target_url, wait_until="domcontentloaded", timeout=60_000)

    # Initial empty stage and greeting.
    await page.get_by_test_id("empty-game-stage").wait_for(state="visible", timeout=15_000)
    await page.get_by_text("Hi! I'm sgb7000.").wait_for(state="visible", timeout=15_000)

    # Select Gemini 4 Neon via the model selector.
    model_select = page.get_by_test_id("model-selector")
    await model_select.wait_for(state="visible", timeout=10_000)
    await model_select.select_option("gemini-4-neon")

    # Send a game-building request.
    chat_input = page.get_by_test_id("chat-input")
    await chat_input.wait_for(state="visible", timeout=15_000)
    await chat_input.fill("Build a Neon Pong game with vanilla JS")
    await chat_input.press("Enter")

    # Wait for the published game iframe to mount via ADK actions.state_delta.
    game_iframe = page.get_by_test_id("game-iframe")
    await game_iframe.wait_for(state="visible", timeout=45_000)

    game_title = await page.get_by_test_id("game-title").inner_text()
    assert game_title.strip(), "Expected a non-empty game title"

    model_badge = await page.get_by_test_id("game-model-badge").inner_text()
    assert "gemini-4-neon" in model_badge, f"Expected gemini-4-neon badge, got {model_badge}"

    await page.get_by_test_id("publish-game-card").wait_for(state="visible", timeout=10_000)
    await page.get_by_test_id("thought-block").first.wait_for(state="visible", timeout=10_000)

    # Verify playable HTML5 + Web Audio API SFX inside strictly sandboxed srcdoc.
    sandbox_attr = await game_iframe.get_attribute("sandbox")
    assert sandbox_attr == "allow-scripts", (
        f"Expected strict sandbox='allow-scripts', got {sandbox_attr!r}"
    )
    srcdoc = await game_iframe.get_attribute("srcdoc")
    assert srcdoc and ("<canvas" in srcdoc.lower() or "<script" in srcdoc.lower())
    assert "audiocontext" in srcdoc.lower(), "Expected Web Audio API sound effects in game HTML"

    # Verify View Code displays raw un-instrumented HTML, toggles back, and Restart remounts.
    await page.get_by_role("button", name="View Code").click()
    code_view = page.get_by_test_id("game-source-code")
    await code_view.wait_for(state="visible", timeout=5_000)
    code_text = await code_view.inner_text()
    assert "audiocontext" in code_text.lower()
    assert "sgb7000-iframe-error" not in code_text
    await page.get_by_role("button", name="Play Game").click()
    await game_iframe.wait_for(state="visible", timeout=5_000)
    await page.get_by_role("button", name="Restart").click()
    await game_iframe.wait_for(state="visible", timeout=5_000)

    # Verify Raw ADK Event Inspector toggle displays sanitized live JSON frames.
    await page.get_by_test_id("raw-events-toggle").click()
    raw_panel = page.get_by_test_id("raw-events-panel")
    await raw_panel.wait_for(state="visible", timeout=5_000)
    raw_text = await raw_panel.inner_text()
    assert "publish_game" in raw_text, "Expected publish_game event in Raw ADK Event Inspector"
    await page.get_by_test_id("raw-events-toggle").click()

    # Verify Download HTML works cleanly and keeps the downloaded HTML un-instrumented.
    download_btn = page.get_by_test_id("download-game-button")
    await download_btn.wait_for(state="visible", timeout=10_000)
    async with page.expect_download() as dl_info:
        await download_btn.click()
    download = await dl_info.value
    assert download.suggested_filename.endswith(".html")
    dl_path = await download.path()
    assert dl_path is not None
    downloaded_html = Path(dl_path).read_text(encoding="utf-8")
    assert "audiocontext" in downloaded_html.lower()
    assert "sgb7000-iframe-error" not in downloaded_html

    SCREENSHOT_DIR.mkdir(parents=True, exist_ok=True)
    screenshot_path = SCREENSHOT_DIR / "core-game-builder-e2e.png"
    await page.screenshot(path=str(screenshot_path), full_page=True)

    # Verify New Session clears stage and Session Picker restores the prior session + game.
    session_select = page.get_by_test_id("session-selector")
    saved_session_id = await session_select.input_value()
    assert saved_session_id, "Expected an active session ID after first turn"

    await page.get_by_test_id("new-session-button").click()
    await page.get_by_test_id("empty-game-stage").wait_for(state="visible", timeout=10_000)

    await session_select.select_option(saved_session_id)
    await page.get_by_test_id("game-iframe").wait_for(state="visible", timeout=15_000)
    restored_title = await page.get_by_test_id("game-title").inner_text()
    assert restored_title == game_title

    assert not page_errors, f"Uncaught page errors during E2E run: {page_errors}"
    return screenshot_path


async def test_game_builder_end_to_end() -> None:
    """Run the full Core direct Next.js -> ADK Game Stage E2E flow."""
    cdp_ws_url = os.getenv("CDP_WS_URL")
    cdp_headers_raw = os.getenv("CDP_WS_HEADERS_JSON")
    cdp_headers = json.loads(cdp_headers_raw) if cdp_headers_raw else None
    explicit_url = os.getenv("E2E_FRONTEND_URL")

    @contextmanager
    def _target_url_ctx() -> Iterator[str]:
        if explicit_url:
            yield explicit_url
        else:
            with start_core_frontend_server({"MOCK_MODE": "true"}) as url:
                yield url

    with _target_url_ctx() as target_url:
        async with async_playwright() as p:
            if cdp_ws_url:
                browser = await p.chromium.connect_over_cdp(
                    endpoint_url=cdp_ws_url,
                    headers=cdp_headers,
                )
                context = browser.contexts[0] if browser.contexts else await browser.new_context()
                page = context.pages[0] if context.pages else await context.new_page()
                try:
                    await run_game_builder_assertions(page, target_url)
                finally:
                    await browser.close()
            else:
                video_dir = os.getenv("E2E_VIDEO_DIR")
                browser = await p.chromium.launch(headless=True)
                context_kwargs: dict[str, object] = {"viewport": {"width": 1440, "height": 900}}
                if video_dir:
                    Path(video_dir).mkdir(parents=True, exist_ok=True)
                    context_kwargs["record_video_dir"] = video_dir
                    context_kwargs["record_video_size"] = {"width": 1440, "height": 900}
                context = await browser.new_context(**context_kwargs)
                page = await context.new_page()
                try:
                    await run_game_builder_assertions(page, target_url)
                finally:
                    await context.close()
                    await browser.close()


@contextmanager
def _local_adk_mock_server(game_html: str) -> Iterator[tuple[str, dict[str, Any]]]:
    """Simulate a local ADK FastAPI server (/api/reasoning_engine + /api/stream_reasoning_engine)."""
    port = _free_port()
    state: dict[str, Any] = {
        "sessions": {},
        "stream_requests": [],
    }

    class _Handler(BaseHTTPRequestHandler):
        def log_message(self, format: str, *args: Any) -> None:  # noqa: A002
            return

        def do_POST(self) -> None:  # noqa: N802
            length = int(self.headers.get("Content-Length", "0"))
            body = json.loads(self.rfile.read(length).decode("utf-8")) if length else {}
            method = body.get("class_method")
            inp = body.get("input") or {}

            if self.path == "/api/reasoning_engine":
                if method == "async_create_session":
                    sid = "local-adk-session-1"
                    state["sessions"][sid] = {
                        "id": sid,
                        "last_update_time": time.time(),
                        "state": {},
                        "events": [],
                    }
                    out = {"output": {"id": sid}}
                elif method == "async_list_sessions":
                    out = {"output": {"sessions": list(state["sessions"].values())}}
                elif method == "async_get_session":
                    sid = inp.get("session_id", "")
                    out = {"output": state["sessions"].get(sid, {"id": sid, "state": {}, "events": []})}
                else:
                    out = {"output": {}}
                payload = json.dumps(out).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(payload)))
                self.end_headers()
                self.wfile.write(payload)
                return

            if self.path == "/api/stream_reasoning_engine":
                state["stream_requests"].append(body)
                sid = inp.get("session_id", "local-adk-session-1")
                model = (inp.get("run_config") or {}).get("custom_metadata", {}).get("model", "gemini-4-neon")
                game_payload = {
                    "title": "Faulty Sandbox Game",
                    "description": "Triggers a runtime script error inside the iframe.",
                    "controls": "None",
                    "html_code": game_html,
                    "version": "0.9.7",
                    "deployment": "local-adk",
                    "model": model,
                }
                ev1 = {
                    "id": "ev-state",
                    "author": "sgb7000",
                    "content": {
                        "role": "user",
                        "parts": [
                            {
                                "function_response": {
                                    "id": "call-1",
                                    "name": "publish_game",
                                    "response": {"status": "published", "title": game_payload["title"]},
                                }
                            }
                        ],
                    },
                    "actions": {"state_delta": {"current_game": game_payload}},
                }
                ev2 = {
                    "id": "ev-text",
                    "author": "sgb7000",
                    "content": {"role": "model", "parts": [{"text": "Published Faulty Sandbox Game."}]},
                }
                if sid in state["sessions"]:
                    state["sessions"][sid]["state"]["current_game"] = game_payload
                    state["sessions"][sid]["events"].extend([ev1, ev2])
                sse = f"data: {json.dumps(ev1)}\n\ndata: {json.dumps(ev2)}\n\n".encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.send_header("Content-Length", str(len(sse)))
                self.end_headers()
                self.wfile.write(sse)
                return

            self.send_response(404)
            self.end_headers()

    server = ThreadingHTTPServer(("127.0.0.1", port), _Handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        yield f"http://127.0.0.1:{port}", state
    finally:
        server.shutdown()
        server.server_close()


async def test_core_local_adk_url_and_iframe_runtime_error_banner() -> None:
    """Verify LOCAL_ADK_URL mode and GameStage's sandboxed iframe runtime error banner."""
    faulty_html = (
        "<!DOCTYPE html><html><head><title>Faulty</title></head><body>"
        "<button id='btn'>Start</button>"
        "<script>throw new Error('Simulated sandbox failure');</script>"
        "</body></html>"
    )
    with _local_adk_mock_server(faulty_html) as (local_adk_url, server_state):
        with start_core_frontend_server(
            {"MOCK_MODE": "false", "LOCAL_ADK_URL": local_adk_url}
        ) as frontend_url:
            async with async_playwright() as p:
                browser = await p.chromium.launch(headless=True)
                context = await browser.new_context(viewport={"width": 1280, "height": 800})
                page = await context.new_page()
                try:
                    await page.goto(frontend_url, wait_until="domcontentloaded", timeout=30_000)
                    chat_input = page.get_by_test_id("chat-input")
                    await chat_input.fill("Build a faulty test game")
                    await chat_input.press("Enter")

                    await page.get_by_test_id("game-iframe").wait_for(
                        state="visible", timeout=20_000
                    )
                    banner = page.get_by_test_id("iframe-error-banner")
                    await banner.wait_for(state="visible", timeout=10_000)
                    banner_text = await banner.inner_text()
                    assert "Simulated sandbox failure" in banner_text

                    # Dismiss button clears the runtime error banner.
                    await page.get_by_role("button", name="Dismiss game error").click()
                    await banner.wait_for(state="hidden", timeout=5_000)

                    # Downloaded HTML stays clean (no injected guard script).
                    async with page.expect_download() as dl_info:
                        await page.get_by_test_id("download-game-button").click()
                    dl_path = await (await dl_info.value).path()
                    assert dl_path is not None
                    downloaded = Path(dl_path).read_text(encoding="utf-8")
                    assert downloaded == faulty_html
                finally:
                    await context.close()
                    await browser.close()

    assert server_state["stream_requests"], "Expected Core frontend to call LOCAL_ADK_URL"
    req_input = server_state["stream_requests"][0]["input"]
    assert req_input["run_config"]["custom_metadata"]["model"] == "gemini-4-neon"

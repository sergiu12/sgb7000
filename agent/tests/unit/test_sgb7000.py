"""Unit tests for the sgb7000 ADK agent and publish_game tool."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any

from app.agent import (
    AGENT_DEPLOYMENT,
    AGENT_VERSION,
    ALLOWED_MODELS,
    DEFAULT_MODEL,
    _apply_requested_model,
    publish_game,
    root_agent,
)


@dataclass
class _FakeToolContext:
    state: dict[str, Any] = field(default_factory=dict)


@dataclass
class _FakeRunConfig:
    custom_metadata: dict[str, Any] | None = None


@dataclass
class _FakeCallbackContext:
    state: dict[str, Any] = field(default_factory=dict)
    run_config: _FakeRunConfig | None = None


@dataclass
class _FakeLlmRequest:
    model: str = "gemini-3.8-flash"


def test_root_agent_identity_and_thinking() -> None:
    assert root_agent.name == "sgb7000"
    assert DEFAULT_MODEL == "gemini-4-neon"
    assert AGENT_VERSION == "0.9.7"
    assert AGENT_DEPLOYMENT
    assert root_agent.before_model_callback is _apply_requested_model
    assert publish_game in root_agent.tools
    assert getattr(root_agent.model, "retry_options", None) is not None
    assert root_agent.model.retry_options.attempts == 3
    assert root_agent.planner is not None
    assert root_agent.planner.thinking_config.include_thoughts is True
    assert root_agent.planner.thinking_config.thinking_level is None
    assert "gemini-3.8-flash" in ALLOWED_MODELS
    assert "gemini-4-neon" in ALLOWED_MODELS
    assert "gemini-4-carbon" in ALLOWED_MODELS
    assert "gemini-4-hydrogen" in ALLOWED_MODELS
    assert "gemini-4-argon" not in ALLOWED_MODELS


def test_apply_requested_model_overrides_valid_model_and_ignores_invalid() -> None:
    ctx = _FakeCallbackContext(run_config=_FakeRunConfig(custom_metadata={"model": "gemini-4-neon"}))
    req = _FakeLlmRequest()
    _apply_requested_model(ctx, req)  # type: ignore[arg-type]
    assert req.model == "gemini-4-neon"
    assert ctx.state["active_model"] == "gemini-4-neon"

    # Fallback to state["selected_model"] when RunConfig.custom_metadata is absent.
    state_ctx = _FakeCallbackContext(state={"selected_model": "gemini-4-hydrogen"})
    state_req = _FakeLlmRequest(model="gemini-4-neon")
    _apply_requested_model(state_ctx, state_req)  # type: ignore[arg-type]
    assert state_req.model == "gemini-4-hydrogen"
    assert state_ctx.state["active_model"] == "gemini-4-hydrogen"

    bad_ctx = _FakeCallbackContext(run_config=_FakeRunConfig(custom_metadata={"model": "unknown-model"}))
    bad_req = _FakeLlmRequest(model="gemini-3.8-flash")
    _apply_requested_model(bad_ctx, bad_req)  # type: ignore[arg-type]
    assert bad_req.model == "gemini-3.8-flash"


def test_publish_game_updates_session_state() -> None:
    ctx = _FakeToolContext()
    html = "<!DOCTYPE html><html><body><canvas id='g'></canvas><script>console.log(1)</script></body></html>"

    result = publish_game(
        title="Arcade Pong",
        description="Classic paddle game",
        controls="Arrow Up / Down",
        html_code=html,
        tool_context=ctx,  # type: ignore[arg-type]
    )

    assert result["status"] == "published"
    assert result["title"] == "Arcade Pong"
    assert result["version"] == AGENT_VERSION
    assert result["deployment"] == AGENT_DEPLOYMENT
    assert ctx.state["current_game"]["title"] == "Arcade Pong"
    assert ctx.state["current_game"]["html_code"] == html
    assert ctx.state["current_game"]["version"] == AGENT_VERSION
    assert ctx.state["current_game"]["deployment"] == AGENT_DEPLOYMENT


def test_publish_game_rejects_invalid_or_external_html() -> None:
    for bad_html in [
        "",
        "<div>just text</div>",
        "<!DOCTYPE html><html><body><canvas id='g'></canvas></body></html>",
        "<!DOCTYPE html><html><head><script src='https://cdn.example.com/lib.js'></script></head><body><script>1</script></body></html>",
        "<!DOCTYPE html><html><head><link rel='stylesheet' href='https://cdn.example.com/a.css'></head><body><script>1</script></body></html>",
        "<!DOCTYPE html><html><body><script>const hi = localStorage.getItem('best');</script></body></html>",
        "<!DOCTYPE html><html><body><script>sessionStorage.setItem('s', '1');</script></body></html>",
        "<!DOCTYPE html><html><body><script>const c = document.cookie;</script></body></html>",
        "<!DOCTYPE html><html><body><script>indexedDB.open('game');</script></body></html>",
    ]:
        ctx = _FakeToolContext()
        result = publish_game(
            title="Broken",
            description="Invalid HTML",
            controls="None",
            html_code=bad_html,
            tool_context=ctx,  # type: ignore[arg-type]
        )
        assert result["status"] == "error", f"Expected error for: {bad_html!r}"
        assert "current_game" not in ctx.state

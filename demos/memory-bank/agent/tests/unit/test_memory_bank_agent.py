"""Unit tests for the sgb7000 Memory Bank demo agent and services."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any

import pytest
from google.adk.memory.in_memory_memory_service import InMemoryMemoryService
from google.adk.tools.preload_memory_tool import PreloadMemoryTool

from app.agent import (
    _save_memories_callback,
    _should_wait_for_memory_completion,
    _strip_html_from_events,
    root_agent,
)
from app.app_utils import services


@dataclass
class _FakeFunctionCall:
    name: str
    args: dict[str, Any]


@dataclass
class _FakePart:
    text: str | None = None
    function_call: _FakeFunctionCall | None = None


@dataclass
class _FakeContent:
    role: str
    parts: list[_FakePart] = field(default_factory=list)


@dataclass
class _FakeEvent:
    content: _FakeContent


@dataclass
class _FakeSession:
    events: list[Any] = field(default_factory=list)


class _FakeCallbackContext:
    def __init__(self, events: list[Any]) -> None:
        self.session = _FakeSession(events=events)
        self.calls: list[dict[str, Any]] = []

    async def add_events_to_memory(
        self,
        *,
        events: list[Any],
        custom_metadata: dict[str, Any] | None = None,
    ) -> None:
        self.calls.append({"events": events, "custom_metadata": custom_metadata})


def test_memory_bank_tools_and_callback_wired() -> None:
    assert any(isinstance(t, PreloadMemoryTool) for t in root_agent.tools)
    assert root_agent.after_agent_callback is _save_memories_callback


def test_strip_html_from_events_replaces_html_code_without_mutating_original() -> None:
    raw_html = "<!DOCTYPE html><html><body><canvas></canvas><script>alert(1)</script></body></html>"
    event = _FakeEvent(
        content=_FakeContent(
            role="model",
            parts=[
                _FakePart(
                    function_call=_FakeFunctionCall(
                        name="publish_game",
                        args={
                            "title": "Pastel Pong",
                            "description": "Cozy pastel arcade paddle game",
                            "controls": "WASD",
                            "html_code": raw_html,
                        },
                    )
                )
            ],
        )
    )

    cleaned = _strip_html_from_events([event])
    assert len(cleaned) == 1
    cleaned_args = cleaned[0].content.parts[0].function_call.args
    assert cleaned_args["title"] == "Pastel Pong"
    assert cleaned_args["controls"] == "WASD"
    assert "HTML5 game published: Pastel Pong" in cleaned_args["html_code"]
    assert "<script>" not in cleaned_args["html_code"]
    # Original session event must remain untouched.
    assert event.content.parts[0].function_call.args["html_code"] == raw_html


@pytest.mark.asyncio
async def test_save_memories_callback_defaults_async_and_respects_env_var(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.delenv("MEMORY_WAIT_FOR_COMPLETION", raising=False)
    assert _should_wait_for_memory_completion() is False

    ev = _FakeEvent(content=_FakeContent(role="user", parts=[_FakePart(text="I like pastel pixel art")]))
    ctx = _FakeCallbackContext(events=[ev])
    await _save_memories_callback(ctx)  # type: ignore[arg-type]
    assert len(ctx.calls) == 1
    assert ctx.calls[0]["custom_metadata"] is None

    monkeypatch.setenv("MEMORY_WAIT_FOR_COMPLETION", "true")
    assert _should_wait_for_memory_completion() is True
    await _save_memories_callback(ctx)  # type: ignore[arg-type]
    assert len(ctx.calls) == 2
    assert ctx.calls[1]["custom_metadata"] == {"wait_for_completion": True}


def test_get_memory_service_uses_in_memory_locally(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.delenv("MEMORY_SERVICE_URI", raising=False)
    monkeypatch.delenv("GOOGLE_CLOUD_AGENT_ENGINE_ID", raising=False)
    services.get_memory_service.cache_clear()
    try:
        svc = services.get_memory_service()
        assert isinstance(svc, InMemoryMemoryService)
    finally:
        services.get_memory_service.cache_clear()


def test_get_memory_service_uses_vertex_ai_on_agent_runtime(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    from google.adk.memory.vertex_ai_memory_bank_service import (
        VertexAiMemoryBankService,
    )

    monkeypatch.delenv("MEMORY_SERVICE_URI", raising=False)
    monkeypatch.setenv("GOOGLE_CLOUD_PROJECT", "example-gcp-project")
    monkeypatch.setenv("GOOGLE_CLOUD_LOCATION", "global")
    monkeypatch.setenv("GOOGLE_CLOUD_AGENT_ENGINE_LOCATION", "us-central1")
    monkeypatch.setenv("GOOGLE_CLOUD_AGENT_ENGINE_ID", "1234567890")
    services.get_memory_service.cache_clear()
    try:
        svc = services.get_memory_service()
        assert isinstance(svc, VertexAiMemoryBankService)
        assert svc._project == "example-gcp-project"
        assert svc._location == "us-central1"
        assert svc._agent_engine_id == "1234567890"
    finally:
        services.get_memory_service.cache_clear()


def test_get_memory_service_respects_memory_service_uri(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    captured: dict[str, Any] = {}

    def _fake_factory(*, base_dir: str, memory_service_uri: str) -> Any:
        captured["base_dir"] = base_dir
        captured["uri"] = memory_service_uri
        return InMemoryMemoryService()

    monkeypatch.setenv("MEMORY_SERVICE_URI", "sqlite:///memory.db")
    monkeypatch.setattr(services, "create_memory_service_from_options", _fake_factory)
    services.get_memory_service.cache_clear()
    try:
        svc = services.get_memory_service()
        assert isinstance(svc, InMemoryMemoryService)
        assert captured["uri"] == "sqlite:///memory.db"
    finally:
        services.get_memory_service.cache_clear()


def test_memory_service_shared_across_agents_cli_surfaces(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    from pathlib import Path

    from google.adk.cli.service_registry import get_service_registry

    monkeypatch.delenv("MEMORY_SERVICE_URI", raising=False)
    monkeypatch.delenv("GOOGLE_CLOUD_AGENT_ENGINE_ID", raising=False)
    services.get_memory_service.cache_clear()
    try:
        expected = services.get_memory_service()
        resolved = get_service_registry().create_memory_service(
            services.MEMORY_SERVICE_URI
        )
        assert resolved is expected

        app_dir = Path(services.__file__).resolve().parent.parent
        fast_api_src = (app_dir / "fast_api_app.py").read_text(encoding="utf-8")
        assert "memory_service_uri=services.MEMORY_SERVICE_URI" in fast_api_src
        assert "memory_service=services.get_memory_service()" in fast_api_src

        adapter_src = (
            app_dir / "app_utils" / "reasoning_engine_adapter.py"
        ).read_text(encoding="utf-8")
        assert "memory_service_builder" in adapter_src
    finally:
        services.get_memory_service.cache_clear()


@pytest.mark.asyncio
async def test_save_memories_callback_swallows_ingestion_errors() -> None:
    class _FailingCallbackContext:
        session = _FakeSession(
            events=[
                _FakeEvent(
                    content=_FakeContent(
                        role="user", parts=[_FakePart(text="Prefer WASD controls")]
                    )
                )
            ]
        )

        async def add_events_to_memory(self, **kwargs: Any) -> None:
            raise RuntimeError("transient Memory Bank outage")

    # Must not raise or block game delivery.
    await _save_memories_callback(_FailingCallbackContext())  # type: ignore[arg-type]


@pytest.mark.asyncio
async def test_in_memory_cross_session_recall_with_html_stripped() -> None:
    from google.adk.events import Event
    from google.adk.sessions import Session
    from google.genai import types

    svc = InMemoryMemoryService()
    raw_html = "<!DOCTYPE html><html><body><script>const x = 1;</script></body></html>"
    ev_user = Event(
        author="user",
        content=types.Content(
            role="user",
            parts=[
                types.Part(
                    text="I prefer pastel sakura-pink pixel art and WASD controls."
                )
            ],
        ),
    )
    ev_tool = Event(
        author="sgb7000",
        content=types.Content(
            role="model",
            parts=[
                types.Part(
                    function_call=types.FunctionCall(
                        name="publish_game",
                        args={
                            "title": "Sakura Meadow",
                            "controls": "WASD",
                            "html_code": raw_html,
                        },
                    )
                )
            ],
        ),
    )
    cleaned = _strip_html_from_events([ev_user, ev_tool])
    session1 = Session(
        id="session-1",
        app_name="app",
        user_id="player@example.com",
        events=cleaned,
    )
    await svc.add_session_to_memory(session1)

    # Fresh session 2 search for same (app_name, user_id) recalls preferences cleanly.
    res = await svc.search_memory(
        app_name="app",
        user_id="player@example.com",
        query="pastel sakura WASD",
    )
    assert res.memories, "Expected cross-session memory recall for player@example.com"
    combined = " ".join(
        part.text or ""
        for mem in res.memories
        if mem.content and mem.content.parts
        for part in mem.content.parts
    ).lower()
    assert "pastel" in combined and "wasd" in combined
    assert "<script>" not in combined

    # Different user_id must stay isolated.
    other = await svc.search_memory(
        app_name="app",
        user_id="other@example.com",
        query="pastel sakura WASD",
    )
    assert not other.memories

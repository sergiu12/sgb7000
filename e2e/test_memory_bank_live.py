"""Live post-deploy QA for demos/memory-bank/ (cross-session Memory Bank recall).

Exercises two distinct Agent Runtime sessions for the same user_id:
1. Session 1: States explicit game-builder style/control/audio preferences and asks
   sgb7000 to build a first game.
2. Polls/verifies Memory Bank facts via `agentplatform.Client.memory_banks.memories.retrieve`.
3. Session 2 (brand-new session_id): Asks for a different game with zero style hints
   and checks that sgb7000 recalls and applies the stored preferences.
"""

from __future__ import annotations

import argparse
import asyncio
import json
import sys
import time
import uuid
from pathlib import Path

import agentplatform


async def _run_turn(
    adk_app,
    *,
    user_id: str,
    session_id: str,
    message: str,
) -> tuple[str, dict | None]:
    texts: list[str] = []
    published_game: dict | None = None
    async for event in adk_app.async_stream_query(
        user_id=user_id,
        session_id=session_id,
        message=message,
    ):
        content = event.get("content") or {}
        for part in content.get("parts") or []:
            if part.get("text") and not part.get("thought"):
                texts.append(str(part["text"]))
        actions = event.get("actions") or {}
        delta = actions.get("state_delta") or {}
        if isinstance(delta.get("current_game"), dict):
            published_game = delta["current_game"]
    return "\n".join(texts), published_game


async def run_memory_bank_qa(
    resource_name: str,
    *,
    user_id: str,
    wait_timeout_sec: int,
) -> None:
    parts = resource_name.strip().split("/")
    if len(parts) < 6 or parts[0] != "projects" or parts[2] != "locations":
        raise ValueError(f"Invalid ReasoningEngine resource name: {resource_name}")
    project, location = parts[1], parts[3]

    client = agentplatform.Client(project=project, location=location)
    adk_app = client.runtimes.get(name=resource_name)

    print(f"==> [1/3] Session 1 (user_id={user_id}): sharing preferences + building Game 1...")
    s1 = await adk_app.async_create_session(user_id=user_id)
    s1_id = s1["id"]
    s1_text, s1_game = await _run_turn(
        adk_app,
        user_id=user_id,
        session_id=s1_id,
        message=(
            "Remember my personal game studio preferences for all future games: "
            "I always prefer a cozy pastel sakura-pink color palette, WASD keyboard controls, "
            "and gentle chill lo-fi audio. Build me a quick flower-collecting game."
        ),
    )
    assert s1_game and s1_game.get("html_code"), "Session 1 did not publish a playable game."
    print(f"    Session 1 published: {s1_game.get('title')} ({len(s1_game['html_code'])} chars)")

    print(f"==> [2/3] Checking extracted Memory Bank facts (up to {wait_timeout_sec}s)...")
    facts: list[str] = []
    deadline = time.time() + wait_timeout_sec
    while time.time() <= deadline:
        for app_name in ("app", parts[-1]):
            try:
                results = client.memory_banks.memories.retrieve(
                    name=resource_name,
                    scope={"app_name": app_name, "user_id": user_id},
                )
                found = [
                    str(item.memory.fact)
                    for item in results.page
                    if getattr(item, "memory", None) and getattr(item.memory, "fact", None)
                ]
                if found:
                    facts = found
                    print(f"    Retrieved {len(facts)} fact(s) under scope app_name={app_name!r}:")
                    for f in facts:
                        print(f"      - {f}")
                    break
            except Exception as exc:
                print(f"    (retrieve probe app_name={app_name!r} error: {exc})")
        if facts:
            break
        await asyncio.sleep(5)

    assert facts, (
        "No Memory Bank facts were extracted within the timeout window. "
        "Check MEMORY_WAIT_FOR_COMPLETION or Agent Runtime Memory Bank logs."
    )

    print(f"==> [3/3] Session 2 (fresh session_id, zero style hints): testing recall...")
    s2 = await adk_app.async_create_session(user_id=user_id)
    s2_id = s2["id"]
    assert s2_id != s1_id
    s2_text, s2_game = await _run_turn(
        adk_app,
        user_id=user_id,
        session_id=s2_id,
        message="Build me a simple brick breaker game.",
    )
    assert s2_game and s2_game.get("html_code"), "Session 2 did not publish a playable game."
    combined = (
        f"{s2_text}\n{s2_game.get('title', '')}\n"
        f"{s2_game.get('controls', '')}\n{s2_game.get('html_code', '')}"
    ).lower()
    recalled_signals = [
        kw for kw in ("pastel", "sakura", "pink", "wasd", "lo-fi", "lofi", "cozy", "chill")
        if kw in combined
    ]
    print(f"    Session 2 published: {s2_game.get('title')} (recalled signals: {recalled_signals})")
    assert len(recalled_signals) >= 2, (
        f"Expected Session 2 to apply remembered preferences, got signals={recalled_signals}. "
        f"Reply excerpt: {s2_text[:300]}"
    )
    print("✅ Live Memory Bank 2-session recall QA passed!")


def main() -> int:
    parser = argparse.ArgumentParser(description="Live 2-session Memory Bank QA for sgb7000")
    parser.add_argument(
        "--resource-name",
        default="",
        help="Full ReasoningEngine resource name (defaults to demos/memory-bank/agent/deployment_metadata.json)",
    )
    parser.add_argument(
        "--user-id",
        default=f"qa-memory-{uuid.uuid4().hex[:8]}@example.com",
        help="Isolated user_id for the 2-session QA run",
    )
    parser.add_argument(
        "--wait-timeout",
        type=int,
        default=60,
        help="Seconds to poll Memory Bank for extracted facts after Session 1",
    )
    args = parser.parse_args()

    resource_name = args.resource_name.strip()
    if not resource_name:
        meta_path = (
            Path(__file__).resolve().parent.parent
            / "demos"
            / "memory-bank"
            / "agent"
            / "deployment_metadata.json"
        )
        meta = json.loads(meta_path.read_text(encoding="utf-8"))
        resource_name = meta["remote_agent_runtime_id"]

    asyncio.run(
        run_memory_bank_qa(
            resource_name,
            user_id=args.user_id,
            wait_timeout_sec=args.wait_timeout,
        )
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())

"""Playwright E2E tests for Sign In / Sign Out UI, IAP JWT verification, session expiry, and version badge on Core frontend."""

from __future__ import annotations

import json
import os
import subprocess
import threading
import urllib.error
import urllib.request
from collections.abc import Iterator
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

from playwright.async_api import async_playwright
from test_game_builder_e2e import _free_port, start_core_frontend_server

REPO_ROOT = Path(__file__).resolve().parent.parent
QA_DIR = Path(os.getenv("E2E_QA_DIR", str(REPO_ROOT / ".local" / "qa")))
EXPECTED_VERSION = f"v{json.loads((REPO_ROOT / 'frontend' / 'package.json').read_text())['version']}"
TEST_IAP_AUDIENCE = "/projects/123/locations/us-central1/services/sgb7000-frontend"


def _mint_test_iap_key_and_jwt(
    email: str,
    sub: str,
    audience: str,
    *,
    kid: str = "test-iap-key-1",
) -> tuple[dict[str, Any], str]:
    """Generate an ephemeral ES256 JWK + signed IAP JWT using Node's built-in crypto."""
    script = """
const crypto = require("crypto");
const { email, sub, aud, kid } = JSON.parse(process.argv[1]);
const { privateKey, publicKey } = crypto.generateKeyPairSync("ec", { namedCurve: "P-256" });
const pubJwk = publicKey.export({ format: "jwk" });
pubJwk.kid = kid;
pubJwk.alg = "ES256";
pubJwk.use = "sig";
const now = Math.floor(Date.now() / 1000);
const b64u = (obj) => Buffer.from(JSON.stringify(obj)).toString("base64url");
const header = b64u({ alg: "ES256", typ: "JWT", kid });
const payload = b64u({
  iss: "https://cloud.google.com/iap",
  aud,
  iat: now - 5,
  exp: now + 300,
  email,
  sub,
});
const sig = crypto
  .sign("sha256", Buffer.from(`${header}.${payload}`, "ascii"), {
    key: privateKey,
    dsaEncoding: "ieee-p1363",
  })
  .toString("base64url");
console.log(JSON.stringify({ jwks: { keys: [pubJwk] }, jwt: `${header}.${payload}.${sig}` }));
"""
    raw = subprocess.check_output(
        [
            "node",
            "-e",
            script,
            json.dumps({"email": email, "sub": sub, "aud": audience, "kid": kid}),
        ],
        text=True,
    )
    parsed = json.loads(raw)
    return parsed["jwks"], parsed["jwt"]


@contextmanager
def _jwks_server(jwks: dict[str, Any]) -> Iterator[str]:
    port = _free_port()
    body = json.dumps(jwks).encode("utf-8")

    class _Handler(BaseHTTPRequestHandler):
        def log_message(self, format: str, *args: Any) -> None:  # noqa: A002
            return

        def do_GET(self) -> None:  # noqa: N802
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    server = ThreadingHTTPServer(("127.0.0.1", port), _Handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        yield f"http://127.0.0.1:{port}/jwks"
    finally:
        server.shutdown()
        server.server_close()


async def test_iap_signed_in_ui_and_sign_out_navigation() -> None:
    """Verified X-Goog-IAP-JWT-Assertion displays user email, SemVer badge, runs chat, and signs out."""
    jwks, valid_jwt = _mint_test_iap_key_and_jwt(
        email="alice@example.com",
        sub="accounts.google.com:100200300",
        audience=TEST_IAP_AUDIENCE,
    )
    with _jwks_server(jwks) as jwks_url:
        with start_core_frontend_server(
            {
                "MOCK_MODE": "true",
                "AUTH_MODE": "iap",
                "IAP_AUDIENCE": TEST_IAP_AUDIENCE,
                "IAP_JWKS_URL": jwks_url,
            }
        ) as frontend_url:
            async with async_playwright() as p:
                browser = await p.chromium.launch(headless=True)
                video_dir = QA_DIR / "videos"
                video_dir.mkdir(parents=True, exist_ok=True)
                context = await browser.new_context(
                    viewport={"width": 1280, "height": 800},
                    extra_http_headers={
                        "X-Goog-IAP-JWT-Assertion": valid_jwt,
                    },
                    record_video_dir=str(video_dir),
                    record_video_size={"width": 1280, "height": 800},
                )
                page = await context.new_page()
                page_errors: list[str] = []
                page.on("pageerror", lambda exc: page_errors.append(str(exc)))

                try:
                    await page.goto(frontend_url, wait_until="domcontentloaded", timeout=30_000)
                    await page.get_by_test_id("auth-user-email").wait_for(
                        state="visible", timeout=15_000
                    )
                    assert (
                        await page.get_by_test_id("auth-user-email").inner_text()
                        == "alice@example.com"
                    )
                    assert (
                        await page.get_by_test_id("app-version").inner_text()
                        == EXPECTED_VERSION
                    )
                    await page.get_by_test_id("sign-out-button").wait_for(
                        state="visible", timeout=10_000
                    )

                    chat_input = page.get_by_test_id("chat-input")
                    await chat_input.fill("Hello auth test")
                    await chat_input.press("Enter")
                    await page.get_by_text("Hello from sgb7000").wait_for(
                        state="visible", timeout=20_000
                    )

                    screenshot_dir = QA_DIR / "screenshots"
                    screenshot_dir.mkdir(parents=True, exist_ok=True)
                    await page.screenshot(
                        path=str(screenshot_dir / "auth-iap-signed-in.png"),
                        full_page=True,
                    )

                    async with page.expect_navigation(url="**/*gcp-iap-mode=CLEAR_LOGIN_COOKIE*"):
                        await page.get_by_test_id("sign-out-button").click()
                    assert "gcp-iap-mode=CLEAR_LOGIN_COOKIE" in page.url
                    assert not page_errors, f"Uncaught page errors: {page_errors}"
                finally:
                    await context.close()
                    await browser.close()


async def test_iap_mode_fails_closed_on_unsigned_or_forged_headers() -> None:
    """In AUTH_MODE=iap, unsigned X-Goog-Authenticated-User-Email and forged JWTs are rejected on /api/chat and /api/sessions."""
    jwks, wrong_aud_jwt = _mint_test_iap_key_and_jwt(
        email="spoofed@example.com",
        sub="accounts.google.com:999",
        audience="/projects/999/locations/us-central1/services/wrong-service",
    )
    with _jwks_server(jwks) as jwks_url:
        with start_core_frontend_server(
            {
                "MOCK_MODE": "true",
                "AUTH_MODE": "iap",
                "IAP_AUDIENCE": TEST_IAP_AUDIENCE,
                "IAP_JWKS_URL": jwks_url,
            }
        ) as frontend_url:
            for extra_headers in [
                {"X-Goog-Authenticated-User-Email": "accounts.google.com:spoofed@example.com"},
                {"X-Goog-IAP-JWT-Assertion": wrong_aud_jwt},
                {"X-Goog-IAP-JWT-Assertion": "not.a.validjwt"},
            ]:
                req = urllib.request.Request(
                    f"{frontend_url}/api/auth/me", headers=extra_headers
                )
                with urllib.request.urlopen(req, timeout=10) as resp:
                    data = json.loads(resp.read().decode("utf-8"))
                assert data["authenticated"] is False
                assert data["email"] is None

                for path, method, payload in [
                    ("/api/chat", "POST", b'{"message":"hi"}'),
                    ("/api/sessions", "GET", None),
                ]:
                    api_req = urllib.request.Request(
                        f"{frontend_url}{path}",
                        data=payload,
                        headers={
                            **({"Content-Type": "application/json"} if payload else {}),
                            **extra_headers,
                        },
                        method=method,
                    )
                    try:
                        urllib.request.urlopen(api_req, timeout=10)
                        raise AssertionError(f"Expected HTTP 401 for unverified IAP request to {path}")
                    except urllib.error.HTTPError as exc:
                        assert exc.code == 401


async def test_local_dev_sign_in_and_sign_out_roundtrip() -> None:
    """In AUTH_MODE=local, inbound X-Goog-* headers are ignored and cookie sign-in/out works."""
    with start_core_frontend_server({"MOCK_MODE": "true"}) as frontend_url:
        spoof_req = urllib.request.Request(
            f"{frontend_url}/api/auth/me",
            headers={
                "X-Goog-Authenticated-User-Email": "accounts.google.com:spoofed@example.com"
            },
        )
        with urllib.request.urlopen(spoof_req, timeout=10) as resp:
            spoof_data = json.loads(resp.read().decode("utf-8"))
        assert spoof_data["authenticated"] is False
        assert spoof_data["email"] is None
        assert spoof_data["mode"] == "local"

        async with async_playwright() as p:
            browser = await p.chromium.launch(headless=True)
            context = await browser.new_context(viewport={"width": 1280, "height": 800})
            page = await context.new_page()
            try:
                await page.goto(frontend_url, wait_until="domcontentloaded", timeout=30_000)
                await page.get_by_test_id("sign-in-button").wait_for(
                    state="visible", timeout=15_000
                )

                await page.get_by_test_id("sign-in-button").click()
                await page.get_by_test_id("local-signin-email").fill("dev@example.com")
                await page.get_by_test_id("local-signin-submit").click()

                await page.get_by_test_id("auth-user-email").wait_for(
                    state="visible", timeout=10_000
                )
                assert (
                    await page.get_by_test_id("auth-user-email").inner_text()
                    == "dev@example.com"
                )

                await page.reload(wait_until="domcontentloaded")
                await page.get_by_test_id("auth-user-email").wait_for(
                    state="visible", timeout=10_000
                )
                assert (
                    await page.get_by_test_id("auth-user-email").inner_text()
                    == "dev@example.com"
                )

                await page.get_by_test_id("sign-out-button").click()
                await page.get_by_test_id("sign-in-button").wait_for(
                    state="visible", timeout=10_000
                )
            finally:
                await context.close()
                await browser.close()


async def test_iap_session_expiry_renders_reauthenticate_banner() -> None:
    """When /api/auth/me returns 401, the UI renders a non-destructive session-expired banner."""
    with start_core_frontend_server({"MOCK_MODE": "true"}) as frontend_url:
        async with async_playwright() as p:
            browser = await p.chromium.launch(headless=True)
            context = await browser.new_context(viewport={"width": 1280, "height": 800})
            page = await context.new_page()
            page_errors: list[str] = []
            page.on("pageerror", lambda exc: page_errors.append(str(exc)))
            try:
                await page.route(
                    "**/api/auth/me",
                    lambda route: route.fulfill(status=401, body="Unauthorized"),
                )
                await page.goto(frontend_url, wait_until="domcontentloaded", timeout=30_000)
                await page.get_by_test_id("session-expired-banner").wait_for(
                    state="visible", timeout=15_000
                )
                assert not page_errors, f"Uncaught page errors: {page_errors}"
            finally:
                await context.close()
                await browser.close()

# Contributing to `sgb7000`

Thanks for your interest in contributing to **sgb7000 (Simple Game Builder 7000)**!

## Getting Started

1. Fork and clone the repository.
2. Run the Core direct Next.js Game Studio UI locally in mock mode (no Google Cloud project required):
   ```bash
   cd frontend && npm ci && MOCK_MODE=true npm run dev
   ```
   Open `http://localhost:3000`.
3. To preview Demo 1 (`demos/copilotkit-ag-ui/`) locally in mock mode instead:
   ```bash
   # Terminal 1 — mock AG-UI middleware from PyPI
   uvx "ag-ui-geap>=0.5.0" serve --mode mock --port 8080

   # Terminal 2 — CopilotKit v2 frontend
   cd demos/copilotkit-ag-ui/frontend && npm ci && AG_UI_MIDDLEWARE_URL=http://127.0.0.1:8080/agent npm run dev
   ```

## Running Tests

Before opening a pull request, verify all offline CI checks pass locally:

- **Core agent unit tests (`agent/tests/unit/test_sgb7000.py`)**:
  ```bash
  cd agent && uv sync --dev --frozen && .venv/bin/pytest tests/unit/ -v
  ```
- **Memory Bank demo agent unit tests (`demos/memory-bank/agent/tests/unit/`)**:
  ```bash
  cd demos/memory-bank/agent && uv sync --dev --frozen && .venv/bin/pytest tests/unit/ -v
  ```
- **Core & CopilotKit frontend lint + production builds**:
  ```bash
  (cd frontend && npm ci && npm run lint && npm run build)
  (cd demos/copilotkit-ag-ui/frontend && npm ci && npm run lint && npm run build)
  ```
- **Playwright E2E, IAP ES256 auth, and header-stripping / error-banner tests** (run after building both frontends above):
  ```bash
  cd e2e && uv sync --frozen && .venv/bin/playwright install chromium && .venv/bin/pytest \
    test_game_builder_e2e.py test_auth_ui.py test_iap_and_error_resilience.py -v
  ```

## Guidelines

- Keep the repository focused and readable: prefer concise, idiomatic Python/TypeScript and Bash + `gcloud` scripts.
- Keep versions in lockstep across `README.md`, `CHANGES.md`, `agent/app/agent.py`, `agent/pyproject.toml`, `agent/uv.lock`, `frontend/package.json`, `frontend/package-lock.json`, `demos/copilotkit-ag-ui/frontend/package.json`, `demos/copilotkit-ag-ui/frontend/package-lock.json`, `demos/memory-bank/agent/app/agent.py`, `demos/memory-bank/agent/pyproject.toml`, `demos/memory-bank/agent/uv.lock`, `e2e/pyproject.toml`, and `e2e/uv.lock`.
- Use [Conventional Commits](https://www.conventionalcommits.org/) (`feat:`, `fix:`, `docs:`, `chore:`).
- Never commit `.env` files, credentials, or personal Google Cloud project IDs/numbers.

## Security Issues

Please do **not** open public GitHub issues for security vulnerabilities. Follow the private reporting process in [SECURITY.md](SECURITY.md).

## License

By contributing, you agree that your source-code contributions are licensed under the [Apache License 2.0](LICENSE) and non-code assets (documentation, diagrams) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

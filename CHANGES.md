# Changes

## v0.9.8 (2026-12-31)

- Added a link to the published Medium walkthrough (*"SGB7000: Learn to run your agents on Gemini Platform with a not-so-toy agent"*) in `README.md`.

## v0.9.7 (2026-12-31)

- Polished cold-start documentation across `README.md`, `demos/copilotkit-ag-ui/README.md`, and `demos/memory-bank/README.md`: tightened Step 0 by linking `SECURITY.md`, split Offline CI Checks vs. Post-Deploy Live Cloud QA subheadings, clarified `roles/aiplatform.user` + ADC requirements for `test_memory_bank_live.py` and the Python SDK snippet, added `# Edit .env` prompts before local `google-agents-cli` runs, linked `../../.env.example` in demo deploy prerequisites, and cross-linked `e2e/test_memory_bank_live.py` from `demos/memory-bank/README.md`.

## v0.9.6 (2026-12-31)

- Updated `agent/README.md` and `demos/memory-bank/agent/README.md` to recommend the root/demo deploy scripts as primary, prefix standalone `google-agents-cli deploy` commands with `cd`, align with `--agent-identity` + explicit sizing flags, and remove the deleted `eval/` directory entry from `agent/README.md`.

## v0.9.5 (2026-12-31)

- Moved `Tear Down Demo Resources` in `README.md` to `### 4. Tear Down Demo Resources` after `### 3. Open the Game Studio UI and Play` so the Core quickstart flows linearly `1 → 2 → 3 → 4`.

## v0.9.4 (2026-12-31)

- Replaced readiness-claim wording across docs and deploy scripts with factual least-privilege phrasing.

## v0.9.3 (2026-12-31)

- Fixed `deploy/lib/common.sh` to resolve `AGENT_CPU`, `AGENT_MEMORY`, `AGENT_MIN_INSTANCES`, `AGENT_MAX_INSTANCES`, and `AGENT_CONCURRENCY` lazily inside `deploy_or_reuse_agent()` (after `load_dotenv_preserving_cli`) so `.env` sizing overrides are honored with true `CLI > .env > default` precedence.
- Updated `deploy/setup-prereqs.sh` Step 5 to respect `AGENT_IDENTITY=false` and explicit `RESOURCE_NAME` overrides from `.env` or CLI before pre-creating bare SPIFFE Agent Identity runtimes.

## v0.9.2 (2026-12-31)

- Added compact collapsed `<details>` SVG/YAML source links directly under each of the three architecture diagrams in `README.md` (Core, CopilotKit demo, and Memory Bank demo).

## v0.9.1 (2026-12-31)

- Removed unused scaffolded `agent/tests/eval/` and `demos/memory-bank/agent/tests/eval/` directories (generic template weather/capital datasets and unused `agents-cli eval` docs).

## v0.9.0 (2026-12-31)

- Added idempotent, self-explaining prerequisite script `deploy/setup-prereqs.sh` (`--stack core|copilotkit|memory-bank|all`), invoked automatically by `deploy/deploy-cloud-run.sh`, `demos/memory-bank/deploy.sh`, and `demos/copilotkit-ag-ui/deploy.sh`:
  - Enables only the required Google Cloud APIs for the chosen stack and creates the IAP service identity via the Service Usage REST API (removing the `gcloud beta` component dependency).
  - Creates two 1-permission custom IAM roles (`sgb7000AgentModelInvoker` with `aiplatform.endpoints.predict` and `sgb7000AgentInvoker` with `aiplatform.reasoningEngines.query`), replacing broad `roles/aiplatform.user` (486 permissions).
  - Creates dedicated least-privilege per-stack service accounts (`sgb7000-builder` with `roles/run.builder`, `sgb7000-frontend`, `sgb7000-memory-frontend`, `sgb7000-middleware` with `roles/datastore.user` for Firestore, and zero-project-role `sgb7000-copilotkit`), binding `sgb7000AgentInvoker` per-resource on each target `ReasoningEngine`.
  - Pre-creates bare SPIFFE Agent Identity runtimes (`identityType=AGENT_IDENTITY`) for `sgb7000-core` and `sgb7000-memory`, configures `principal://<effectiveIdentity>` with minimal inference + telemetry roles, and updates in place via `google-agents-cli deploy --agent-identity` with explicit CPU/memory/scaling flags (skipping the CLI's default `roles/aiplatform.user` auto-grant).
  - Auto-provisions the `(default)` Firestore Native database in `REGION` during `--stack copilotkit` when `SESSION_STORE=firestore`, and auto-detects `--build-service-account` support in `ag-ui-geap deploy`.
- Added idempotent, strictly scoped teardown script `deploy/teardown.sh` (`--stack all|core|copilotkit|memory-bank`, `--dry-run`, plus optional `--delete-firestore-sessions`, `--delete-custom-roles`, and `--delete-gcs-sources`) removing `sgb7000-*` Cloud Run services, Agent Runtimes (+ SPIFFE IAM bindings & local metadata), `sgb7000-*` service accounts (+ IAM bindings), and `sgb7000-*` Artifact Registry images.
- Updated `deploy/lib/common.sh` with `CLOUDSDK_CORE_DISABLE_PROMPTS=1` and narrow `NOT_FOUND` checks in `get_cloud_run_image()` / `get_cloud_run_sa()` so disabled APIs or IAM failures fail fast and visibly instead of hanging silently.
- Fixed `e2e/run_managed_agent_qa.py` to prefer active `gcloud` identity tokens when `GOOGLE_APPLICATION_CREDENTIALS` is unset (preventing shared Cloudtop VM metadata SA `403` errors), added a fast-fail `.next` build check in `e2e/test_iap_and_error_resilience.py`, and updated all `e2e` doc commands to `uv sync --frozen`.

## v0.8.13 (2026-12-31)

- Added a direct line-range link to `root_agent` (`agent/app/agent.py#L185-L200`) in the `## The sgb7000 Agent` section of `README.md`.

## v0.8.12 (2026-12-31)

- Updated Google Cloud Console links for Agent Runtime in `README.md` and `demos/memory-bank/README.md` from `https://console.cloud.google.com/agent-platform/` to the verified Gemini Platform **Deployments** page (`https://console.cloud.google.com/agent-platform/runtimes`).

## v0.8.11 (2026-12-31)

- Replaced the static `README.md` hero screenshot (`docs/sgb7000-collecting-flowers-game.png`) with a looping animated GIF (`docs/sgb7000-collecting-flowers-game.gif`) of the Core Game Studio UI prompting `sgb7000` (`gemini-4-neon`) to build *Meadow Bloom*, streaming the live game onto the sandboxed stage, and playing for ~5 seconds collecting wildflowers.

## v0.8.10 (2026-12-31)

- Renamed the agent runtime component eyebrow from `Gemini Platform` to **`Agent Runtime`** across all three per-flow architecture diagrams (`sgb7000-core-architecture`, `sgb7000-copilotkit-architecture`, and `sgb7000-memory-bank-architecture`) and added a **`Gemini Platform`** background boundary layer encompassing `Agent Runtime` in Core and Demo 1, and encompassing both `Agent Runtime` and `Memory Bank` in Demo 2.

## v0.8.9 (2026-12-31)

- Added the `Browser · Game Studio UI` component to both demo flow diagrams (`sgb7000-copilotkit-architecture` and `sgb7000-memory-bank-architecture`), standardized all three per-flow diagrams to compact `168 × 60 px` component cards aligned on a consistent 3-column grid, and wrapped both 4-component demo flows cleanly onto two rows.

## v0.8.8 (2026-12-31)

- Removed premature "zero middleware / zero Firestore" wording from Core descriptions in `README.md` and `sgb7000-core-architecture` so Core stands cleanly on its own before introducing demos.
- Replaced `"In-place Agent Runtime"` jargon in `sgb7000-memory-bank-architecture` with plain-language `"ADK + PreloadMemory"` and `"keeps memories on redeploy"` labels.

## v0.8.7 (2026-12-31)

- Split the combined 3-track deployment diagram (`sgb7000-architecture`) into three independent per-flow Light/Dark SVG diagrams (`sgb7000-core-architecture`, `sgb7000-copilotkit-architecture`, and `sgb7000-memory-bank-architecture`) and removed hardcoded version numbers from diagram footers so changes in one demo never require regenerating unrelated diagrams.

## v0.8.6 (2026-12-31)

- Switched `.github/workflows/ci.yml` to manual-only `workflow_dispatch` triggers (run via GitHub Actions UI or `gh workflow run ci.yml`) and squashed repository history into a single clean initial open-source commit.

## v0.8.5 (2026-12-25)

- Restored RFC 6902 `op: "add"` for `/current_game` in `STATE_DELTA` (matching `ag-ui-geap`'s `translator.py`) alongside valid `role: "reasoning"` and `role: "tool"` AG-UI event schemas in `e2e/test_iap_and_error_resilience.py`.

## v0.8.4 (2026-12-25)

- Fixed AG-UI mock event roles (`role: "reasoning"` on `REASONING_MESSAGE_START`, `role: "tool"` on `TOOL_CALL_RESULT`, `op: "replace"` on `STATE_DELTA`) in `e2e/test_iap_and_error_resilience.py` so the full CopilotKit v2 game-build Playwright test passes cleanly in GitHub Actions CI.

## v0.8.3 (2026-12-25)

- **Expanded pre-open-source test coverage to verify every README capability claim in CI:**
  - **Core & Memory Bank agent unit tests:** Added tests for `state["selected_model"]` fallback and `HttpRetryOptions(attempts=3)` (`test_sgb7000.py`), plus `VertexAiMemoryBankService` selection (`GOOGLE_CLOUD_AGENT_ENGINE_LOCATION` precedence), `MEMORY_SERVICE_URI` override, shared `shared://memory` wiring across all 3 `agents-cli` surfaces, non-blocking ingestion error resilience, and offline cross-session `InMemoryMemoryService` recall with HTML stripping and `user_id` isolation (`test_memory_bank_agent.py`).
  - **Core Playwright E2E (`e2e/test_game_builder_e2e.py`):** Added strict `sandbox="allow-scripts"` assertion, **View Code** / **Play Game** / **Restart** controls, un-instrumented **Download HTML** check, and a new `LOCAL_ADK_URL` + sandboxed iframe runtime error banner (`iframe-error-banner`) E2E test.
  - **CopilotKit Demo Playwright E2E (`e2e/test_iap_and_error_resilience.py`):** Added full AG-UI game-build E2E (`REASONING_*` → `TOOL_CALL_*` → `STATE_DELTA` → `<iframe sandbox="allow-scripts">` + **View Code** / **Restart** / **Download HTML**) and `AUTH_MODE=iap` ES256 JWT verification + fail-closed `401` + `X-Ag-Ui-User-Id` forwarding test.
  - **GitHub Actions CI (`.github/workflows/ci.yml`):** Added an `e2e-playwright` job running the complete Core + Auth + CopilotKit Playwright suite on every push and pull request.

## v0.8.2 (2026-12-24)

- **Pre-public OSS release polish (`oss-stranger-walkthrough` & `oss-release-check`):**
  - Updated `CONTRIBUTING.md` and `SECURITY.md` to reflect the v0.8+ Core 2-service architecture (`frontend/app/api/chat`, `frontend/app/api/sessions/*`, `MOCK_MODE=true`) and clearly separate Demo 1 (`demos/copilotkit-ag-ui/`) and Demo 2 (`demos/memory-bank/`).
  - Updated `agent/README.md` (`sgb7000-core`) and tailored `demos/memory-bank/agent/README.md` (`sgb7000-memory`, `PreloadMemoryTool`, `MEMORY_WAIT_FOR_COMPLETION`, `services.py`).
  - Fixed `e2e/run_managed_agent_qa.py` default `--frontend-service` (`sgb7000-copilotkit-frontend`), aligned live QA commands and credential prerequisites across root `README.md`, `demos/copilotkit-ag-ui/README.md`, and `demos/memory-bank/README.md`, linked `agent/.env.example` and `demos/memory-bank/agent/.env.example`, and added a zero-GCP jump-link to Local Mock Mode.
  - Replaced stale `docs/architecture.png` in `demos/copilotkit-ag-ui/README.md` with Light/Dark vector SVGs (`docs/diagrams/sgb7000-copilotkit-architecture-{light,dark}.svg`), refreshed all diagram YAMLs/SVGs to `v0.8.2`, documented `FORCE_AGENT_DEPLOY`/`FORCE_FRONTEND_DEPLOY` in `.env.example`, and cleaned up scaffold eval dataset READMEs.

## v0.8.1 (2026-12-23)

- **Improved sandboxed `<iframe sandbox="allow-scripts">` game reliability across 3 layers:**
  - Updated `SYSTEM_INSTRUCTION` in both Core `agent/app/agent.py` and `demos/memory-bank/agent/app/agent.py` to instruct Gemini never to access `localStorage`, `sessionStorage`, `document.cookie`, or `indexedDB` inside opaque-origin sandboxed iframes (using in-memory JS state instead).
  - Added a deterministic `_SANDBOX_STORAGE_RE` validation check in `publish_game` (with unit tests in both agents) so any accidental browser-storage call triggers an automatic ADK self-retry before reaching the UI.
  - Added a `withRuntimeErrorGuard` `window.onerror`/`unhandledrejection` `postMessage` bridge in `GameStage` (keeping `sandbox="allow-scripts"` strict and keeping **Download HTML** untouched) so any runtime script exception inside the iframe surfaces a visible dismissible banner instead of silently failing.

## v0.8.0 (2026-12-23)

- **Restructured `sgb7000` into a minimal 2-service Core plus flat `demos/` directory:**
  - **Core (`agent/` + direct Next.js `frontend/` + `deploy/deploy-cloud-run.sh`):** Replaced CopilotKit/AG-UI at root with a minimal direct Next.js Game Studio UI calling Google Cloud Gemini Platform Agent Runtime `:query` and `:streamQuery?alt=sse` directly over ADC (zero middleware, zero Firestore). Added a native **Session Picker + New Session** header (`async_list_sessions`, `async_get_session`, `async_create_session`), collapsible **Raw ADK Event Inspector**, and built-in `MOCK_MODE=true` (plus optional `LOCAL_ADK_URL`). Switched default core agent name to `sgb7000-core` and extracted shared idempotent GCP/IAP helpers into `deploy/lib/common.sh`.
  - **Demo 1 — `demos/copilotkit-ag-ui/`:** Moved the CopilotKit v2 frontend + `ag-ui-geap>=0.5.0` PyPI CLI + Firestore deploy flow into `demos/copilotkit-ag-ui/`, reusing the untouched Core `agent/` and deploying side-by-side (`sgb7000-copilotkit-frontend` + `sgb7000-middleware`).
  - **Demo 2 — `demos/memory-bank/`:** Added a standalone `agents-cli` Memory Bank demo (`sgb7000-memory`, updated in place to preserve built-in Memory Bank facts) wiring `PreloadMemoryTool()`, HTML-filtered `after_agent_callback` (`add_events_to_memory` with `MEMORY_WAIT_FOR_COMPLETION` defaulting to `false`), and shared `get_memory_service()` across all three `agents-cli` serving surfaces (`VertexAiMemoryBankService` on Agent Runtime, `InMemoryMemoryService` locally, optional `MEMORY_SERVICE_URI`). Deploys `sgb7000-memory-frontend` side-by-side reusing Core's built container image when available.
  - **CI, E2E & Diagrams:** Expanded `.github/workflows/ci.yml` across Core + both demos, updated Playwright E2E/auth/IAP tests + added live 2-session Memory Bank recall QA (`e2e/test_memory_bank_live.py`), and added Light/Dark Core topology and Memory Bank ADK-VL SVGs.

## v0.7.1 (2026-12-22)

- Simplified the opening `README.md` introduction for `sgb7000` into three concise sentences focused on what the agent builds, what the demo covers, and how its visual output helps verify end-to-end platform behavior (without mischaracterizing `publish_game` as classic tool use).

## v0.7.0 (2026-12-22)

- Restructured `README.md` into a single unified, streamlined flow: `The sgb7000 Agent` -> `Architecture` -> `Deploy & Try It` (1-command full-stack deploy + collapsible 3-step manual breakdown, Console / `curl` / official `agentplatform` Python SDK verification, and Frontend UI gameplay walkthrough) -> `Local Development` (`Local UI + Deployed Agent`, `Run the Agent Locally`) -> `How publish_game Reaches the UI` -> `Local Mock Mode & Automated Testing` -> `Repository Structure` -> `Documentation References` -> `License`.

## v0.6.10 (2026-12-22)

- Fixed `deploy/deploy-cloud-run.sh` so explicit CLI environment overrides (such as `DEPLOY_AGENT=false RESOURCE_NAME=...`) are preserved instead of being overwritten when loading `.env`, and commented out optional defaults in `.env.example`.
- Added prerequisites (`uv`, Node.js 22+, `gcloud beta`, Workspace/Cloud Identity `ORG_DOMAIN`, Firestore Native DB, IAP service identity) and complete clean-machine setup steps (`npm ci`, `e2e` `uv sync` + `playwright install chromium`, and IAM requirements for `run_managed_agent_qa.py`) across `README.md`, `CONTRIBUTING.md`, `agent/README.md`, and `agent/.env.example`.

## v0.6.9 (2026-12-22)

- Reordered `README.md` and `agent/README.md` to lead with Agent Runtime deployment and the full Cloud Run showcase (`Full Cloud Run Deployment` -> `Local UI + Deployed Agent Runtime` -> `Local Mock Mode`), adding a concise comparison table and tightening section copy.

## v0.6.8 (2026-12-22)

- Moved offline agent unit test details out of the top `Test the Agent Locally` section into `Automated Testing & Post-Deploy QA` at the bottom of `README.md`.

## v0.6.7 (2026-12-22)

- Moved `uvx google-agents-cli create sgb7000 --adk` inline in `README.md` (noting that `agent/` was originally scaffolded with it) so readers do not mistake it for a setup command to run.

## v0.6.6 (2026-12-22)

- Reordered and clarified `README.md` and `agent/README.md` to separate local agent testing (before deployment) from deployed Agent Runtime testing, explicitly documenting credential requirements for offline unit tests (none), local `agents-cli` runs (Google Cloud ADC or `GEMINI_API_KEY` via `agent/.env`), and deployed REST/Console queries (`gcloud` IAM auth).

## v0.6.5 (2026-12-22)

- Updated `agent/app/agent.py` header to a dual-line Apache 2.0 notice (`Copyright 2026 Google LLC` + `Modifications Copyright 2026 sergiu12`) to preserve upstream `google-agents-cli` scaffold attribution alongside custom modifications.

## v0.6.4 (2026-12-22)

- Updated copyright header on custom `agent/app/agent.py` to `sergiu12` while retaining upstream `Google LLC` Apache 2.0 notices on untouched `google-agents-cli` scaffold files.

## v0.6.3 (2026-12-22)

- Removed deprecated `gemini-4-argon` from the allowed model list and UI model selector (keeping `gemini-4-neon` as default alongside `gemini-3.8-flash`, `gemini-4-hydrogen`, and `gemini-4-carbon`), and updated ADK-VL diagrams to reflect the 4-model allowlist.
- Updated `Google Cloud Gemini Platform (fka Gemini Enterprise Agent Platform / GEAP)` naming across `agent/app/agent_engine_app.py`, `frontend/app/layout.tsx`, `e2e/`, and `README.md`.
- Updated Google Cloud documentation links in `README.md` and `e2e/run_in_computer_use.py` to canonical `docs.cloud.google.com` URLs.
- Configured `frontend/Dockerfile` runner stage to execute as non-root user `nextjs` (UID 1001).
- Updated `docs/diagrams/sgb7000-agent-blueprint.yaml` (and re-rendered Light/Dark SVGs) to `v0.6.3` and `SGB7000_DEPLOYMENT`.
- Cleaned up stale references in `e2e/test_iap_and_error_resilience.py` (replaced `.local/learnings.md` with `SECURITY.md`), `CONTRIBUTING.md`, and `agent/README.md` (removed obsolete ADK-VL diagram test mentions).

## v0.6.2 (2026-12-21)

- Initial open-source release of `sgb7000` (Simple Game Builder 7000): Google ADK agent (`agent/`), CopilotKit v2 Next.js frontend (`frontend/`), Cloud Run + IAP deployment script (`deploy/`), ADK-VL diagrams (`docs/`), and Playwright E2E/auth/resilience test suite (`e2e/`).

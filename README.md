# sgb7000 — Simple Game Builder 7000 (v0.9.8)

> [!CAUTION]
> **Disclaimer**
>
> <small>This code is provided "as-is" as a demonstration only to illustrate a potential solution. The code does not constitute a Google product or service of any kind, and Google offers no support, warranties, or liability of any kind with its regard. Whoever chooses to use this code accepts all responsibility related to it, including for its implementation, use, and ongoing maintenance. For the avoidance of doubt, this code is not eligible for the Google Open Source Software Vulnerability Rewards Program.</small>
>
> <small>The views and opinions expressed in this repository are solely my own.</small>

**sgb7000 (Simple Game Builder 7000)** is a minimal Google ADK (`AdkApp`) reference agent that turns a chat prompt into a playable HTML5 web game. The core stack deploys just **two services** — an ADK agent on **Google Cloud Gemini Platform** *(fka Gemini Enterprise Agent Platform / GEAP and Vertex AI)* Agent Runtime and a direct Next.js Game Studio UI on Cloud Run behind Identity-Aware Proxy (IAP). Focused, modular showcases in [`demos/`](demos/) reuse that core to demonstrate additional Gemini Platform capabilities and UI integrations such as CopilotKit + `ag-ui-geap` and Gemini Platform Memory Bank.

**Version:** `0.9.8` · **Walkthrough:** [SGB7000: Learn to run your agents on Gemini Platform with a not-so-toy agent](https://medium.com/@sergiul/sgb7000-learn-to-run-your-agents-on-gemini-platform-with-a-not-so-toy-agent-6f04a5c6d09e) (Medium)

![Animated demo of the sgb7000 Game Studio UI: asking sgb7000 with Gemini 4 Neon to create a cozy flower-collecting game, watching it stream thoughts and publish Meadow Bloom into the sandboxed HTML5 game stage, and playing live across the sunlit meadow collecting wildflowers.](docs/sgb7000-collecting-flowers-game.gif)

<sub>Live loop: asking <code>sgb7000</code> (Gemini 4 Neon) in the Game Studio UI to build a flower-collecting game, watching <em>Meadow Bloom</em> stream onto the sandboxed stage, and playing live.</sub>

## The `sgb7000` Agent

`sgb7000` is a self-contained Python agent built with Google's [Agent Development Kit (ADK)](https://adk.dev/). [The agent](agent/app/agent.py#L185-L200) lives in the [`agent/`](agent/) directory, which was originally scaffolded with `uvx google-agents-cli create sgb7000 --adk` using [`google-agents-cli`](https://adk.dev/deploy/agent-runtime/agents-cli/) (generating a minimal Python ADK agent project ready for [Google Cloud Gemini Platform Agent Runtime](https://docs.cloud.google.com/gemini/platform/build/runtime)).

<a href="docs/diagrams/sgb7000-agent-card-light.svg?raw=1">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/diagrams/sgb7000-agent-card-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="docs/diagrams/sgb7000-agent-card-light.svg">
    <img alt="Concise ADK-VL v1.0 card for sgb7000 showing only differentiating traits: optional per-turn model override entering before_model_callback (_apply_requested_model) with a 4-model allowlist gate, root LlmAgent (gemini-4-neon with HTTP 3x retries and BuiltInPlanner thoughts), notched publish_game FunctionTool with HTML5 validation gate and dashed LLM self-retry loop, and outputs (streamed thoughts, chat reply, and state_delta current_game playable HTML5 game)." src="docs/diagrams/sgb7000-agent-card-light.svg">
  </picture>
</a>

<sub>Click diagram for full-screen vector zoom · <a href="docs/diagrams/sgb7000-agent-card-light.svg?raw=1">Full-screen Light SVG</a> · <a href="docs/diagrams/sgb7000-agent-card-dark.svg?raw=1">Full-screen Dark SVG</a> · <a href="docs/diagrams/sgb7000-agent-card.yaml">YAML spec</a></sub>

<details>
<summary>View detailed sgb7000 blueprint</summary>

The concise card above omits universal ADK runtime plumbing (Cloud Trace, Cloud Logging, default A2A card, `:query`/`:streamQuery`) to highlight what differentiates `sgb7000`. Expand below for the full schematic blueprint.

<a href="docs/diagrams/sgb7000-agent-blueprint-light.svg?raw=1">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/diagrams/sgb7000-agent-blueprint-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="docs/diagrams/sgb7000-agent-blueprint-light.svg">
    <img alt="Detailed agent blueprint of sgb7000 showing full I/O ports, before_model_callback allowlist gate, LlmAgent compartments, publish_game FunctionTool validation, session.state bus registers, and runtime surface." src="docs/diagrams/sgb7000-agent-blueprint-light.svg">
  </picture>
</a>

<sub><a href="docs/diagrams/sgb7000-agent-blueprint-light.svg?raw=1">Detailed Light SVG</a> · <a href="docs/diagrams/sgb7000-agent-blueprint-dark.svg?raw=1">Detailed Dark SVG</a> · <a href="docs/diagrams/sgb7000-agent-blueprint.yaml">Detailed YAML</a></sub>

</details>

Inside [`agent/app/agent.py`](agent/app/agent.py) and [`agent/app/agent_engine_app.py`](agent/app/agent_engine_app.py):
- **`before_model_callback` (`_apply_requested_model`)**: Reads an optional per-turn model override from `RunConfig.custom_metadata["model"]` or `state["selected_model"]`, validates it against `ALLOWED_MODELS` (`gemini-4-neon` default, plus `gemini-3.8-flash`, `gemini-4-hydrogen`, `gemini-4-carbon`), and sets `llm_request.model`.
- **`root_agent` (`sgb7000`)**: Uses `Gemini` ([`gemini-4-neon`](https://docs.cloud.google.com/gemini/platform/models/guides/gemini-4-neon) by default, with `HttpRetryOptions(attempts=3)`), `BuiltInPlanner` (`include_thoughts=True`, using the model's documented default thinking level — `HIGH` on `gemini-4-neon`), and instructions to generate a single-file HTML5 + Vanilla JS game with Web Audio API sound effects.
- **`publish_game` tool**: Validates that the generated document is self-contained HTML5 (`<!DOCTYPE html>` or `<html>`, inline `<script>`, no external `http(s)` `<script>`/`<link>` CDN URLs, and no sandbox-blocked storage APIs like `localStorage`, `sessionStorage`, `document.cookie`, or `indexedDB`) and writes `tool_context.state["current_game"]`, emitting a native ADK `actions.state_delta` event.

## Architecture & Demos

The root stack keeps the baseline minimal — **2 services** — and modular showcases under [`demos/`](demos/) swap either the UI layer or the agent layer without duplicating the whole repository.

<a href="docs/diagrams/sgb7000-core-architecture-light.svg?raw=1">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/diagrams/sgb7000-core-architecture-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="docs/diagrams/sgb7000-core-architecture-light.svg">
    <img alt="Deployment flow diagram for sgb7000 Core: Browser Game Studio UI connects over HTTPS with Cloud Run IAP ES256 JWT to Cloud Run IAP service sgb7000-frontend (Direct Next.js /api/chat), which calls Agent Runtime sgb7000-core (ADK + Native Sessions) inside the Gemini Platform boundary layer over OAuth2 ADC :streamQuery SSE." src="docs/diagrams/sgb7000-core-architecture-light.svg">
  </picture>
</a>
<details><summary><sub>Core diagram sources</sub></summary><sub><a href="docs/diagrams/sgb7000-core-architecture-light.svg?raw=1">Light SVG</a> · <a href="docs/diagrams/sgb7000-core-architecture-dark.svg?raw=1">Dark SVG</a> · <a href="docs/diagrams/sgb7000-core-architecture.yaml">YAML spec</a></sub></details>

<a href="docs/diagrams/sgb7000-copilotkit-architecture-light.svg?raw=1">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/diagrams/sgb7000-copilotkit-architecture-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="docs/diagrams/sgb7000-copilotkit-architecture-light.svg">
    <img alt="Two-row deployment flow diagram for Demo 1 (demos/copilotkit-ag-ui/): Browser Game Studio UI connects over HTTPS with Cloud Run IAP ES256 JWT to Cloud Run IAP CopilotKit UI (sgb7000-copilotkit-frontend), which strips inbound X-Goog-* headers and calls Cloud Run IAM ag-ui-geap middleware (PyPI CLI + Firestore) over OIDC + SSE, streaming from the untouched Core Agent Runtime (sgb7000-core) inside the Gemini Platform boundary layer over OAuth2 ADC :streamQuery." src="docs/diagrams/sgb7000-copilotkit-architecture-light.svg">
  </picture>
</a>
<details><summary><sub>CopilotKit demo diagram sources</sub></summary><sub><a href="docs/diagrams/sgb7000-copilotkit-architecture-light.svg?raw=1">Light SVG</a> · <a href="docs/diagrams/sgb7000-copilotkit-architecture-dark.svg?raw=1">Dark SVG</a> · <a href="docs/diagrams/sgb7000-copilotkit-architecture.yaml">YAML spec</a></sub></details>

<a href="docs/diagrams/sgb7000-memory-bank-architecture-light.svg?raw=1">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/diagrams/sgb7000-memory-bank-architecture-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="docs/diagrams/sgb7000-memory-bank-architecture-light.svg">
    <img alt="Two-row deployment flow diagram for Demo 2 (demos/memory-bank/): Browser Game Studio UI connects over HTTPS with Cloud Run IAP ES256 JWT to Cloud Run IAP Memory Studio UI (sgb7000-memory-frontend, reusing Core's untouched frontend image), which passes verified IAP user_id over OAuth2 ADC into the Gemini Platform boundary layer encompassing both Agent Runtime (sgb7000-memory, ADK + PreloadMemory) and Memory Bank (Long-Term Facts, VertexAiMemoryBankService) connected via HTML-stripped add_events." src="docs/diagrams/sgb7000-memory-bank-architecture-light.svg">
  </picture>
</a>
<details><summary><sub>Memory Bank demo diagram sources</sub></summary><sub><a href="docs/diagrams/sgb7000-memory-bank-architecture-light.svg?raw=1">Light SVG</a> · <a href="docs/diagrams/sgb7000-memory-bank-architecture-dark.svg?raw=1">Dark SVG</a> · <a href="docs/diagrams/sgb7000-memory-bank-architecture.yaml">YAML spec</a></sub></details>

| Stack / Demo | What It Demonstrates | Reuses From Core | Deploy Command |
|---|---|---|---|
| **Core** *(root)* | Direct Next.js → Agent Runtime (`:query` / `:streamQuery?alt=sse`), native managed **Sessions** (Session Picker + New Session), **Raw ADK Event Inspector**, Cloud Run IAP (`sgb7000-frontend`) | — | `./deploy/deploy-cloud-run.sh` |
| **[`demos/copilotkit-ag-ui/`](demos/copilotkit-ag-ui/)** | Connecting the untouched ADK agent to **CopilotKit v2** via the [`ag-ui-geap`](https://pypi.org/project/ag-ui-geap/) PyPI CLI on Cloud Run + Firestore (`sgb7000-copilotkit-frontend`) | Core [`agent/`](agent/) untouched | `./demos/copilotkit-ag-ui/deploy.sh` |
| **[`demos/memory-bank/`](demos/memory-bank/)** | Cross-session long-term recall with **Gemini Platform Memory Bank** (`PreloadMemoryTool`, HTML-filtered `after_agent_callback`, persistent `sgb7000-memory` runtime) (`sgb7000-memory-frontend`) | Core [`frontend/`](frontend/) image untouched | `./demos/memory-bank/deploy.sh` |

## Deploy & Try Core

**Prerequisites:** `uv`, Python 3.11+, Node.js 22+, and `gcloud` authenticated to a Google Cloud project with billing enabled, permissions to enable APIs and create service accounts / custom IAM roles, and a Google Workspace / Cloud Identity `ORG_DOMAIN`. Deploying creates billable Agent Runtime and Cloud Run resources.

> Want to preview the UI locally with zero Google Cloud setup first? Jump to [Local Mock Mode](#local-mock-mode-single-command--zero-cloud-dependencies).

### 1. Deploy Core Agent and Direct Next.js Frontend

Copy [`.env.example`](.env.example) to `.env` (gitignored), set `PROJECT_ID` and `ORG_DOMAIN`, and run [`deploy/deploy-cloud-run.sh`](deploy/deploy-cloud-run.sh):

```bash
cp .env.example .env
# Edit .env with your Google Cloud project ID and org domain
./deploy/deploy-cloud-run.sh
```

The script is idempotent and automatically runs [`deploy/setup-prereqs.sh`](deploy/setup-prereqs.sh) (`--stack core`) before deploying:
0. **Least-Privilege Prerequisites (`setup-prereqs.sh --stack core`)** → idempotently enables required APIs, provisions the IAP service identity via the Service Usage REST API (no `gcloud beta` component needed), creates dedicated `sgb7000-builder` and `sgb7000-frontend` service accounts plus 1-permission custom IAM roles, and pre-creates a bare **SPIFFE Agent Identity** runtime (`sgb7000-core`) without `roles/aiplatform.user` (see [`SECURITY.md`](SECURITY.md) for the exact IAM breakdown).
1. **Agent (`sgb7000-core`)** → updates the pre-configured SPIFFE Agent Runtime in place via `uvx google-agents-cli deploy --agent-identity` (with explicit CPU/memory/scaling flags, skipping the CLI's broad `roles/aiplatform.user` auto-grant) and records the `ReasoningEngine` resource ID in `agent/deployment_metadata.json`.
2. **Frontend (`sgb7000-frontend`)** → builds `frontend/` using `--build-service-account=sgb7000-builder`, deploys to Cloud Run under `--service-account=sgb7000-frontend` with native org-only IAP (`AUTH_MODE=iap` + ES256 JWT verification + `allowedDomainsSettings` preventing Error 53), grants per-resource `sgb7000AgentInvoker` on `sgb7000-core`, and prints the live **Agent Runtime ID** and **Frontend URL**.

Pass `FORCE_REDEPLOY=true` (or `FORCE_AGENT_DEPLOY=true` / `FORCE_FRONTEND_DEPLOY=true`) to force a fresh rebuild, or `SKIP_PREREQS=true` if prerequisites are already provisioned.

### 2. Check the Deployed Agent Directly

Before opening the UI, verify `sgb7000-core` directly on **Gemini Platform Agent Runtime** using Console, `curl`, or Python:

#### In Google Cloud Console
Open **[Agent Runtime Deployments in Google Cloud Console](https://console.cloud.google.com/agent-platform/runtimes)**, select your Google Cloud project and region `us-central1`, and click `sgb7000-core` to chat in the **Playground** tab and inspect managed **Sessions**, **Cloud Trace** spans, **Cloud Logging**, and the **A2A Agent Card**.

<details>
<summary>Verify via <code>curl</code> or Python SDK</summary>

#### From Your Computer (`curl`)
Requires `gcloud` auth (`gcloud auth print-access-token` with `roles/aiplatform.user`):

```bash
TOKEN="$(gcloud auth print-access-token)"
ENGINE="projects/<project-number>/locations/us-central1/reasoningEngines/<engine-id>"

# 1. Create a managed session
SESSION_ID="$(curl -sS -X POST \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  "https://us-central1-aiplatform.googleapis.com/v1/${ENGINE}:query" \
  -d '{"class_method":"async_create_session","input":{"user_id":"test-user"}}' \
  | python3 -c 'import sys, json; print(json.load(sys.stdin)["output"]["id"])')"

# 2. Stream a turn from sgb7000
curl -sS -N -X POST \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  "https://us-central1-aiplatform.googleapis.com/v1/${ENGINE}:streamQuery?alt=sse" \
  -d "{\"class_method\":\"async_stream_query\",\"input\":{\"user_id\":\"test-user\",\"session_id\":\"${SESSION_ID}\",\"message\":\"Build a Neon Pong game\"}}"
```

#### From Your Computer (Python)
Uses the official `google-cloud-agentplatform` SDK (already included in `agent/.venv`) with Application Default Credentials (`gcloud auth application-default login` with `roles/aiplatform.user`):

```bash
cd agent
uv sync --frozen
.venv/bin/python - <<'PY'
import asyncio
import agentplatform

async def main() -> None:
    client = agentplatform.Client(project="your-gcp-project", location="us-central1")
    adk_app = client.runtimes.get(
        name="projects/<project-number>/locations/us-central1/reasoningEngines/<engine-id>"
    )
    session = await adk_app.async_create_session(user_id="test-user")
    async for event in adk_app.async_stream_query(
        user_id="test-user",
        session_id=session["id"],
        message="Build a Neon Pong game",
    ):
        print(event)

asyncio.run(main())
PY
```

</details>

### 3. Open the Game Studio UI and Play

1. Open the **Frontend URL** printed by `./deploy/deploy-cloud-run.sh` in your browser and sign in with an account in your `ORG_DOMAIN` via Cloud Run IAP.
2. Pick a Gemini model (`Gemini 4 Neon` by default) and ask `sgb7000` to build a game — for example:
   - *"Build a Neon Pong game with vanilla JS"*
   - *"Build a cozy flower-collecting game in a sunny meadow"*
3. Expand **Thought process** or toggle **Events** to inspect live native ADK SSE JSON frames, play the game inside the sandboxed stage (press **`M`** to mute/unmute Web Audio SFX, or click **Restart**, **View Code**, or **Download HTML**), and use **New Session** or the **Session Picker** dropdown to switch between managed Agent Runtime sessions.

### 4. Tear Down Demo Resources

Remove all `sgb7000-*` Cloud Run services, Agent Runtimes (`sgb7000-core`, `sgb7000-memory`, plus SPIFFE IAM bindings and local metadata), `sgb7000-*` service accounts (plus their IAM bindings), and `sgb7000-*` Artifact Registry container images idempotently:

```bash
./deploy/teardown.sh              # default: --stack all
./deploy/teardown.sh --stack core # tear down Core only
./deploy/teardown.sh --dry-run    # preview exact actions without deleting
```

Optional flags: `--delete-firestore-sessions` (purges only the `sgb7000_sessions` collection), `--delete-custom-roles` (soft-deletes `sgb7000*` custom roles), and `--delete-gcs-sources` (deletes only `sgb7000-*` source tarballs). Shared project APIs, the IAP service agent, and the Firestore `(default)` database are left untouched.

## Local Development

### Local UI + Deployed Agent

Run `frontend/` locally against your deployed `sgb7000-core` on **Gemini Platform Agent Runtime** (requires ADC via `gcloud auth application-default login` or an attached service account):

```bash
cd frontend
npm ci
AGENT_RESOURCE_NAME="projects/<project-number>/locations/us-central1/reasoningEngines/<engine-id>" \
  npm run dev
```

Open `http://localhost:3000`.

### Local UI + Local ADK Server

Iterate on both `agent/` and `frontend/` locally with zero cloud deploys (**makes live Gemini API calls** — copy [`agent/.env.example`](agent/.env.example) to `agent/.env` and configure Google Cloud ADC or `GEMINI_API_KEY`):

```bash
# Terminal 1 — local ADK FastAPI server (exposes /api/reasoning_engine & /api/stream_reasoning_engine)
cd agent
cp .env.example .env   # configure Google Cloud ADC or GEMINI_API_KEY
uv sync --frozen
.venv/bin/uvicorn app.fast_api_app:app --host 127.0.0.1 --port 8000

# Terminal 2 — direct Next.js UI pointed at the local ADK server
cd frontend
npm ci
LOCAL_ADK_URL=http://127.0.0.1:8000 npm run dev
```

### Run the Agent Alone (CLI / ADK Playground)

Runs locally against live Gemini APIs (copy [`agent/.env.example`](agent/.env.example) to `agent/.env` and configure Google Cloud ADC or `GEMINI_API_KEY`):

```bash
cd agent
cp .env.example .env
# Edit .env with your Google Cloud project (with ADC) or GEMINI_API_KEY
uvx google-agents-cli run "Build a snake game"   # one-shot prompt
uvx google-agents-cli playground                 # local interactive ADK playground
```

## How `publish_game` Reaches the UI (Session State, Not a Bucket)

`publish_game` does **not** upload files to Cloud Storage or write to an external database. It passes the generated game through **ADK session state**:

1. **Tool writes session state**: `publish_game` assigns `{title, description, controls, html_code, version, deployment, model}` to `tool_context.state["current_game"]` in [`agent/app/agent.py`](agent/app/agent.py).
2. **ADK emits `state_delta`**: Gemini Platform Agent Runtime persists `current_game` in the managed ADK session and emits an `actions.state_delta` event in the `:streamQuery?alt=sse` stream.
3. **Next.js renders `<iframe srcDoc>`**: [`frontend/app/api/chat/route.ts`](frontend/app/api/chat/route.ts) streams the native ADK events to [`frontend/app/page.tsx`](frontend/app/page.tsx), which extracts `actions.state_delta.current_game` (and restores `session.state.current_game` when resuming a previous session via [`/api/sessions/[sessionId]`](frontend/app/api/sessions/%5BsessionId%5D/route.ts)) into [`frontend/components/game-stage.tsx`](frontend/components/game-stage.tsx).

## Local Mock Mode & Automated Testing

### Local Mock Mode (Single Command — Zero Cloud Dependencies)

Preview the full Core Game Studio UI (including thoughts, `publish_game` card, playable Neon Pong canvas, Raw ADK Event Inspector, New Session, and Session Picker) without a Google Cloud project:

```bash
cd frontend
npm ci
MOCK_MODE=true npm run dev
```

Open `http://localhost:3000`.

### Automated Tests & Post-Deploy QA

#### Offline CI Checks (No Credentials Required)

- **Core agent unit tests**:
  ```bash
  cd agent && uv sync --dev --frozen && .venv/bin/pytest tests/unit/ -v
  ```
- **Memory Bank demo agent unit tests**:
  ```bash
  cd demos/memory-bank/agent && uv sync --dev --frozen && .venv/bin/pytest tests/unit/ -v
  ```
- **Core frontend lint & production build**:
  ```bash
  cd frontend && npm ci && npm run lint && npm run build
  ```
- **CopilotKit demo lint, build, and `ag-ui-geap` CLI dry-run**:
  ```bash
  cd demos/copilotkit-ag-ui/frontend && npm ci && npm run lint && npm run build
  uvx "ag-ui-geap>=0.5.0" deploy --project your-gcp-project --service sgb7000-middleware \
    --resource-name "projects/123/locations/us-central1/reasoningEngines/456" --dry-run
  ```
- **Playwright E2E, IAP ES256 auth, and header-stripping / error-banner tests** (requires both frontends built above and one-time `cd e2e && uv sync --frozen && .venv/bin/playwright install chromium`; optionally set `E2E_VIDEO_DIR` to record WebM journeys):
  ```bash
  cd e2e && .venv/bin/pytest \
    test_game_builder_e2e.py test_auth_ui.py test_iap_and_error_resilience.py -v
  ```

#### Post-Deploy Live Cloud QA (Cloud Credentials Required)

- **Live Memory Bank 2-session recall QA** (requires `./demos/memory-bank/deploy.sh` and Google Cloud ADC via `gcloud auth application-default login` with `roles/aiplatform.user`):
  ```bash
  cd e2e && uv sync --frozen && .venv/bin/python test_memory_bank_live.py
  ```
- **Live CopilotKit + `ag-ui-geap` Cloud Run QA** (requires `./demos/copilotkit-ag-ui/deploy.sh`, `cd e2e && uv sync --frozen`, and `gcloud` / ADC with `roles/run.invoker` and `roles/logging.viewer`):
  ```bash
  cd e2e && .venv/bin/python run_managed_agent_qa.py \
    --project your-gcp-project \
    --org-domain your-domain.com \
    --frontend-service sgb7000-copilotkit-frontend \
    --frontend-url https://<your-copilotkit-url> \
    --middleware-url https://<your-middleware-url>
  ```

## Repository Structure

```text
sgb7000/
├── agent/                        # Core Google ADK agent project (sgb7000-core)
├── frontend/                     # Minimal direct Next.js Game Studio UI (native Sessions + Raw Events)
├── deploy/
│   ├── setup-prereqs.sh          # Idempotent per-stack APIs, custom IAM roles, SAs & SPIFFE shell
│   ├── deploy-cloud-run.sh       # Core 2-service deploy (Agent Runtime + Cloud Run IAP)
│   ├── teardown.sh               # Idempotent teardown strictly scoped to sgb7000* resources
│   └── lib/common.sh             # Shared idempotent GCP, IAM, Agent Runtime, and IAP helpers
├── demos/
│   ├── copilotkit-ag-ui/         # Demo 1: CopilotKit v2 UI + ag-ui-geap CLI + Firestore (reuses Core agent/)
│   └── memory-bank/              # Demo 2: Memory Bank ADK agent (reuses Core frontend/ image)
├── docs/                         # Screenshots and Light/Dark ADK-VL + topology SVGs
├── e2e/                          # Playwright E2E, IAP auth/resilience tests, & live cloud QA
├── CHANGES.md                    # Version changelog
├── CONTRIBUTING.md               # Contribution and local testing guidelines
├── SECURITY.md                   # Vulnerability reporting and IAP/auth security notes
├── .env.example                  # Template for project-specific deployment variables
└── .github/workflows/ci.yml      # CI for Core agent/frontend + CopilotKit & Memory Bank demos
```

## Documentation References

- **ADK**: [Agent Development Kit (ADK) Docs](https://adk.dev/) · [Deploy to Agent Runtime](https://adk.dev/deploy/agent-runtime/) · [ADK Memory Services](https://adk.dev/sessions/memory/)
- **`agents-cli`**: [Deploy to Agent Runtime with `agents-cli`](https://adk.dev/deploy/agent-runtime/agents-cli/) · [`google-agents-cli` on PyPI](https://pypi.org/project/google-agents-cli/)
- **Google Cloud Gemini Platform**: [Gemini Platform Overview](https://docs.cloud.google.com/gemini/platform/overview) · [Agent Runtime](https://docs.cloud.google.com/gemini/platform/build/runtime) · [Use an ADK Agent](https://docs.cloud.google.com/gemini/platform/scale/runtime/use-an-adk-agent) · [Use Memory Bank with ADK](https://docs.cloud.google.com/gemini/platform/scale/memory-bank/use-with-adk) · [Ingest Events in Memory Bank](https://docs.cloud.google.com/gemini/platform/scale/memory-bank/ingest-events)
- **Cloud Run & Persistence**: [Cloud Run Docs](https://docs.cloud.google.com/run/docs) · [Cloud Run Identity-Aware Proxy (IAP)](https://docs.cloud.google.com/run/docs/securing/identity-aware-proxy-cloud-run) · [Firestore Docs](https://docs.cloud.google.com/firestore/native/docs)

## License

- **Source code** in this repository is licensed under the **Apache License 2.0** — see [LICENSE](LICENSE).
- **Non-code assets** (documentation, diagrams, prose, and screenshots) are licensed under **Creative Commons Attribution 4.0 International (CC BY 4.0)** ([https://creativecommons.org/licenses/by/4.0/](https://creativecommons.org/licenses/by/4.0/)).

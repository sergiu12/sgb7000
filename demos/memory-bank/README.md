# Demo: Cross-Session Memory with Gemini Platform Memory Bank

Extends `sgb7000` with long-term, cross-session user memory using **Google Cloud Gemini Platform** *(fka Gemini Enterprise Agent Platform / GEAP and Vertex AI)* **Memory Bank** (`VertexAiMemoryBankService`), while reusing Core's **untouched** direct Next.js [`frontend/`](../../frontend/) container image.

<a href="../../docs/diagrams/sgb7000-memory-bank-architecture-light.svg?raw=1">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../../docs/diagrams/sgb7000-memory-bank-architecture-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="../../docs/diagrams/sgb7000-memory-bank-architecture-light.svg">
    <img alt="Two-row deployment flow diagram for Demo 2 (demos/memory-bank/): Browser Game Studio UI connects over HTTPS with Cloud Run IAP ES256 JWT to Cloud Run IAP Memory Studio UI (sgb7000-memory-frontend, reusing Core's untouched frontend image), which passes verified IAP user_id over OAuth2 ADC into the Gemini Platform boundary layer encompassing both Agent Runtime (sgb7000-memory, ADK + PreloadMemory) and Memory Bank (Long-Term Facts, VertexAiMemoryBankService) connected via HTML-stripped add_events." src="../../docs/diagrams/sgb7000-memory-bank-architecture-light.svg">
  </picture>
</a>

<sub>Click diagram for full-screen vector zoom · <a href="../../docs/diagrams/sgb7000-memory-bank-architecture-light.svg?raw=1">Light SVG</a> · <a href="../../docs/diagrams/sgb7000-memory-bank-architecture-dark.svg?raw=1">Dark SVG</a> · <a href="../../docs/diagrams/sgb7000-memory-bank-architecture.yaml">YAML spec</a></sub>

<a href="../../docs/diagrams/sgb7000-memory-bank-card-light.svg?raw=1">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../../docs/diagrams/sgb7000-memory-bank-card-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="../../docs/diagrams/sgb7000-memory-bank-card-light.svg">
    <img alt="ADK-VL v1.0 card for sgb7000 Memory Bank demo showing PreloadMemoryTool reading VertexAiMemoryBankService scoped by user_id, before_model_callback allowlist, publish_game FunctionTool with HTML5 validation, and after_agent_callback stripping raw HTML5 code before calling add_events_to_memory." src="../../docs/diagrams/sgb7000-memory-bank-card-light.svg">
  </picture>
</a>

<sub>Click diagram for full-screen vector zoom · <a href="../../docs/diagrams/sgb7000-memory-bank-card-light.svg?raw=1">Light SVG</a> · <a href="../../docs/diagrams/sgb7000-memory-bank-card-dark.svg?raw=1">Dark SVG</a> · <a href="../../docs/diagrams/sgb7000-memory-bank-card.yaml">YAML spec</a></sub>

## What This Demo Adds Over Core `sgb7000`

| Layer | Core `sgb7000` | `demos/memory-bank/` |
|---|---|---|
| **ADK Agent** | [`agent/`](../../agent/) (`sgb7000-core`) | Standalone [`demos/memory-bank/agent/`](agent/) (`sgb7000-memory`, updated in place to preserve built-in Memory Bank facts) |
| **Memory Wiring** | None (short-term Sessions only) | `PreloadMemoryTool()` + HTML-filtered `after_agent_callback` (`add_events_to_memory`) + shared `get_memory_service()` across all 3 `agents-cli` paths (`VertexAiMemoryBankService` on Agent Runtime, `InMemoryMemoryService` locally, optional `MEMORY_SERVICE_URI=sqlite:///memory.db`) |
| **Web UI** | [`frontend/`](../../frontend/) (`sgb7000-frontend`) | **Same untouched Core frontend image** deployed side-by-side as `sgb7000-memory-frontend` (zero memory-specific UI code) |

### Three Practical Details Highlighted in Code
1. **Wiring all 3 `agents-cli` container paths:** `google-agents-cli` containers serve `:query`/`:streamQuery` (`AdkApp`), ADK Web/API (`get_fast_api_app`), and A2A (`Runner`). [`agent/app/app_utils/services.py`](agent/app/app_utils/services.py) constructs `get_memory_service()` once (mirroring `get_session_service()` via `GOOGLE_CLOUD_AGENT_ENGINE_ID` + `GOOGLE_CLOUD_AGENT_ENGINE_LOCATION`) so all three surfaces share the same `VertexAiMemoryBankService`.
2. **Stripping raw HTML5 payloads before ingestion:** `publish_game` passes hundreds of lines of HTML/CSS/JS in `function_call.args["html_code"]`. [`_strip_html_from_events`](agent/app/agent.py) replaces `html_code` with a short stub (`[HTML5 game published: <title>]`) before calling `add_events_to_memory(...)`, keeping memory extraction fast, cheap, and focused on player preferences (visual style, controls, audio, difficulty).
3. **Async `IngestEvents` vs. `MEMORY_WAIT_FOR_COMPLETION`:** Defaults to `false` (non-blocking background `IngestEvents`). Set `MEMORY_WAIT_FOR_COMPLETION=true` when deploying for automated E2E tests or immediate-click live demos.

Compare the exact agent diff against Core anytime:
```bash
diff -u agent/app/agent.py demos/memory-bank/agent/app/agent.py
```

## Deploy

Prerequisites: `gcloud` authenticated to a Google Cloud project with billing enabled and permissions to enable APIs and create service accounts / custom IAM roles, plus root `.env` copied from [`.env.example`](../../.env.example) (`PROJECT_ID`, `ORG_DOMAIN`). Deploying creates billable Agent Runtime and Cloud Run resources.

```bash
# Production-style async IngestEvents (default)
./demos/memory-bank/deploy.sh

# Or wait for Memory Bank generation to complete before each turn returns
# (useful for immediate "New Session" live demos and automated tests)
MEMORY_WAIT_FOR_COMPLETION=true ./demos/memory-bank/deploy.sh
```

The script automatically runs `deploy/setup-prereqs.sh --stack memory-bank` (creating dedicated `sgb7000-memory-frontend` and pre-configuring a bare SPIFFE Agent Identity runtime for `sgb7000-memory` with minimal inference + telemetry roles and native per-agent `roles/aiplatform.agentContextEditor`) and then:
1. Deploys or updates the fixed Agent Runtime `sgb7000-memory` in place (preserving `demos/memory-bank/agent/deployment_metadata.json` so stored memories survive code redeploys).
2. Deploys `sgb7000-memory-frontend` under `--service-account=sgb7000-memory-frontend` with native org-only Cloud Run IAP (reusing `sgb7000-frontend`'s container image if Core is already deployed, or building with `sgb7000-builder`) and grants per-resource `sgb7000AgentInvoker` strictly on `sgb7000-memory`.

Tear down Demo 2 resources anytime without affecting Core:
```bash
./deploy/teardown.sh --stack memory-bank
```

## Try the 2-Session Recall Test

1. Open the **`sgb7000-memory-frontend`** URL printed by `./demos/memory-bank/deploy.sh` and sign in via Cloud Run IAP (your verified email becomes the Memory Bank `user_id`).
2. **Session 1:** Tell `sgb7000` your preferences and build a first game — e.g.:
   > *"I love cozy pastel pixel-art games with WASD controls and chill lo-fi audio. Build me a flower-collecting game."*
3. Click **New Session** in the header (starts a brand-new, empty ADK session).
4. **Session 2:** Ask for a totally different game **without repeating any preferences**:
   > *"Build me a brick breaker game."*
5. Watch `sgb7000` automatically apply your remembered pastel pixel-art style, WASD controls, and chill audio from Memory Bank!

To run this 2-session recall check automatically via Python (requires Google Cloud ADC via `gcloud auth application-default login` with `roles/aiplatform.user`):
```bash
cd e2e && uv sync --frozen && .venv/bin/python test_memory_bank_live.py
```

## Inspect Stored Memories (Python SDK or Console)

Inspect the facts extracted by Gemini Platform Memory Bank directly (requires Google Cloud ADC with `roles/aiplatform.user`; replace `you@your-domain.com` with the email used in Session 1):

```bash
cd demos/memory-bank/agent
uv sync --frozen
.venv/bin/python - <<'PY'
import json
import agentplatform

meta = json.load(open("deployment_metadata.json"))
engine_name = meta["remote_agent_runtime_id"]
parts = engine_name.split("/")
project, location = parts[1], parts[3]

client = agentplatform.Client(project=project, location=location)
results = client.memory_banks.memories.retrieve(
    name=engine_name,
    scope={"app_name": "app", "user_id": "you@your-domain.com"},
)
for item in results.page:
    print("*", item.memory.fact)
PY
```

You can also view and configure Memory Bank extraction settings under **Deployments → `sgb7000-memory` → Memory bank** in [Google Cloud Console](https://console.cloud.google.com/agent-platform/runtimes).

## Local Development & Unit Tests

### Offline Unit Tests (No Credentials Required)

Runs locally against stubs and `InMemoryMemoryService` with zero cloud or Gemini API calls:

```bash
cd demos/memory-bank/agent
uv sync --dev --frozen
.venv/bin/pytest tests/unit/ -v
```

### Local Live Playground (Gemini Model Credentials Required)

When run locally without `GOOGLE_CLOUD_AGENT_ENGINE_ID`, [`services.py`](agent/app/app_utils/services.py) uses ADK's local **`InMemoryMemoryService`** (or pass `MEMORY_SERVICE_URI=sqlite:///memory.db` for local SQLite persistence). Copy [`demos/memory-bank/agent/.env.example`](agent/.env.example) to `demos/memory-bank/agent/.env` and configure Google Cloud ADC or `GEMINI_API_KEY`:

```bash
cd demos/memory-bank/agent
cp .env.example .env
# Edit .env with your Google Cloud project (with ADC) or GEMINI_API_KEY
uvx google-agents-cli playground
```

## Documentation References

- [Use Memory Bank with ADK](https://docs.cloud.google.com/gemini/platform/scale/memory-bank/use-with-adk)
- [Memory Bank ADK Quickstart](https://docs.cloud.google.com/gemini/platform/scale/memory-bank/adk-quickstart)
- [Ingest Events in Memory Bank](https://docs.cloud.google.com/gemini/platform/scale/memory-bank/ingest-events)
- [ADK Memory Services](https://adk.dev/sessions/memory/)

# `sgb7000` Agent Package

Python [Google ADK](https://adk.dev/) agent project for **Simple Game Builder 7000 (`sgb7000`)**, scaffolded with `uvx google-agents-cli create sgb7000 --adk`.

## Structure

```text
agent/
├── app/
│   ├── agent.py                  # Root LlmAgent, before_model_callback, and publish_game tool
│   ├── agent_engine_app.py       # AdkApp entrypoint deployed to Gemini Platform Agent Runtime
│   ├── fast_api_app.py           # Optional FastAPI server (agents-cli scaffold, not on main deploy path)
│   └── app_utils/
│       ├── reasoning_engine_adapter.py  # Agent Runtime / AdkApp adapter
│       ├── services.py           # Session & artifact service wiring
│       └── a2a.py                # Optional A2A card helper (not on main deploy path)
├── tests/
│   ├── unit/                     # Unit tests for sgb7000 (test_sgb7000.py)
│   └── integration/              # Integration tests
├── Dockerfile                    # Optional container build for local/custom FastAPI serving
├── agents-cli-manifest.yaml      # agents-cli deployment metadata
└── pyproject.toml                # Package dependencies and tool configuration
```

> **Note on optional scaffold files:** The primary deployment path uses `agents-cli deploy --deployment-target agent_runtime` with `app/agent_engine_app.py`. `Dockerfile`, `app/fast_api_app.py`, and `app/app_utils/a2a.py` are retained from the `agents-cli` scaffold for optional local container serving and A2A interoperability.

## Deploying to Gemini Platform Agent Runtime

The primary deploy path runs [`../deploy/deploy-cloud-run.sh`](../deploy/deploy-cloud-run.sh) from the repository root (which runs [`../deploy/setup-prereqs.sh`](../deploy/setup-prereqs.sh) `--stack core` to enable APIs, pre-configure a least-privilege SPIFFE Agent Identity runtime without `roles/aiplatform.user`, and deploy both `sgb7000-core` and the Cloud Run IAP UI).

To deploy just the agent standalone (requires `gcloud` auth, a Google Cloud project with `aiplatform.googleapis.com` enabled, and optionally `./deploy/setup-prereqs.sh --stack core` first for least-privilege SPIFFE IAM):

```bash
cd agent
uvx google-agents-cli deploy \
  --project your-gcp-project \
  --region us-central1 \
  --deployment-target agent_runtime \
  --service-name sgb7000-core \
  --env-vars "SGB7000_DEPLOYMENT=sgb7000-core" \
  --agent-identity \
  --cpu 1 --memory 4Gi --min-instances 0 --max-instances 10 --concurrency 8 \
  --no-confirm-project
```

## Local Development & Testing (Optional)

### Local Live Runs (Gemini Model Credentials Required)

Copy [`.env.example`](.env.example) to `.env` (gitignored) and authenticate with either Google Cloud ADC (default: `GOOGLE_GENAI_USE_ENTERPRISE=true`, `GOOGLE_CLOUD_PROJECT`, `GOOGLE_CLOUD_LOCATION=global`) or a Google AI Studio `GEMINI_API_KEY`:

```bash
cp .env.example .env
# Edit .env with your Google Cloud project (with ADC) or GEMINI_API_KEY

uvx google-agents-cli run "Build a snake game"   # one-shot prompt
uvx google-agents-cli playground                 # local interactive UI
```

### Offline Unit Tests (No Credentials Required)

Validates `publish_game` and model-allowlist behavior locally using fake stubs (no network or Gemini API calls):

```bash
uv sync --dev --frozen
.venv/bin/pytest tests/unit/ -v
```

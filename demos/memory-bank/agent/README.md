# `sgb7000` Memory Bank Agent Package

Standalone Python [Google ADK](https://adk.dev/) agent project for the **Gemini Platform Memory Bank** demo (`demos/memory-bank/`). See the demo walkthrough in [`../README.md`](../README.md) or the root repository overview in [`../../../README.md`](../../../README.md).

## What Differs From Core [`agent/`](../../../agent/)

- **`app/agent.py`**: Adds `PreloadMemoryTool()` on the read path and an `after_agent_callback` (`_save_memories_callback`) that strips bulky `publish_game` HTML5 payloads before calling `add_events_to_memory(...)` (controlled by `MEMORY_WAIT_FOR_COMPLETION`, defaulting to `false`).
- **`app/app_utils/services.py`**: Registers a process-wide `get_memory_service()` (`shared://memory`) shared across `AdkApp`, `fast_api_app.py`, and A2A `Runner` — using `VertexAiMemoryBankService` on Agent Runtime, `InMemoryMemoryService` locally, or `MEMORY_SERVICE_URI` when explicitly set.
- **`tests/unit/test_memory_bank_agent.py`**: Offline unit tests verifying HTML stripping, `PreloadMemoryTool` wiring, `MEMORY_WAIT_FOR_COMPLETION` behavior, and local `InMemoryMemoryService` fallback.

## Deploying to Gemini Platform Agent Runtime

The primary deploy path runs `./demos/memory-bank/deploy.sh` from the repository root (which runs [`../../../deploy/setup-prereqs.sh`](../../../deploy/setup-prereqs.sh) `--stack memory-bank` to pre-configure a least-privilege SPIFFE Agent Identity runtime for `sgb7000-memory`, deploy/update the agent in place, and deploy the Cloud Run IAP UI).

To deploy just the agent standalone (requires `gcloud` auth, a Google Cloud project with `aiplatform.googleapis.com` enabled, and optionally `./deploy/setup-prereqs.sh --stack memory-bank` first for least-privilege SPIFFE IAM):

```bash
cd demos/memory-bank/agent
uvx google-agents-cli deploy \
  --project your-gcp-project \
  --region us-central1 \
  --deployment-target agent_runtime \
  --service-name sgb7000-memory \
  --env-vars "SGB7000_DEPLOYMENT=sgb7000-memory,MEMORY_WAIT_FOR_COMPLETION=false" \
  --agent-identity \
  --cpu 1 --memory 4Gi --min-instances 0 --max-instances 10 --concurrency 8 \
  --no-confirm-project
```

## Local Development & Offline Unit Tests

### Offline Unit Tests (No Credentials Required)

```bash
uv sync --dev --frozen
.venv/bin/pytest tests/unit/ -v
```

### Local Live Playground (Gemini Model Credentials Required)

Copy [`.env.example`](.env.example) to `.env` (gitignored) and configure Google Cloud ADC or `GEMINI_API_KEY`. Locally, `services.py` uses `InMemoryMemoryService` (or set `MEMORY_SERVICE_URI=sqlite:///memory.db`):

```bash
cd demos/memory-bank/agent
cp .env.example .env
# Edit .env with your Google Cloud project (with ADC) or GEMINI_API_KEY
uvx google-agents-cli playground
```

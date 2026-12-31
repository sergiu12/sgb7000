# Demo: CopilotKit v2 + `ag-ui-geap` Middleware

Connects the **untouched Core [`agent/`](../../agent/)** deployed on **Google Cloud Gemini Platform** *(fka Gemini Enterprise Agent Platform / GEAP and Vertex AI)* Agent Runtime to a **CopilotKit v2** Game Studio UI via the open-source [`ag-ui-geap`](https://pypi.org/project/ag-ui-geap/) PyPI package.

## What This Demo Adds Over Core `sgb7000`

| Layer | Core `sgb7000` | `demos/copilotkit-ag-ui/` |
|---|---|---|
| **ADK Agent** | [`agent/`](../../agent/) (`sgb7000-core`) | **Reused untouched** (zero lines changed) |
| **Protocol Bridge** | None (direct Next.js → Agent Runtime) | **`ag-ui-geap` CLI (`v0.5.0+`)** on IAM-only Cloud Run (`sgb7000-middleware`) + Firestore session mapping |
| **Web UI** | Simple direct Next.js (`sgb7000-frontend`) | **CopilotKit v2** (`demos/copilotkit-ag-ui/frontend/` → `sgb7000-copilotkit-frontend` with Cloud Run IAP) |

- **Zero local middleware code:** `ag-ui-geap` deploys straight from PyPI (`uvx "ag-ui-geap>=0.5.0" deploy`).
- **IAP header stripping:** [`frontend/app/api/copilotkit/route.ts`](frontend/app/api/copilotkit/route.ts) mints a Cloud Run OIDC ID token for `sgb7000-middleware`, forwards the verified user email in `X-Ag-Ui-User-Id`, and strips inbound `X-Serverless-Authorization` / `X-Goog-*` headers so Cloud Run never rejects downstream requests with `401`.

<a href="../../docs/diagrams/sgb7000-copilotkit-architecture-light.svg?raw=1">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../../docs/diagrams/sgb7000-copilotkit-architecture-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset="../../docs/diagrams/sgb7000-copilotkit-architecture-light.svg">
    <img alt="Two-row deployment flow diagram for Demo 1 (demos/copilotkit-ag-ui/): Browser Game Studio UI connects over HTTPS with Cloud Run IAP ES256 JWT to Cloud Run IAP CopilotKit UI (sgb7000-copilotkit-frontend), which strips inbound X-Goog-* headers and calls Cloud Run IAM ag-ui-geap middleware (PyPI CLI + Firestore) over OIDC + SSE, streaming from the untouched Core Agent Runtime (sgb7000-core) inside the Gemini Platform boundary layer over OAuth2 ADC :streamQuery." src="../../docs/diagrams/sgb7000-copilotkit-architecture-light.svg">
  </picture>
</a>

<sub>Click diagram for full-screen vector zoom · <a href="../../docs/diagrams/sgb7000-copilotkit-architecture-light.svg?raw=1">Light SVG</a> · <a href="../../docs/diagrams/sgb7000-copilotkit-architecture-dark.svg?raw=1">Dark SVG</a> · <a href="../../docs/diagrams/sgb7000-copilotkit-architecture.yaml">YAML spec</a></sub>

## Deploy

Prerequisites: `gcloud` authenticated to a Google Cloud project with billing enabled and permissions to enable APIs and create service accounts / custom IAM roles, plus root `.env` copied from [`.env.example`](../../.env.example) (`PROJECT_ID`, `ORG_DOMAIN`). Deploying creates billable Agent Runtime, Cloud Run, and Firestore resources.

```bash
./demos/copilotkit-ag-ui/deploy.sh
```

The script automatically runs `deploy/setup-prereqs.sh --stack copilotkit` and then:
1. Enables required APIs (including `firestore.googleapis.com` when `SESSION_STORE=firestore`), creates the `(default)` **Firestore Native** database in `REGION` if missing, and creates dedicated least-privilege service accounts (`sgb7000-builder`, `sgb7000-middleware` with `roles/datastore.user`, and zero-project-role `sgb7000-copilotkit`).
2. Checks if Core `sgb7000-core` is already deployed (`agent/deployment_metadata.json` or Agent Runtime lookup) and **reuses it without redeploying** (or deploys it once into a pre-configured least-privilege SPIFFE Agent Identity runtime if missing).
3. Deploys `sgb7000-middleware` via `uvx "ag-ui-geap>=0.5.0" deploy` under `--service-account=sgb7000-middleware` and grants per-resource `sgb7000AgentInvoker` (`aiplatform.reasoningEngines.query`) on `sgb7000-core`.
4. Builds `sgb7000-copilotkit-frontend` using `sgb7000-builder` and deploys it under `sgb7000-copilotkit` with native org-only IAP and service-level `roles/run.invoker` to `sgb7000-middleware`.

Tear down Demo 1 resources anytime without removing Core:
```bash
./deploy/teardown.sh --stack copilotkit
```

## Local Development & Mock Mode

### Local Mock Mode (Zero Cloud Dependencies)
```bash
# Terminal 1 — mock AG-UI middleware from PyPI
uvx "ag-ui-geap>=0.5.0" serve --mode mock --port 8080

# Terminal 2 — CopilotKit v2 frontend
cd demos/copilotkit-ag-ui/frontend
npm ci
AG_UI_MIDDLEWARE_URL=http://127.0.0.1:8080/agent npm run dev
```

Open `http://localhost:3000`.

### Local UI + Deployed Core Agent

Requires local Google Cloud ADC (`gcloud auth application-default login` with `roles/aiplatform.user`) and a deployed `sgb7000-core` `ReasoningEngine`. Open `http://localhost:3000` once both terminals are running:

```bash
# Terminal 1 — point ag-ui-geap at your deployed ReasoningEngine
uvx "ag-ui-geap>=0.5.0" serve \
  --mode geap \
  --resource-name "projects/<project-number>/locations/us-central1/reasoningEngines/<engine-id>" \
  --port 8080

# Terminal 2 — CopilotKit v2 frontend
cd demos/copilotkit-ag-ui/frontend
npm ci
AG_UI_MIDDLEWARE_URL=http://127.0.0.1:8080/agent npm run dev
```

## Verify

- **Offline lint & build:** `cd demos/copilotkit-ag-ui/frontend && npm ci && npm run lint && npm run build`
- **Offline IAP header-stripping & error-banner Playwright test** (requires building the frontend above and one-time `cd e2e && uv sync --frozen && .venv/bin/playwright install chromium`):
  ```bash
  cd e2e && .venv/bin/pytest test_iap_and_error_resilience.py -v
  ```
- **Post-deploy Cloud Run QA** (requires `cd e2e && uv sync --frozen` plus `gcloud` / ADC with `roles/run.invoker` and `roles/logging.viewer`):
  ```bash
  cd e2e && .venv/bin/python run_managed_agent_qa.py \
    --project <PROJECT_ID> \
    --org-domain <ORG_DOMAIN> \
    --frontend-service sgb7000-copilotkit-frontend \
    --frontend-url <COPILOTKIT_URL> \
    --middleware-url <MIDDLEWARE_URL>
  ```

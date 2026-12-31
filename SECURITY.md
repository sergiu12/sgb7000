# Security Policy

## Reporting a Vulnerability

If you discover a security vulnerability in `sgb7000`, please report it privately rather than opening a public GitHub issue:

- Use **GitHub Private Vulnerability Reporting** under the repository's **Security → Advisories → Report a vulnerability** tab.
- Include a clear description of the issue, reproduction steps, and any suggested mitigation.

Reports are handled on a best-effort basis. Please allow reasonable time for a fix before any public disclosure.

## Important Notice

This repository is provided "as-is" as a demonstration and open-source community project. It is not a Google product or service and is **not** eligible for the Google Open Source Software Vulnerability Rewards Program (VRP).

## Security Design Notes

- **Least-Privilege Identities, SPIFFE Agent Identity & Cloud Run IAM/IAP (Core & Demos)**:
  - **Automated Per-Stack Prerequisites (`deploy/setup-prereqs.sh`)**: Each deploy flow creates only the dedicated service accounts and minimal custom IAM roles it requires — avoiding broad project-wide `roles/aiplatform.user` (486 permissions) on both agents and callers. Two 1-permission custom roles are created (`sgb7000AgentModelInvoker` with `aiplatform.endpoints.predict` and `sgb7000AgentInvoker` with `aiplatform.reasoningEngines.query`), and Cloud Run source builds run under dedicated `sgb7000-builder` (`roles/run.builder`).
  - **Least-Privilege SPIFFE Agent Identity (`sgb7000-core` & `sgb7000-memory`)**: `setup-prereqs.sh` pre-creates each Agent Runtime shell via the `v1beta1` API with `identityType=AGENT_IDENTITY`, grants only `sgb7000AgentModelInvoker` + `serviceUsageConsumer` + logging/trace/monitoring writer roles to `principal://<effectiveIdentity>` (relying on Agent Identity's built-in per-agent `roles/aiplatform.agentContextEditor` for isolated Sessions & Memory Bank), and `google-agents-cli deploy --agent-identity` updates that runtime in place without applying its broad `roles/aiplatform.user` auto-grant.
  - **Core (`deploy/deploy-cloud-run.sh`)**: Deploys `sgb7000-core` on Gemini Platform Agent Runtime and `sgb7000-frontend` on Cloud Run under dedicated `sgb7000-frontend` SA with native org-only IAP (`ORG_DOMAIN` + `allowedDomainsSettings` for both `*.run.app` hostnames) and per-resource `sgb7000AgentInvoker` scoped strictly to `sgb7000-core`.
  - **Demo 1 (`demos/copilotkit-ag-ui/deploy.sh`)**: Deploys `sgb7000-middleware` (`ag-ui-geap`) with `--no-allow-unauthenticated` (IAM-only) under dedicated `sgb7000-middleware` SA (`sgb7000AgentInvoker` on `sgb7000-core` + `roles/datastore.user` when `SESSION_STORE=firestore`) and `sgb7000-copilotkit-frontend` under zero-project-role `sgb7000-copilotkit` SA with native org-only IAP and service-level `roles/run.invoker` on `sgb7000-middleware`.
  - **Demo 2 (`demos/memory-bank/deploy.sh`)**: Deploys `sgb7000-memory` on Agent Runtime and `sgb7000-memory-frontend` (reusing Core's frontend image) under dedicated `sgb7000-memory-frontend` SA with per-resource `sgb7000AgentInvoker` scoped strictly to `sgb7000-memory` and native org-only IAP; Memory Bank scopes facts by `(app_name, user_id)` using the verified IAP email.
- **Cryptographic IAP JWT Verification (`AUTH_MODE=iap`)**:
  - In shared Cloud Run deployments (and by default whenever `K_SERVICE` is set on Cloud Run), `frontend/lib/auth.ts` (and `demos/copilotkit-ag-ui/frontend/lib/auth.ts`) runs in `AUTH_MODE=iap`, which **must only run behind Identity-Aware Proxy (IAP)** with `IAP_AUDIENCE` configured (e.g., `/projects/<PROJECT_NUMBER>/locations/<REGION>/services/<SERVICE_NAME>` for Cloud Run native IAP, or `/projects/<PROJECT_NUMBER>/global/backendServices/<BACKEND_SERVICE_ID>` for Cloud Load Balancer + IAP).
  - `lib/auth.ts` cryptographically verifies the `X-Goog-IAP-JWT-Assertion` ES256 signature against Google's IAP JWKS (`https://www.gstatic.com/iap/verify/public_key-jwk`) and validates `iss`, `aud`, `exp`, and `iat`, extracting user identity (`email` / `sub`) exclusively from the verified JWT payload.
  - Unsigned `X-Goog-Authenticated-User-*` headers are **ignored** in both `iap` and `local` modes. If `IAP_AUDIENCE` is missing or the JWT is missing/invalid in `AUTH_MODE=iap`, the frontend fails closed (`authenticated: false` on `/api/auth/me` and `HTTP 401` on `/api/chat`, `/api/sessions/*`, and `demos/copilotkit-ag-ui`'s `POST /api/copilotkit`).
  - `AUTH_MODE=local` (default off Cloud Run) uses only the local dev cookie and ignores inbound `X-Goog-*` headers. `AUTH_MODE=unsafe-headers` is an explicit opt-in strictly for automated QA or behind a trusted private proxy that performs authentication upstream; it must never be exposed publicly.
- **Header Stripping (Demo 1 — CopilotKit + `ag-ui-geap`)**: `demos/copilotkit-ag-ui/frontend/app/api/copilotkit/route.ts` strips inbound `X-Serverless-Authorization`, `X-Goog-*`, `X-Cloud-*`, `X-Ag-Ui-User-Id`, and `Authorization` headers before forwarding requests to `sgb7000-middleware` with a freshly minted Cloud Run OIDC ID token and the verified `X-Ag-Ui-User-Id`.
- **Sandboxed Game Stage & Storage Guard**: Generated HTML5 games are rendered inside a strict `<iframe sandbox="allow-scripts">` (opaque origin, no `allow-same-origin`). `publish_game` also rejects `localStorage`, `sessionStorage`, `document.cookie`, and `indexedDB` calls so games never crash or attempt origin-bound storage.

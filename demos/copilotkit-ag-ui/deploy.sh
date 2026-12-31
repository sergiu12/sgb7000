#!/usr/bin/env bash
# Deploy Demo 1 (CopilotKit v2 + ag-ui-geap):
#   0. Automatically runs deploy/setup-prereqs.sh --stack copilotkit (APIs,
#      Firestore Native DB when SESSION_STORE=firestore, minimal custom roles,
#      sgb7000-builder + sgb7000-middleware + sgb7000-copilotkit SAs, and
#      least-privilege SPIFFE Agent Runtime prerequisite for sgb7000-core)
#   1. Reuses the already-deployed Core ADK Agent (agent/) untouched (or deploys
#      it once into the pre-configured SPIFFE runtime if not yet deployed)
#   2. Deploys ag-ui-geap middleware from PyPI (IAM-only + dedicated
#      sgb7000-middleware SA + Firestore session store)
#   3. Deploys CopilotKit v2 frontend (demos/copilotkit-ag-ui/frontend) with
#      Cloud Run native IAP + dedicated zero-project-role sgb7000-copilotkit SA
set -euo pipefail

DEMO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${DEMO_DIR}/../.." && pwd)"
# shellcheck source=deploy/lib/common.sh
source "${REPO_ROOT}/deploy/lib/common.sh"

load_dotenv_preserving_cli "${REPO_ROOT}/.env"

PROJECT_ID="${PROJECT_ID:?Set PROJECT_ID to your Google Cloud project ID}"
REGION="${REGION:-us-central1}"
ORG_DOMAIN="${ORG_DOMAIN:?Set ORG_DOMAIN to the domain IAP should allow, for example your-domain.com}"
AGENT_NAME="${AGENT_NAME:-sgb7000-core}"
AGENT_IDENTITY="${AGENT_IDENTITY:-true}"
RESOURCE_NAME="${RESOURCE_NAME:-}"
MIDDLEWARE_SERVICE="${MIDDLEWARE_SERVICE:-sgb7000-middleware}"
FRONTEND_SERVICE="${COPILOTKIT_FRONTEND_SERVICE:-sgb7000-copilotkit-frontend}"
SESSION_STORE="${SESSION_STORE:-firestore}"
SESSION_FIRESTORE_COLLECTION="${SESSION_FIRESTORE_COLLECTION:-sgb7000_sessions}"
SESSION_GCS_BUCKET="${SESSION_GCS_BUCKET:-}"
SESSION_GCS_PREFIX="${SESSION_GCS_PREFIX:-sessions}"
SESSION_REDIS_URL="${SESSION_REDIS_URL:-}"
SESSION_STATELESS_SECRET="${SESSION_STATELESS_SECRET:-}"
SKIP_PREREQS="${SKIP_PREREQS:-false}"
FORCE_REDEPLOY="${FORCE_REDEPLOY:-false}"
FORCE_AGENT_DEPLOY="${FORCE_AGENT_DEPLOY:-false}"
FORCE_FRONTEND_DEPLOY="${FORCE_FRONTEND_DEPLOY:-${FORCE_REDEPLOY}}"
AG_UI_GEAP_SPEC="${AG_UI_GEAP_SPEC:-ag-ui-geap>=0.5.0}"

if [[ "${SKIP_PREREQS}" != "true" ]]; then
  "${REPO_ROOT}/deploy/setup-prereqs.sh" \
    --stack copilotkit \
    --project "${PROJECT_ID}" \
    --region "${REGION}" \
    --session-store "${SESSION_STORE}"
fi

PROJECT_NUMBER="$(resolve_project_number "${PROJECT_ID}")"
BUILDER_SA_RESOURCE="$(sa_resource_for "${PROJECT_ID}" "${SGB7000_BUILDER_SA_ID}")"
MIDDLEWARE_SA_EMAIL="$(sa_email_for "${PROJECT_ID}" "${SGB7000_MIDDLEWARE_SA_ID}")"
COPILOTKIT_SA_EMAIL="$(sa_email_for "${PROJECT_ID}" "${SGB7000_COPILOTKIT_SA_ID}")"

echo ""
echo "==> Deploying Demo 1: CopilotKit v2 + ag-ui-geap"
echo "    Project:        ${PROJECT_ID} (number: ${PROJECT_NUMBER}), Region: ${REGION}"
echo "    Org Domain:     domain:${ORG_DOMAIN}"
echo "    Cloud Build SA: ${BUILDER_SA_RESOURCE}"
echo "    Middleware SA:  ${MIDDLEWARE_SA_EMAIL}"
echo "    CopilotKit SA:  ${COPILOTKIT_SA_EMAIL}"

log_step "[1/4] Checking prerequisite Core ADK Agent (${AGENT_NAME})"
if [[ -n "${RESOURCE_NAME}" ]]; then
  log_info "Using explicit RESOURCE_NAME: ${RESOURCE_NAME}"
else
  RESOURCE_NAME="$(deploy_or_reuse_agent \
    "${REPO_ROOT}/agent" \
    "${PROJECT_ID}" \
    "${REGION}" \
    "${AGENT_NAME}" \
    "SGB7000_DEPLOYMENT=${AGENT_NAME}" \
    "${AGENT_IDENTITY}" \
    "${FORCE_AGENT_DEPLOY}" \
    "false")"
fi
log_ok "Agent Runtime (untouched Core): ${RESOURCE_NAME}"

MW_ARGS=(
  --project "${PROJECT_ID}"
  --region "${REGION}"
  --service "${MIDDLEWARE_SERVICE}"
  --mode geap
  --resource-name "${RESOURCE_NAME}"
  --session-store "${SESSION_STORE}"
  --service-account "${MIDDLEWARE_SA_EMAIL}"
  --invoker-sa "${COPILOTKIT_SA_EMAIL}"
)

# Automatically pass --build-service-account once ag-ui-geap supports it.
if uvx --from "${AG_UI_GEAP_SPEC}" ag-ui-geap deploy --help 2>/dev/null | grep -q -- '--build-service-account'; then
  MW_ARGS+=(--build-service-account "${BUILDER_SA_RESOURCE}")
fi

case "${SESSION_STORE}" in
  firestore)
    MW_ARGS+=(--firestore-project "${PROJECT_ID}" --firestore-collection "${SESSION_FIRESTORE_COLLECTION}")
    ;;
  gcs)
    if [[ -z "${SESSION_GCS_BUCKET}" ]]; then
      echo "ERROR: SESSION_STORE=gcs requires SESSION_GCS_BUCKET to be set." >&2
      exit 1
    fi
    MW_ARGS+=(--gcs-bucket "${SESSION_GCS_BUCKET}" --gcs-prefix "${SESSION_GCS_PREFIX}")
    ;;
  redis)
    if [[ -z "${SESSION_REDIS_URL}" ]]; then
      echo "ERROR: SESSION_STORE=redis requires SESSION_REDIS_URL to be set." >&2
      exit 1
    fi
    MW_ARGS+=(--redis-url "${SESSION_REDIS_URL}")
    ;;
  stateless)
    if [[ -n "${SESSION_STATELESS_SECRET}" ]]; then
      MW_ARGS+=(--stateless-secret "${SESSION_STATELESS_SECRET}")
    fi
    ;;
  memory)
    ;;
  *)
    echo "ERROR: Unsupported SESSION_STORE='${SESSION_STORE}'. Use firestore, gcs, redis, stateless, or memory." >&2
    exit 1
    ;;
esac

log_step "[2/4] Deploying ${MIDDLEWARE_SERVICE} via ag-ui-geap CLI (IAM-only, session_store=${SESSION_STORE})"
run_cmd uvx --from "${AG_UI_GEAP_SPEC}" ag-ui-geap deploy "${MW_ARGS[@]}"
MIDDLEWARE_URL="$(get_cloud_run_url "${PROJECT_ID}" "${REGION}" "${MIDDLEWARE_SERVICE}")"
MIDDLEWARE_SA="$(get_cloud_run_sa "${PROJECT_ID}" "${PROJECT_NUMBER}" "${REGION}" "${MIDDLEWARE_SERVICE}")"
log_ok "Middleware URL: ${MIDDLEWARE_URL}"
log_ok "Middleware SA:  ${MIDDLEWARE_SA}"

log_step "[3/4] Deploying ${FRONTEND_SERVICE} (CopilotKit v2 + Cloud Run native IAP)"
IAP_AUDIENCE="/projects/${PROJECT_NUMBER}/locations/${REGION}/services/${FRONTEND_SERVICE}"
EXISTING_IMAGE="$(get_cloud_run_image "${PROJECT_ID}" "${REGION}" "${FRONTEND_SERVICE}")"

if [[ -n "${EXISTING_IMAGE}" && "${FORCE_FRONTEND_DEPLOY}" != "true" ]]; then
  log_info "${FRONTEND_SERVICE} already exists; updating env vars and service account in place (set FORCE_FRONTEND_DEPLOY=true to rebuild)..."
  run_cmd gcloud run services update "${FRONTEND_SERVICE}" \
    --project="${PROJECT_ID}" \
    --region="${REGION}" \
    --service-account="${COPILOTKIT_SA_EMAIL}" \
    --update-env-vars="AG_UI_MIDDLEWARE_URL=${MIDDLEWARE_URL}/agent,AUTH_MODE=iap,IAP_AUDIENCE=${IAP_AUDIENCE}"
else
  run_cmd gcloud run deploy "${FRONTEND_SERVICE}" \
    --project="${PROJECT_ID}" \
    --region="${REGION}" \
    --source="${DEMO_DIR}/frontend" \
    --service-account="${COPILOTKIT_SA_EMAIL}" \
    --build-service-account="${BUILDER_SA_RESOURCE}" \
    --iap \
    --no-allow-unauthenticated \
    --set-env-vars="AG_UI_MIDDLEWARE_URL=${MIDDLEWARE_URL}/agent,AUTH_MODE=iap,IAP_AUDIENCE=${IAP_AUDIENCE}"
fi

FRONTEND_URL="$(get_cloud_run_url "${PROJECT_ID}" "${REGION}" "${FRONTEND_SERVICE}")"
FRONTEND_SA="$(get_cloud_run_sa "${PROJECT_ID}" "${PROJECT_NUMBER}" "${REGION}" "${FRONTEND_SERVICE}")"
log_ok "Frontend URL: ${FRONTEND_URL}"
log_ok "Frontend SA:  ${FRONTEND_SA}"

log_step "[4/4] Configuring least-privilege Agent Runtime caller IAM, service-to-service OIDC, and IAP org-only access"
grant_agent_runtime_invoker "${PROJECT_ID}" "${MIDDLEWARE_SA}" "${RESOURCE_NAME}"

log_info "Ensuring roles/run.invoker on ${MIDDLEWARE_SERVICE} for ${FRONTEND_SA}..."
log_cmd "gcloud run services add-iam-policy-binding ${MIDDLEWARE_SERVICE} --project=${PROJECT_ID} --region=${REGION} --member=serviceAccount:${FRONTEND_SA} --role=roles/run.invoker"
gcloud run services add-iam-policy-binding "${MIDDLEWARE_SERVICE}" \
  --project="${PROJECT_ID}" \
  --region="${REGION}" \
  --member="serviceAccount:${FRONTEND_SA}" \
  --role="roles/run.invoker" >/dev/null

configure_iap_frontend "${PROJECT_ID}" "${PROJECT_NUMBER}" "${REGION}" "${FRONTEND_SERVICE}" "${ORG_DOMAIN}"

echo ""
echo "✅ CopilotKit + ag-ui-geap demo deployment complete!"
echo "   Agent Runtime (Core, reused): ${RESOURCE_NAME}"
echo "   Middleware (IAM-only):        ${MIDDLEWARE_URL} (SA: ${MIDDLEWARE_SA})"
echo "   CopilotKit UI (IAP org-only): ${FRONTEND_URL} (SA: ${FRONTEND_SA})"

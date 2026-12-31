#!/usr/bin/env bash
# Deploy Demo 2 (Gemini Platform Memory Bank):
#   0. Automatically runs deploy/setup-prereqs.sh --stack memory-bank (APIs,
#      IAP service identity, minimal custom roles, sgb7000-builder +
#      sgb7000-memory-frontend SAs, and least-privilege SPIFFE Agent Identity shell
#      for sgb7000-memory)
#   1. Standalone ADK Agent (demos/memory-bank/agent/) -> Agent Runtime with a
#      FIXED AGENT_NAME (sgb7000-memory) updated in place so memories persist
#      across redeploys.
#   2. Separate Cloud Run UI service (sgb7000-memory-frontend, IAP org-only)
#      reusing Core's already-built frontend container image if present (zero
#      rebuild), or building root frontend/ with sgb7000-builder if Core has
#      not been deployed yet.
set -euo pipefail

DEMO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${DEMO_DIR}/../.." && pwd)"
# shellcheck source=deploy/lib/common.sh
source "${REPO_ROOT}/deploy/lib/common.sh"

load_dotenv_preserving_cli "${REPO_ROOT}/.env"

PROJECT_ID="${PROJECT_ID:?Set PROJECT_ID to your Google Cloud project ID}"
REGION="${REGION:-us-central1}"
ORG_DOMAIN="${ORG_DOMAIN:?Set ORG_DOMAIN to the domain IAP should allow, for example your-domain.com}"
AGENT_NAME="${MEMORY_AGENT_NAME:-sgb7000-memory}"
AGENT_IDENTITY="${AGENT_IDENTITY:-true}"
MEMORY_WAIT_FOR_COMPLETION="${MEMORY_WAIT_FOR_COMPLETION:-false}"
CORE_FRONTEND_SERVICE="${FRONTEND_SERVICE:-sgb7000-frontend}"
MEMORY_FRONTEND_SERVICE="${MEMORY_FRONTEND_SERVICE:-sgb7000-memory-frontend}"
SKIP_PREREQS="${SKIP_PREREQS:-false}"
FORCE_REDEPLOY="${FORCE_REDEPLOY:-false}"
FORCE_AGENT_DEPLOY="${FORCE_AGENT_DEPLOY:-${FORCE_REDEPLOY}}"
FORCE_FRONTEND_DEPLOY="${FORCE_FRONTEND_DEPLOY:-${FORCE_REDEPLOY}}"

if [[ "${SKIP_PREREQS}" != "true" ]]; then
  "${REPO_ROOT}/deploy/setup-prereqs.sh" \
    --stack memory-bank \
    --project "${PROJECT_ID}" \
    --region "${REGION}"
fi

PROJECT_NUMBER="$(resolve_project_number "${PROJECT_ID}")"
BUILDER_SA_RESOURCE="$(sa_resource_for "${PROJECT_ID}" "${SGB7000_BUILDER_SA_ID}")"
MEMORY_FRONTEND_SA_EMAIL="$(sa_email_for "${PROJECT_ID}" "${SGB7000_MEMORY_FRONTEND_SA_ID}")"

echo ""
echo "==> Deploying Demo 2: Gemini Platform Memory Bank"
echo "    Project:                    ${PROJECT_ID} (number: ${PROJECT_NUMBER}), Region: ${REGION}"
echo "    Org Domain:                 domain:${ORG_DOMAIN}"
echo "    Fixed Agent Runtime:        ${AGENT_NAME} (SPIFFE Agent Identity: ${AGENT_IDENTITY})"
echo "    MEMORY_WAIT_FOR_COMPLETION: ${MEMORY_WAIT_FOR_COMPLETION}"
echo "    Memory Frontend SA:         ${MEMORY_FRONTEND_SA_EMAIL}"

log_step "[1/3] Deploying/updating Memory Bank Agent (${AGENT_NAME}) in place"
# Keep deployment_metadata.json intact so built-in Memory Bank facts survive redeploys.
AGENT_ENV_VARS="SGB7000_DEPLOYMENT=${AGENT_NAME},MEMORY_WAIT_FOR_COMPLETION=${MEMORY_WAIT_FOR_COMPLETION}"
RESOURCE_NAME="$(deploy_or_reuse_agent \
  "${DEMO_DIR}/agent" \
  "${PROJECT_ID}" \
  "${REGION}" \
  "${AGENT_NAME}" \
  "${AGENT_ENV_VARS}" \
  "${AGENT_IDENTITY}" \
  "${FORCE_AGENT_DEPLOY}" \
  "true")"
log_ok "Agent Runtime (with built-in Memory Bank): ${RESOURCE_NAME}"

log_step "[2/3] Deploying ${MEMORY_FRONTEND_SERVICE} (reusing Core frontend image if available)"
IAP_AUDIENCE="/projects/${PROJECT_NUMBER}/locations/${REGION}/services/${MEMORY_FRONTEND_SERVICE}"
CORE_IMAGE="$(get_cloud_run_image "${PROJECT_ID}" "${REGION}" "${CORE_FRONTEND_SERVICE}")"
EXISTING_MEM_IMAGE="$(get_cloud_run_image "${PROJECT_ID}" "${REGION}" "${MEMORY_FRONTEND_SERVICE}")"

if [[ -n "${CORE_IMAGE}" && "${FORCE_FRONTEND_DEPLOY}" != "true" ]]; then
  log_info "Reusing Core container image from ${CORE_FRONTEND_SERVICE}: ${CORE_IMAGE}"
  run_cmd gcloud run deploy "${MEMORY_FRONTEND_SERVICE}" \
    --project="${PROJECT_ID}" \
    --region="${REGION}" \
    --image="${CORE_IMAGE}" \
    --service-account="${MEMORY_FRONTEND_SA_EMAIL}" \
    --iap \
    --no-allow-unauthenticated \
    --set-env-vars="AGENT_RESOURCE_NAME=${RESOURCE_NAME},GOOGLE_CLOUD_REGION=${REGION},AUTH_MODE=iap,IAP_AUDIENCE=${IAP_AUDIENCE}"
elif [[ -n "${EXISTING_MEM_IMAGE}" && "${FORCE_FRONTEND_DEPLOY}" != "true" ]]; then
  log_info "Updating ${MEMORY_FRONTEND_SERVICE} env vars and service account in place (set FORCE_FRONTEND_DEPLOY=true to rebuild)..."
  run_cmd gcloud run services update "${MEMORY_FRONTEND_SERVICE}" \
    --project="${PROJECT_ID}" \
    --region="${REGION}" \
    --service-account="${MEMORY_FRONTEND_SA_EMAIL}" \
    --update-env-vars="AGENT_RESOURCE_NAME=${RESOURCE_NAME},GOOGLE_CLOUD_REGION=${REGION},AUTH_MODE=iap,IAP_AUDIENCE=${IAP_AUDIENCE}"
else
  log_info "Building ${MEMORY_FRONTEND_SERVICE} from root frontend/ using ${BUILDER_SA_RESOURCE}..."
  run_cmd gcloud run deploy "${MEMORY_FRONTEND_SERVICE}" \
    --project="${PROJECT_ID}" \
    --region="${REGION}" \
    --source="${REPO_ROOT}/frontend" \
    --service-account="${MEMORY_FRONTEND_SA_EMAIL}" \
    --build-service-account="${BUILDER_SA_RESOURCE}" \
    --iap \
    --no-allow-unauthenticated \
    --set-env-vars="AGENT_RESOURCE_NAME=${RESOURCE_NAME},GOOGLE_CLOUD_REGION=${REGION},AUTH_MODE=iap,IAP_AUDIENCE=${IAP_AUDIENCE}"
fi

FRONTEND_URL="$(get_cloud_run_url "${PROJECT_ID}" "${REGION}" "${MEMORY_FRONTEND_SERVICE}")"
FRONTEND_SA="$(get_cloud_run_sa "${PROJECT_ID}" "${PROJECT_NUMBER}" "${REGION}" "${MEMORY_FRONTEND_SERVICE}")"
log_ok "Memory Bank UI URL: ${FRONTEND_URL}"
log_ok "Frontend SA:        ${FRONTEND_SA}"

log_step "[3/3] Configuring least-privilege Agent Runtime caller IAM and IAP org-only access"
grant_agent_runtime_invoker "${PROJECT_ID}" "${FRONTEND_SA}" "${RESOURCE_NAME}"
configure_iap_frontend "${PROJECT_ID}" "${PROJECT_NUMBER}" "${REGION}" "${MEMORY_FRONTEND_SERVICE}" "${ORG_DOMAIN}"

echo ""
echo "✅ Gemini Platform Memory Bank demo deployment complete!"
echo "   Agent Runtime (${AGENT_NAME}): ${RESOURCE_NAME}"
echo "   Memory Bank UI (IAP org-only): ${FRONTEND_URL}"
echo "   Frontend SA (least privilege): ${FRONTEND_SA}"

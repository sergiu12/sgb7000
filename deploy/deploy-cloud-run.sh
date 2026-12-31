#!/usr/bin/env bash
# Deploy Core sgb7000 (2 services, zero Firestore):
#   0. Automatically runs deploy/setup-prereqs.sh --stack core (APIs, IAP
#      service identity, minimal custom roles, sgb7000-builder + sgb7000-frontend
#      SAs, and least-privilege SPIFFE Agent Identity shell for sgb7000-core)
#   1. ADK Agent (agent/) -> Google Cloud Gemini Platform Agent Runtime (sgb7000-core)
#   2. Direct Next.js Game Studio (frontend/) -> Cloud Run with native org-only IAP
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=deploy/lib/common.sh
source "${REPO_ROOT}/deploy/lib/common.sh"

load_dotenv_preserving_cli "${REPO_ROOT}/.env"

PROJECT_ID="${PROJECT_ID:?Set PROJECT_ID to your Google Cloud project ID}"
REGION="${REGION:-us-central1}"
ORG_DOMAIN="${ORG_DOMAIN:?Set ORG_DOMAIN to the domain IAP should allow, for example your-domain.com}"
AGENT_NAME="${AGENT_NAME:-sgb7000-core}"
AGENT_IDENTITY="${AGENT_IDENTITY:-true}"
RESOURCE_NAME="${RESOURCE_NAME:-}"
FRONTEND_SERVICE="${FRONTEND_SERVICE:-sgb7000-frontend}"
SKIP_PREREQS="${SKIP_PREREQS:-false}"
FORCE_REDEPLOY="${FORCE_REDEPLOY:-false}"
FORCE_AGENT_DEPLOY="${FORCE_AGENT_DEPLOY:-${FORCE_REDEPLOY}}"
FORCE_FRONTEND_DEPLOY="${FORCE_FRONTEND_DEPLOY:-${FORCE_REDEPLOY}}"

if [[ "${SKIP_PREREQS}" != "true" ]]; then
  "${REPO_ROOT}/deploy/setup-prereqs.sh" \
    --stack core \
    --project "${PROJECT_ID}" \
    --region "${REGION}"
fi

PROJECT_NUMBER="$(resolve_project_number "${PROJECT_ID}")"
BUILDER_SA_RESOURCE="$(sa_resource_for "${PROJECT_ID}" "${SGB7000_BUILDER_SA_ID}")"
FRONTEND_SA_EMAIL="$(sa_email_for "${PROJECT_ID}" "${SGB7000_FRONTEND_SA_ID}")"

echo ""
echo "==> Deploying Core sgb7000"
echo "    Project:        ${PROJECT_ID} (number: ${PROJECT_NUMBER}), Region: ${REGION}"
echo "    Org Domain:     domain:${ORG_DOMAIN}"
echo "    Agent Runtime:  ${AGENT_NAME} (SPIFFE Agent Identity: ${AGENT_IDENTITY})"
echo "    Cloud Build SA: ${BUILDER_SA_RESOURCE}"
echo "    Frontend SA:    ${FRONTEND_SA_EMAIL}"

log_step "[1/3] Deploying Core ADK Agent (${AGENT_NAME}) to Gemini Platform Agent Runtime"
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
log_ok "Agent Runtime: ${RESOURCE_NAME}"

log_step "[2/3] Deploying ${FRONTEND_SERVICE} (direct Next.js + Cloud Run native IAP)"
IAP_AUDIENCE="/projects/${PROJECT_NUMBER}/locations/${REGION}/services/${FRONTEND_SERVICE}"
EXISTING_IMAGE="$(get_cloud_run_image "${PROJECT_ID}" "${REGION}" "${FRONTEND_SERVICE}")"

if [[ -n "${EXISTING_IMAGE}" && "${FORCE_FRONTEND_DEPLOY}" != "true" ]]; then
  log_info "${FRONTEND_SERVICE} already exists; updating env vars and service account in place (set FORCE_FRONTEND_DEPLOY=true to rebuild)..."
  run_cmd gcloud run services update "${FRONTEND_SERVICE}" \
    --project="${PROJECT_ID}" \
    --region="${REGION}" \
    --service-account="${FRONTEND_SA_EMAIL}" \
    --update-env-vars="AGENT_RESOURCE_NAME=${RESOURCE_NAME},GOOGLE_CLOUD_REGION=${REGION},AUTH_MODE=iap,IAP_AUDIENCE=${IAP_AUDIENCE}"
else
  run_cmd gcloud run deploy "${FRONTEND_SERVICE}" \
    --project="${PROJECT_ID}" \
    --region="${REGION}" \
    --source="${REPO_ROOT}/frontend" \
    --service-account="${FRONTEND_SA_EMAIL}" \
    --build-service-account="${BUILDER_SA_RESOURCE}" \
    --iap \
    --no-allow-unauthenticated \
    --set-env-vars="AGENT_RESOURCE_NAME=${RESOURCE_NAME},GOOGLE_CLOUD_REGION=${REGION},AUTH_MODE=iap,IAP_AUDIENCE=${IAP_AUDIENCE}"
fi

FRONTEND_URL="$(get_cloud_run_url "${PROJECT_ID}" "${REGION}" "${FRONTEND_SERVICE}")"
FRONTEND_SA="$(get_cloud_run_sa "${PROJECT_ID}" "${PROJECT_NUMBER}" "${REGION}" "${FRONTEND_SERVICE}")"
log_ok "Frontend URL: ${FRONTEND_URL}"
log_ok "Frontend SA:  ${FRONTEND_SA}"

log_step "[3/3] Configuring least-privilege Agent Runtime caller IAM and IAP org-only access"
grant_agent_runtime_invoker "${PROJECT_ID}" "${FRONTEND_SA}" "${RESOURCE_NAME}"
configure_iap_frontend "${PROJECT_ID}" "${PROJECT_NUMBER}" "${REGION}" "${FRONTEND_SERVICE}" "${ORG_DOMAIN}"

echo ""
echo "✅ Core sgb7000 deployment complete!"
echo "   Agent Runtime (${AGENT_NAME}): ${RESOURCE_NAME}"
echo "   Frontend (IAP org-only):       ${FRONTEND_URL}"
echo "   Frontend SA (least privilege): ${FRONTEND_SA}"

#!/usr/bin/env bash
# Idempotent Google Cloud prerequisite bootstrapper for sgb7000.
#
# Called automatically by:
#   - ./deploy/deploy-cloud-run.sh            (--stack core)
#   - ./demos/memory-bank/deploy.sh           (--stack memory-bank)
#   - ./demos/copilotkit-ag-ui/deploy.sh      (--stack copilotkit)
#
# Can also be run standalone before deploying:
#   ./deploy/setup-prereqs.sh --stack core
#   ./deploy/setup-prereqs.sh --stack all
#
# What it provisions (strictly scoped to the requested --stack):
#   1. Enables only the Google Cloud APIs required by that stack.
#   2. Ensures the IAP service identity exists (via Service Usage REST API,
#      no 'gcloud beta' component required).
#   3. Creates (or restores) two 1-permission custom IAM roles so no service
#      ever needs broad roles/aiplatform.user (486 permissions):
#        - sgb7000AgentModelInvoker  (aiplatform.endpoints.predict)
#        - sgb7000AgentInvoker       (aiplatform.reasoningEngines.query)
#   4. Creates dedicated least-privilege service accounts for Cloud Build and
#      only the Cloud Run services belonging to the selected stack.
#   5. Pre-creates bare SPIFFE Agent Runtime shells (identityType=AGENT_IDENTITY)
#      for sgb7000-core / sgb7000-memory and grants ONLY minimal inference +
#      telemetry roles to principal://<effectiveIdentity> (never
#      roles/aiplatform.user).
#   6. For --stack copilotkit with SESSION_STORE=firestore, ensures the default
#      Firestore Native database exists in REGION.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=deploy/lib/common.sh
source "${REPO_ROOT}/deploy/lib/common.sh"

load_dotenv_preserving_cli "${REPO_ROOT}/.env"

STACK="${STACK:-core}"
SESSION_STORE="${SESSION_STORE:-firestore}"
SESSION_GCS_BUCKET="${SESSION_GCS_BUCKET:-}"
AGENT_NAME="${AGENT_NAME:-sgb7000-core}"
MEMORY_AGENT_NAME="${MEMORY_AGENT_NAME:-sgb7000-memory}"
AGENT_IDENTITY="${AGENT_IDENTITY:-true}"
RESOURCE_NAME="${RESOURCE_NAME:-}"
AG_UI_GEAP_SPEC="${AG_UI_GEAP_SPEC:-ag-ui-geap>=0.5.0}"

usage() {
  cat <<'EOF'
Usage: ./deploy/setup-prereqs.sh [OPTIONS]

Idempotently enables required Google Cloud APIs, creates minimal custom IAM
roles, creates per-stack least-privilege service accounts (Cloud Build + Cloud
Run), and pre-configures SPIFFE Agent Identity runtimes for sgb7000.

Options:
  --stack <core|copilotkit|memory-bank|all>
                               Stack to prepare (default: core)
  --project <PROJECT_ID>       Google Cloud project ID (defaults to PROJECT_ID / .env)
  --region <REGION>            Google Cloud region (defaults to REGION / us-central1)
  --session-store <STORE>      Demo 1 session store: firestore|gcs|redis|stateless|memory
                               (default: firestore)
  -h, --help                   Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --stack)
      STACK="$2"
      shift 2
      ;;
    --project)
      PROJECT_ID="$2"
      shift 2
      ;;
    --region)
      REGION="$2"
      shift 2
      ;;
    --session-store)
      SESSION_STORE="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "ERROR: Unknown option '$1'. Run '$0 --help' for usage." >&2
      exit 1
      ;;
  esac
done

case "${STACK}" in
  core|copilotkit|memory-bank|all) ;;
  *)
    echo "ERROR: Invalid --stack '${STACK}'. Choose one of: core, copilotkit, memory-bank, all." >&2
    exit 1
    ;;
esac

PROJECT_ID="${PROJECT_ID:?Set PROJECT_ID in .env or pass --project <PROJECT_ID>}"
REGION="${REGION:-us-central1}"

echo "=================================================================="
echo " sgb7000 Prerequisites Setup (idempotent, least-privilege IAM)"
echo " Stack:   ${STACK}"
echo " Project: ${PROJECT_ID}"
echo " Region:  ${REGION}"
echo "=================================================================="

# ------------------------------------------------------------------------------
# 1. Enable required Google Cloud APIs (scoped to selected stack)
# ------------------------------------------------------------------------------
log_step "[Prereqs 1/5] Enabling required Google Cloud APIs for stack '${STACK}'"
REQUIRED_APIS=(
  aiplatform.googleapis.com
  run.googleapis.com
  cloudbuild.googleapis.com
  artifactregistry.googleapis.com
  cloudresourcemanager.googleapis.com
  iap.googleapis.com
  iam.googleapis.com
  serviceusage.googleapis.com
)
if [[ ("${STACK}" == "copilotkit" || "${STACK}" == "all") && "${SESSION_STORE}" == "firestore" ]]; then
  REQUIRED_APIS+=(firestore.googleapis.com)
fi
ensure_apis_enabled "${PROJECT_ID}" "${REQUIRED_APIS[@]}"

PROJECT_NUMBER="$(resolve_project_number "${PROJECT_ID}")"
log_ok "Resolved project number: ${PROJECT_NUMBER}"

# ------------------------------------------------------------------------------
# 2. Ensure IAP service identity exists (Service Usage REST API, no gcloud beta)
# ------------------------------------------------------------------------------
log_step "[Prereqs 2/5] Ensuring Google-managed IAP service identity"
ensure_iap_service_identity "${PROJECT_ID}" "${PROJECT_NUMBER}"

# ------------------------------------------------------------------------------
# 3. Create minimal custom IAM roles (1 permission each; never roles/aiplatform.user)
# ------------------------------------------------------------------------------
log_step "[Prereqs 3/5] Ensuring minimal custom IAM roles (least privilege)"
ensure_custom_role \
  "${PROJECT_ID}" \
  "${SGB7000_AGENT_MODEL_ROLE_ID}" \
  "sgb7000 Agent Model Invoker" \
  "Minimal Gemini inference permission (aiplatform.endpoints.predict) for sgb7000 SPIFFE Agent Identity runtimes." \
  "aiplatform.endpoints.predict"

ensure_custom_role \
  "${PROJECT_ID}" \
  "${SGB7000_AGENT_INVOKER_ROLE_ID}" \
  "sgb7000 Agent Runtime Invoker" \
  "Minimal Agent Runtime query permission (aiplatform.reasoningEngines.query) for sgb7000 Cloud Run callers." \
  "aiplatform.reasoningEngines.query"

# ------------------------------------------------------------------------------
# 4. Create ONLY the service accounts required by --stack
# ------------------------------------------------------------------------------
log_step "[Prereqs 4/5] Ensuring per-stack least-privilege service accounts"

# Cloud Build SA (shared across sgb7000 Cloud Run --source builds)
BUILDER_SA_EMAIL="$(sa_email_for "${PROJECT_ID}" "${SGB7000_BUILDER_SA_ID}")"
ensure_service_account \
  "${PROJECT_ID}" \
  "${SGB7000_BUILDER_SA_ID}" \
  "sgb7000 Cloud Run Builder" \
  "Least-privilege Cloud Build service account for building sgb7000 Cloud Run source deployments."
ensure_project_iam_binding \
  "${PROJECT_ID}" \
  "serviceAccount:${BUILDER_SA_EMAIL}" \
  "roles/run.builder" \
  "Official 6-permission Cloud Run source build role (GCS source read, Artifact Registry push, Cloud Logging)"

# Core stack SAs
if [[ "${STACK}" == "core" || "${STACK}" == "all" ]]; then
  FRONTEND_SA_EMAIL="$(sa_email_for "${PROJECT_ID}" "${SGB7000_FRONTEND_SA_ID}")"
  ensure_service_account \
    "${PROJECT_ID}" \
    "${SGB7000_FRONTEND_SA_ID}" \
    "sgb7000 Core Frontend" \
    "Least-privilege Cloud Run runtime service account for sgb7000-frontend (invokes sgb7000-core only)."
  ensure_project_iam_binding \
    "${PROJECT_ID}" \
    "serviceAccount:${FRONTEND_SA_EMAIL}" \
    "roles/serviceusage.serviceUsageConsumer" \
    "Consume Gemini Platform API quota"
  ensure_project_iam_binding \
    "${PROJECT_ID}" \
    "serviceAccount:${FRONTEND_SA_EMAIL}" \
    "roles/logging.logWriter" \
    "Write Cloud Run runtime logs"
fi

# Demo 2 (Memory Bank) stack SAs
if [[ "${STACK}" == "memory-bank" || "${STACK}" == "all" ]]; then
  MEMORY_FRONTEND_SA_EMAIL="$(sa_email_for "${PROJECT_ID}" "${SGB7000_MEMORY_FRONTEND_SA_ID}")"
  ensure_service_account \
    "${PROJECT_ID}" \
    "${SGB7000_MEMORY_FRONTEND_SA_ID}" \
    "sgb7000 Memory Bank Frontend" \
    "Least-privilege Cloud Run runtime service account for sgb7000-memory-frontend (invokes sgb7000-memory only)."
  ensure_project_iam_binding \
    "${PROJECT_ID}" \
    "serviceAccount:${MEMORY_FRONTEND_SA_EMAIL}" \
    "roles/serviceusage.serviceUsageConsumer" \
    "Consume Gemini Platform API quota"
  ensure_project_iam_binding \
    "${PROJECT_ID}" \
    "serviceAccount:${MEMORY_FRONTEND_SA_EMAIL}" \
    "roles/logging.logWriter" \
    "Write Cloud Run runtime logs"
fi

# Demo 1 (CopilotKit + ag-ui-geap) stack SAs + Firestore DB
if [[ "${STACK}" == "copilotkit" || "${STACK}" == "all" ]]; then
  MIDDLEWARE_SA_EMAIL="$(sa_email_for "${PROJECT_ID}" "${SGB7000_MIDDLEWARE_SA_ID}")"
  ensure_service_account \
    "${PROJECT_ID}" \
    "${SGB7000_MIDDLEWARE_SA_ID}" \
    "sgb7000 AG-UI Middleware" \
    "Least-privilege Cloud Run runtime service account for sgb7000-middleware (ag-ui-geap)."
  ensure_project_iam_binding \
    "${PROJECT_ID}" \
    "serviceAccount:${MIDDLEWARE_SA_EMAIL}" \
    "roles/serviceusage.serviceUsageConsumer" \
    "Consume Gemini Platform and session store APIs"
  ensure_project_iam_binding \
    "${PROJECT_ID}" \
    "serviceAccount:${MIDDLEWARE_SA_EMAIL}" \
    "roles/logging.logWriter" \
    "Write Cloud Run runtime logs"

  if [[ "${SESSION_STORE}" == "firestore" ]]; then
    ensure_project_iam_binding \
      "${PROJECT_ID}" \
      "serviceAccount:${MIDDLEWARE_SA_EMAIL}" \
      "roles/datastore.user" \
      "Read/write ag-ui-geap session mappings in Firestore"
  elif [[ "${SESSION_STORE}" == "gcs" && -n "${SESSION_GCS_BUCKET}" ]]; then
    log_info "Granting roles/storage.objectUser on gs://${SESSION_GCS_BUCKET} to ${MIDDLEWARE_SA_EMAIL}..."
    run_cmd gcloud storage buckets add-iam-policy-binding "gs://${SESSION_GCS_BUCKET}" \
      --member="serviceAccount:${MIDDLEWARE_SA_EMAIL}" \
      --role="roles/storage.objectUser" >/dev/null
  fi

  COPILOTKIT_SA_EMAIL="$(sa_email_for "${PROJECT_ID}" "${SGB7000_COPILOTKIT_SA_ID}")"
  ensure_service_account \
    "${PROJECT_ID}" \
    "${SGB7000_COPILOTKIT_SA_ID}" \
    "sgb7000 CopilotKit Frontend" \
    "Least-privilege Cloud Run runtime service account for sgb7000-copilotkit-frontend (zero project-level roles; only invokes sgb7000-middleware)."
  log_ok "${COPILOTKIT_SA_EMAIL} intentionally receives ZERO project-level IAM roles (only service-level roles/run.invoker on sgb7000-middleware)."

  # Check whether the installed ag-ui-geap CLI supports --build-service-account.
  # Once ag-ui-geap supports --build-service-account, middleware builds use
  # sgb7000-builder automatically with zero grants on the default Compute SA.
  if uvx --from "${AG_UI_GEAP_SPEC}" ag-ui-geap deploy --help 2>/dev/null | grep -q -- '--build-service-account'; then
    log_ok "ag-ui-geap CLI supports --build-service-account; middleware will build with ${BUILDER_SA_EMAIL}."
  else
    DEFAULT_COMPUTE_SA="${PROJECT_NUMBER}-compute@developer.gserviceaccount.com"
    log_warn "ag-ui-geap CLI (${AG_UI_GEAP_SPEC}) does not yet expose --build-service-account."
    log_warn "Granting minimal roles/run.builder to default Compute SA (${DEFAULT_COMPUTE_SA}) so 'ag-ui-geap deploy' builds on clean org projects until --build-service-account is added."
    ensure_project_iam_binding \
      "${PROJECT_ID}" \
      "serviceAccount:${DEFAULT_COMPUTE_SA}" \
      "roles/run.builder" \
      "Temporary fallback for ag-ui-geap deploy source builds until --build-service-account ships"
  fi

  # Ensure default Firestore Native DB exists when SESSION_STORE=firestore.
  if [[ "${SESSION_STORE}" == "firestore" ]]; then
    log_info "Checking for default Firestore Native database in ${PROJECT_ID}..."
    fs_err="$(mktemp)"
    fs_rc=0
    gcloud firestore databases describe \
      --project="${PROJECT_ID}" \
      --database="(default)" \
      --format='value(name,type,locationId)' >/dev/null 2>"${fs_err}" || fs_rc=$?
    if [[ ${fs_rc} -eq 0 ]]; then
      rm -f "${fs_err}"
      log_ok "Default Firestore database already exists in ${PROJECT_ID}."
    elif grep -qiE 'NOT_FOUND|does not exist|not found' "${fs_err}"; then
      rm -f "${fs_err}"
      log_info "Creating default Firestore Native database in ${PROJECT_ID} (${REGION})..."
      run_cmd gcloud firestore databases create \
        --project="${PROJECT_ID}" \
        --database="(default)" \
        --location="${REGION}" \
        --type=firestore-native
      log_done "Created default Firestore Native database in ${REGION}."
    else
      echo "ERROR: Failed to inspect Firestore database in ${PROJECT_ID}:" >&2
      cat "${fs_err}" >&2
      rm -f "${fs_err}"
      exit 1
    fi
  fi
fi

# ------------------------------------------------------------------------------
# 5. Pre-create bare SPIFFE Agent Runtimes and grant minimal IAM (no aiplatform.user)
# ------------------------------------------------------------------------------
log_step "[Prereqs 5/5] Pre-configuring SPIFFE Agent Identity runtime(s) for stack '${STACK}'"

if [[ "${AGENT_IDENTITY}" != "true" ]]; then
  log_ok "Skipping bare SPIFFE runtime pre-creation because AGENT_IDENTITY=${AGENT_IDENTITY}."
else
  if [[ "${STACK}" == "core" || "${STACK}" == "copilotkit" || "${STACK}" == "all" ]]; then
    if [[ -n "${RESOURCE_NAME}" ]]; then
      log_ok "Skipping Core bare SPIFFE runtime pre-creation because explicit RESOURCE_NAME is set: ${RESOURCE_NAME}"
    else
      CORE_ENGINE_NAME="$(ensure_spiffe_agent_runtime "${PROJECT_ID}" "${REGION}" "${AGENT_NAME}")"
      log_ok "Least-privilege Core Agent Runtime ready: ${CORE_ENGINE_NAME}"
    fi
  fi

  if [[ "${STACK}" == "memory-bank" || "${STACK}" == "all" ]]; then
    MEMORY_ENGINE_NAME="$(ensure_spiffe_agent_runtime "${PROJECT_ID}" "${REGION}" "${MEMORY_AGENT_NAME}")"
    log_ok "Least-privilege Memory Bank Agent Runtime ready: ${MEMORY_ENGINE_NAME}"
  fi
fi

echo ""
echo "✅ Prerequisites for stack '${STACK}' are ready in project '${PROJECT_ID}' (${REGION})."

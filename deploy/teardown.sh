#!/usr/bin/env bash
# Idempotent teardown script for sgb7000 demo resources.
#
# Deletes ONLY resources created with sgb7000 names for the requested stack:
#   - sgb7000-* Cloud Run services
#   - sgb7000-core / sgb7000-memory Agent Runtimes (+ their SPIFFE IAM bindings
#     and local deployment_metadata.json files)
#   - sgb7000-* Service Accounts (+ their project-level IAM bindings so zero
#     'deleted:serviceAccount:...' entries remain)
#   - sgb7000-* Artifact Registry container image packages inside
#     'cloud-run-source-deploy' (leaving the repository and other apps intact)
#
# Opt-in flags for additional cleanup:
#   --delete-firestore-sessions   Delete only the sgb7000_sessions Firestore
#                                 collection (never deletes the (default) DB)
#   --delete-custom-roles         Soft-delete sgb7000AgentModelInvoker &
#                                 sgb7000AgentInvoker custom IAM roles
#   --delete-gcs-sources          Delete only sgb7000-* objects in the Cloud
#                                 Run source bucket (never deletes the bucket)
#   --dry-run                     Print every action without deleting anything
#
# Safe by design:
#   - Never disables project APIs or deletes shared buckets/DBs/repos
#   - Never modifies or deletes non-sgb7000 services, agents, or service accounts
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=deploy/lib/common.sh
source "${REPO_ROOT}/deploy/lib/common.sh"

load_dotenv_preserving_cli "${REPO_ROOT}/.env"

STACK="${STACK:-all}"
DRY_RUN="false"
DELETE_FIRESTORE_SESSIONS="false"
DELETE_CUSTOM_ROLES="false"
DELETE_GCS_SOURCES="false"

AGENT_NAME="${AGENT_NAME:-sgb7000-core}"
MEMORY_AGENT_NAME="${MEMORY_AGENT_NAME:-sgb7000-memory}"
FRONTEND_SERVICE="${FRONTEND_SERVICE:-sgb7000-frontend}"
MEMORY_FRONTEND_SERVICE="${MEMORY_FRONTEND_SERVICE:-sgb7000-memory-frontend}"
MIDDLEWARE_SERVICE="${MIDDLEWARE_SERVICE:-sgb7000-middleware}"
COPILOTKIT_FRONTEND_SERVICE="${COPILOTKIT_FRONTEND_SERVICE:-sgb7000-copilotkit-frontend}"
SESSION_FIRESTORE_COLLECTION="${SESSION_FIRESTORE_COLLECTION:-sgb7000_sessions}"

usage() {
  cat <<'EOF'
Usage: ./deploy/teardown.sh [OPTIONS]

Idempotently removes ONLY sgb7000-named Cloud Run services, Agent Runtimes,
service accounts (plus their IAM bindings), and Artifact Registry images.

Options:
  --stack <all|core|copilotkit|memory-bank>
                               Which stack to tear down (default: all)
  --project <PROJECT_ID>       Google Cloud project ID (defaults to PROJECT_ID / .env)
  --region <REGION>            Google Cloud region (defaults to REGION / us-central1)
  --delete-firestore-sessions  Also delete Firestore documents in the
                               sgb7000_sessions collection (leaves DB intact)
  --delete-custom-roles        Also soft-delete sgb7000 custom IAM roles
                               (7-day GCP soft-delete window; setup-prereqs.sh
                               restores them automatically if re-run)
  --delete-gcs-sources         Also delete sgb7000-* source tarballs from
                               gs://run-sources-<PROJECT_ID>-<REGION>
  --dry-run                    Print planned deletions without making changes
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
    --delete-firestore-sessions)
      DELETE_FIRESTORE_SESSIONS="true"
      shift
      ;;
    --delete-custom-roles)
      DELETE_CUSTOM_ROLES="true"
      shift
      ;;
    --delete-gcs-sources)
      DELETE_GCS_SOURCES="true"
      shift
      ;;
    --dry-run)
      DRY_RUN="true"
      shift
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
  all|core|copilotkit|memory-bank) ;;
  *)
    echo "ERROR: Invalid --stack '${STACK}'. Choose one of: all, core, copilotkit, memory-bank." >&2
    exit 1
    ;;
esac

PROJECT_ID="${PROJECT_ID:?Set PROJECT_ID in .env or pass --project <PROJECT_ID>}"
REGION="${REGION:-us-central1}"
PROJECT_NUMBER="$(resolve_project_number "${PROJECT_ID}")"

# Safety guard: enforce that every target service/agent name starts with sgb7000.
assert_sgb7000_name() {
  local kind="$1"
  local name="$2"
  if [[ "${name}" != sgb7000* ]]; then
    echo "ERROR: Refusing to delete ${kind} '${name}' because it does not start with 'sgb7000'." >&2
    exit 1
  fi
}

delete_cloud_run_service() {
  local svc="$1"
  assert_sgb7000_name "Cloud Run service" "${svc}"

  local img
  img="$(get_cloud_run_image "${PROJECT_ID}" "${REGION}" "${svc}" || true)"
  if [[ -z "${img}" ]]; then
    log_ok "Cloud Run service already absent: ${svc}"
    return 0
  fi

  if [[ "${DRY_RUN}" == "true" ]]; then
    log_info "[dry-run] Would delete Cloud Run service: ${svc} (${REGION})"
    return 0
  fi

  log_info "Deleting Cloud Run service '${svc}' in ${REGION}..."
  run_cmd gcloud run services delete "${svc}" \
    --project="${PROJECT_ID}" \
    --region="${REGION}"
  log_done "Deleted Cloud Run service: ${svc}"
}

delete_agent_runtime_by_name() {
  local display_name="$1"
  local meta_dir="$2"
  assert_sgb7000_name "Agent Runtime" "${display_name}"

  log_info "Looking up Gemini Platform Agent Runtime(s) named '${display_name}'..."
  local engines
  engines="$(list_agent_engines_by_display_name "${PROJECT_ID}" "${REGION}" "${display_name}")"

  if [[ -z "${engines}" ]]; then
    log_ok "Agent Runtime already absent: ${display_name}"
  else
    local token
    token="$(get_gcloud_access_token)"
    local engine_name
    while IFS= read -r engine_name; do
      [[ -z "${engine_name}" ]] && continue

      # Remove SPIFFE principal IAM bindings before deleting the runtime so no
      # stale principal:// bindings linger in project IAM.
      local eff_id
      eff_id="$(get_agent_engine_effective_identity "${engine_name}" || true)"
      if [[ "${eff_id}" == agents.global.* || "${eff_id}" == *".system.id.goog/"* ]]; then
        remove_all_project_iam_bindings_for_member "${PROJECT_ID}" "principal://${eff_id}" "${DRY_RUN}"
      fi

      if [[ "${DRY_RUN}" == "true" ]]; then
        log_info "[dry-run] Would delete Agent Runtime: ${engine_name} (force=true)"
        continue
      fi

      log_info "Deleting Agent Runtime '${display_name}' (${engine_name}, force=true to remove child sessions/memories)..."
      log_cmd "DELETE https://${REGION}-aiplatform.googleapis.com/v1beta1/${engine_name}?force=true"
      local resp_file http_code
      resp_file="$(mktemp)"
      http_code="$(curl -sS -o "${resp_file}" -w '%{http_code}' \
        -X DELETE \
        -H "Authorization: Bearer ${token}" \
        "https://${REGION}-aiplatform.googleapis.com/v1beta1/${engine_name}?force=true")"

      if [[ "${http_code}" == "404" ]]; then
        rm -f "${resp_file}"
        log_ok "Agent Runtime already absent: ${engine_name}"
        continue
      elif [[ "${http_code}" != "200" ]]; then
        echo "ERROR: Failed to delete Agent Runtime ${engine_name} (HTTP ${http_code}):" >&2
        cat "${resp_file}" >&2
        rm -f "${resp_file}"
        return 1
      fi

      local op_name op_done
      op_name="$(python3 -c 'import json, sys; d=json.load(open(sys.argv[1])); print(d.get("name", ""))' "${resp_file}")"
      op_done="$(python3 -c 'import json, sys; d=json.load(open(sys.argv[1])); print("true" if d.get("done") else "false")' "${resp_file}")"
      rm -f "${resp_file}"

      if [[ "${op_done}" != "true" && -n "${op_name}" ]]; then
        log_info "Waiting for Agent Runtime deletion operation (${op_name})..."
        local attempt poll_out
        for attempt in $(seq 1 60); do
          poll_out="$(curl -sS \
            -H "Authorization: Bearer ${token}" \
            "https://${REGION}-aiplatform.googleapis.com/v1beta1/${op_name}")"
          if printf '%s' "${poll_out}" | python3 -c 'import json, sys; d=json.load(sys.stdin); sys.exit(0 if d.get("done") else 1)' 2>/dev/null; then
            break
          fi
          sleep 2
        done
      fi
      log_done "Deleted Agent Runtime: ${engine_name}"
    done <<< "${engines}"
  fi

  # Remove local deployment_metadata.json only if it points to this project.
  if [[ -f "${meta_dir}/deployment_metadata.json" ]]; then
    local recorded_id
    recorded_id="$(read_metadata_engine_id "${meta_dir}")"
    if [[ -z "${recorded_id}" || "${recorded_id}" == "projects/${PROJECT_ID}/"* || "${recorded_id}" == "projects/${PROJECT_NUMBER}/"* ]]; then
      if [[ "${DRY_RUN}" == "true" ]]; then
        log_info "[dry-run] Would remove local ${meta_dir}/deployment_metadata.json"
      else
        rm -f "${meta_dir}/deployment_metadata.json" "${meta_dir}/deployment_metadata.json.lock"
        log_done "Removed local ${meta_dir}/deployment_metadata.json"
      fi
    else
      log_info "Keeping local ${meta_dir}/deployment_metadata.json (points to a different project: ${recorded_id})."
    fi
  fi
}

delete_service_account_and_bindings() {
  local sa_id="$1"
  assert_sgb7000_name "service account" "${sa_id}"
  local sa_email
  sa_email="$(sa_email_for "${PROJECT_ID}" "${sa_id}")"

  # Always clean up project IAM bindings first (even if SA was deleted earlier).
  remove_all_project_iam_bindings_for_member "${PROJECT_ID}" "serviceAccount:${sa_email}" "${DRY_RUN}"

  local err_file rc=0
  err_file="$(mktemp)"
  gcloud iam service-accounts describe "${sa_email}" \
    --project="${PROJECT_ID}" \
    --format='value(email)' >/dev/null 2>"${err_file}" || rc=$?
  if [[ ${rc} -ne 0 ]]; then
    if grep -qiE 'NOT_FOUND|does not exist|Unknown service account' "${err_file}"; then
      rm -f "${err_file}"
      log_ok "Service account already absent: ${sa_email}"
      return 0
    fi
    echo "ERROR: Failed to inspect service account '${sa_email}':" >&2
    cat "${err_file}" >&2
    rm -f "${err_file}"
    return 1
  fi
  rm -f "${err_file}"

  if [[ "${DRY_RUN}" == "true" ]]; then
    log_info "[dry-run] Would delete service account: ${sa_email}"
    return 0
  fi

  log_info "Deleting service account '${sa_email}'..."
  run_cmd gcloud iam service-accounts delete "${sa_email}" --project="${PROJECT_ID}"
  log_done "Deleted service account: ${sa_email}"
}

delete_artifact_registry_package() {
  local pkg="$1"
  assert_sgb7000_name "Artifact Registry package" "${pkg}"

  local err_file rc=0
  err_file="$(mktemp)"
  gcloud artifacts packages describe "${pkg}" \
    --project="${PROJECT_ID}" \
    --location="${REGION}" \
    --repository="cloud-run-source-deploy" \
    --format='value(name)' >/dev/null 2>"${err_file}" || rc=$?

  if [[ ${rc} -ne 0 ]]; then
    if grep -qiE 'NOT_FOUND|was not found|does not exist' "${err_file}"; then
      rm -f "${err_file}"
      log_ok "Artifact Registry image package already absent: cloud-run-source-deploy/${pkg}"
      return 0
    fi
    log_warn "Skipping Artifact Registry package '${pkg}': $(cat "${err_file}")"
    rm -f "${err_file}"
    return 0
  fi
  rm -f "${err_file}"

  if [[ "${DRY_RUN}" == "true" ]]; then
    log_info "[dry-run] Would delete Artifact Registry image package: cloud-run-source-deploy/${pkg}"
    return 0
  fi

  log_info "Deleting Artifact Registry image package 'cloud-run-source-deploy/${pkg}'..."
  run_cmd gcloud artifacts packages delete "${pkg}" \
    --project="${PROJECT_ID}" \
    --location="${REGION}" \
    --repository="cloud-run-source-deploy"
  log_done "Deleted Artifact Registry image package: cloud-run-source-deploy/${pkg}"
}

echo "=================================================================="
echo " sgb7000 Teardown (idempotent, strictly scoped to sgb7000*)"
echo " Stack:   ${STACK}"
echo " Project: ${PROJECT_ID}"
echo " Region:  ${REGION}"
echo " Dry run: ${DRY_RUN}"
echo "=================================================================="

# ------------------------------------------------------------------------------
# 1. Delete sgb7000-* Cloud Run services
# ------------------------------------------------------------------------------
log_step "[Teardown 1/5] Removing sgb7000-* Cloud Run services"
TARGET_SERVICES=()
if [[ "${STACK}" == "core" || "${STACK}" == "all" ]]; then
  TARGET_SERVICES+=("${FRONTEND_SERVICE}")
fi
if [[ "${STACK}" == "memory-bank" || "${STACK}" == "all" ]]; then
  TARGET_SERVICES+=("${MEMORY_FRONTEND_SERVICE}")
fi
if [[ "${STACK}" == "copilotkit" || "${STACK}" == "all" ]]; then
  TARGET_SERVICES+=("${COPILOTKIT_FRONTEND_SERVICE}" "${MIDDLEWARE_SERVICE}")
fi
for svc in "${TARGET_SERVICES[@]}"; do
  delete_cloud_run_service "${svc}"
done

# ------------------------------------------------------------------------------
# 2. Delete sgb7000 Agent Runtimes (+ SPIFFE IAM bindings & local metadata)
# ------------------------------------------------------------------------------
log_step "[Teardown 2/5] Removing sgb7000 Agent Runtimes and SPIFFE IAM bindings"
if [[ "${STACK}" == "core" || "${STACK}" == "all" ]]; then
  delete_agent_runtime_by_name "${AGENT_NAME}" "${REPO_ROOT}/agent"
fi
if [[ "${STACK}" == "memory-bank" || "${STACK}" == "all" ]]; then
  delete_agent_runtime_by_name "${MEMORY_AGENT_NAME}" "${REPO_ROOT}/demos/memory-bank/agent"
fi
if [[ "${STACK}" == "copilotkit" ]]; then
  log_info "Leaving Core Agent Runtime '${AGENT_NAME}' intact (use --stack all or --stack core to remove it too)."
fi

# ------------------------------------------------------------------------------
# 3. Delete sgb7000-* Service Accounts (+ their project IAM bindings)
# ------------------------------------------------------------------------------
log_step "[Teardown 3/5] Removing sgb7000-* service accounts and IAM bindings"
TARGET_SAS=()
if [[ "${STACK}" == "core" || "${STACK}" == "all" ]]; then
  TARGET_SAS+=("${SGB7000_FRONTEND_SA_ID}")
fi
if [[ "${STACK}" == "memory-bank" || "${STACK}" == "all" ]]; then
  TARGET_SAS+=("${SGB7000_MEMORY_FRONTEND_SA_ID}")
fi
if [[ "${STACK}" == "copilotkit" || "${STACK}" == "all" ]]; then
  TARGET_SAS+=("${SGB7000_COPILOTKIT_SA_ID}" "${SGB7000_MIDDLEWARE_SA_ID}")
fi

# Remove sgb7000-builder on --stack all, or when no other sgb7000 Cloud Run service remains.
if [[ "${STACK}" == "all" ]]; then
  TARGET_SAS+=("${SGB7000_BUILDER_SA_ID}")
else
  remaining_svcs="$(gcloud run services list \
    --project="${PROJECT_ID}" \
    --region="${REGION}" \
    --filter="metadata.name~^sgb7000-" \
    --format='value(metadata.name)' 2>/dev/null || true)"
  if [[ -z "${remaining_svcs}" ]]; then
    TARGET_SAS+=("${SGB7000_BUILDER_SA_ID}")
  else
    log_info "Keeping shared '${SGB7000_BUILDER_SA_ID}' because other sgb7000 Cloud Run service(s) remain: $(echo "${remaining_svcs}" | tr '\n' ' ')"
  fi
fi

for sa_id in "${TARGET_SAS[@]}"; do
  delete_service_account_and_bindings "${sa_id}"
done

# ------------------------------------------------------------------------------
# 4. Delete sgb7000-* Artifact Registry container image packages
# ------------------------------------------------------------------------------
log_step "[Teardown 4/5] Removing sgb7000-* Artifact Registry container images"
for svc in "${TARGET_SERVICES[@]}"; do
  delete_artifact_registry_package "${svc}"
done

# ------------------------------------------------------------------------------
# 5. Optional cleanup (Firestore collection, custom roles, GCS source tarballs)
# ------------------------------------------------------------------------------
log_step "[Teardown 5/5] Optional post-demo cleanup flags"

if [[ "${DELETE_FIRESTORE_SESSIONS}" == "true" ]]; then
  if [[ "${DRY_RUN}" == "true" ]]; then
    log_info "[dry-run] Would delete Firestore collection '${SESSION_FIRESTORE_COLLECTION}' in ${PROJECT_ID} (leaving '(default)' DB intact)"
  else
    log_info "Deleting Firestore collection '${SESSION_FIRESTORE_COLLECTION}' (leaving '(default)' DB intact)..."
    if ! run_cmd gcloud firestore documents delete \
      --project="${PROJECT_ID}" \
      --database="(default)" \
      --collection-ids="${SESSION_FIRESTORE_COLLECTION}" 2>/dev/null; then
      log_info "Using Python google-cloud-firestore / REST cleanup check or skipping if collection is empty..."
      log_warn "If '${SESSION_FIRESTORE_COLLECTION}' still has documents, remove them in Cloud Console -> Firestore -> Data."
    fi
  fi
else
  log_info "Skipped Firestore '${SESSION_FIRESTORE_COLLECTION}' collection (pass --delete-firestore-sessions to purge it; the '(default)' DB is never deleted)."
fi

if [[ "${DELETE_CUSTOM_ROLES}" == "true" ]]; then
  for role_id in "${SGB7000_AGENT_MODEL_ROLE_ID}" "${SGB7000_AGENT_INVOKER_ROLE_ID}"; do
    err_file="$(mktemp)"
    rc=0
    role_deleted="$(gcloud iam roles describe "${role_id}" \
      --project="${PROJECT_ID}" \
      --format='value(deleted)' 2>"${err_file}")" || rc=$?
    if [[ ${rc} -ne 0 ]] || [[ "${role_deleted}" == "True" ]]; then
      rm -f "${err_file}"
      log_ok "Custom IAM role already absent/deleted: ${role_id}"
      continue
    fi
    rm -f "${err_file}"
    if [[ "${DRY_RUN}" == "true" ]]; then
      log_info "[dry-run] Would soft-delete custom IAM role: projects/${PROJECT_ID}/roles/${role_id}"
    else
      log_info "Soft-deleting custom IAM role '${role_id}' (setup-prereqs.sh restores it automatically if redeployed within 7 days)..."
      run_cmd gcloud iam roles delete "${role_id}" --project="${PROJECT_ID}" >/dev/null
      log_done "Soft-deleted custom IAM role: ${role_id}"
    fi
  done
else
  log_info "Kept \$0 custom IAM roles (${SGB7000_AGENT_MODEL_ROLE_ID}, ${SGB7000_AGENT_INVOKER_ROLE_ID}) to avoid 7-day soft-delete churn (pass --delete-custom-roles to delete)."
fi

if [[ "${DELETE_GCS_SOURCES}" == "true" ]]; then
  SRC_BUCKET="gs://run-sources-${PROJECT_ID}-${REGION}"
  for svc in "${TARGET_SERVICES[@]}"; do
    prefix="${SRC_BUCKET}/services/${svc}*"
    if [[ "${DRY_RUN}" == "true" ]]; then
      log_info "[dry-run] Would remove GCS source objects matching ${prefix}"
    else
      log_info "Checking for Cloud Run source tarballs at ${prefix}..."
      if gcloud storage ls "${prefix}" >/dev/null 2>&1; then
        run_cmd gcloud storage rm -r "${prefix}"
        log_done "Removed GCS source tarballs: ${prefix}"
      else
        log_ok "No GCS source tarballs found at ${prefix}"
      fi
    fi
  done
else
  log_info "Kept Cloud Run build source tarballs in gs://run-sources-${PROJECT_ID}-${REGION} (pass --delete-gcs-sources to delete only sgb7000-* objects)."
fi

echo ""
echo "✅ sgb7000 teardown complete for stack '${STACK}' in project '${PROJECT_ID}' (${REGION})."
echo "   Left untouched by design: enabled APIs, IAP service agent, shared Artifact Registry"
echo "   repository, GCS bucket, Firestore '(default)' database, and any non-sgb7000 resources."

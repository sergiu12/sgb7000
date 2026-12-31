#!/usr/bin/env bash
# Shared Google Cloud, IAM, SPIFFE Agent Runtime, and Cloud Run IAP helpers
# for sgb7000 Core, Demo 1 (CopilotKit + ag-ui-geap), and Demo 2 (Memory Bank).
set -euo pipefail

# Never block waiting on interactive gcloud (y/N) prompts while preserving all
# warnings, errors, and progress output.
export CLOUDSDK_CORE_DISABLE_PROMPTS=1

# Least-privilege custom role IDs created in the target project.
SGB7000_AGENT_MODEL_ROLE_ID="${SGB7000_AGENT_MODEL_ROLE_ID:-sgb7000AgentModelInvoker}"
SGB7000_AGENT_INVOKER_ROLE_ID="${SGB7000_AGENT_INVOKER_ROLE_ID:-sgb7000AgentInvoker}"

# Dedicated sgb7000 service account IDs (created per stack by setup-prereqs.sh).
SGB7000_BUILDER_SA_ID="${SGB7000_BUILDER_SA_ID:-sgb7000-builder}"
SGB7000_FRONTEND_SA_ID="${SGB7000_FRONTEND_SA_ID:-sgb7000-frontend}"
SGB7000_MEMORY_FRONTEND_SA_ID="${SGB7000_MEMORY_FRONTEND_SA_ID:-sgb7000-memory-frontend}"
SGB7000_MIDDLEWARE_SA_ID="${SGB7000_MIDDLEWARE_SA_ID:-sgb7000-middleware}"
SGB7000_COPILOTKIT_SA_ID="${SGB7000_COPILOTKIT_SA_ID:-sgb7000-copilotkit}"

log_step() {
  echo "" >&2
  echo "==> $*" >&2
}

log_info() {
  echo "    $*" >&2
}

log_ok() {
  echo "    [ok] $*" >&2
}

log_done() {
  echo "    [done] $*" >&2
}

log_warn() {
  echo "    [warn] $*" >&2
}

log_cmd() {
  echo "    \$ $*" >&2
}

run_cmd() {
  log_cmd "$*"
  "$@"
}

sa_email_for() {
  local project_id="$1"
  local sa_id="$2"
  echo "${sa_id}@${project_id}.iam.gserviceaccount.com"
}

sa_resource_for() {
  local project_id="$1"
  local sa_id="$2"
  echo "projects/${project_id}/serviceAccounts/$(sa_email_for "${project_id}" "${sa_id}")"
}

load_dotenv_preserving_cli() {
  local env_file="$1"
  if [[ ! -f "${env_file}" ]]; then
    return 0
  fi
  while IFS= read -r line || [[ -n "${line}" ]]; do
    line="${line%$'\r'}"
    [[ -z "${line}" || "${line}" =~ ^[[:space:]]*# ]] && continue
    if [[ "${line}" =~ ^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]]; then
      local key="${BASH_REMATCH[1]}"
      local val="${BASH_REMATCH[2]}"
      if [[ "${val}" =~ ^\"(.*)\"$ || "${val}" =~ ^\'(.*)\'$ ]]; then
        val="${BASH_REMATCH[1]}"
      fi
      # Preserve explicit CLI/environment overrides over .env defaults.
      if [[ -z "${!key+x}" ]]; then
        export "${key}=${val}"
      fi
    fi
  done < "${env_file}"
}

resolve_project_number() {
  local project_id="$1"
  gcloud projects describe "${project_id}" --format='value(projectNumber)'
}

get_gcloud_access_token() {
  local token
  token="$(gcloud auth print-access-token 2>/dev/null || true)"
  if [[ -z "${token}" ]]; then
    echo "ERROR: Could not obtain a Google Cloud access token. Run 'gcloud auth login' first." >&2
    return 1
  fi
  echo "${token}"
}

ensure_apis_enabled() {
  local project_id="$1"
  shift
  local requested_apis=("$@")

  log_info "Checking which required Google Cloud APIs are already enabled in ${project_id}..."
  log_cmd "gcloud services list --enabled --project=${project_id} --format='value(config.name)'"
  local enabled_apis
  enabled_apis="$(gcloud services list --enabled --project="${project_id}" --format='value(config.name)')"

  local missing_apis=()
  local api
  for api in "${requested_apis[@]}"; do
    if printf '%s\n' "${enabled_apis}" | grep -Fxq "${api}"; then
      log_ok "API already enabled: ${api}"
    else
      missing_apis+=("${api}")
    fi
  done

  if [[ ${#missing_apis[@]} -eq 0 ]]; then
    log_ok "All ${#requested_apis[@]} required APIs are already enabled."
    return 0
  fi

  log_info "Enabling ${#missing_apis[@]} missing API(s): ${missing_apis[*]}"
  run_cmd gcloud services enable "${missing_apis[@]}" --project="${project_id}"
  log_done "Enabled APIs: ${missing_apis[*]}"
}

# Create (or verify) the Google-managed IAP service agent via the Service Usage
# REST API so callers do not need the optional 'gcloud beta' CLI component.
ensure_iap_service_identity() {
  local project_id="$1"
  local project_number="$2"
  local iap_sa="service-${project_number}@gcp-sa-iap.iam.gserviceaccount.com"

  log_info "Ensuring IAP service identity (${iap_sa}) exists via Service Usage REST API (no gcloud beta component required)..."
  log_cmd "POST https://serviceusage.googleapis.com/v1beta1/projects/${project_id}/services/iap.googleapis.com:generateServiceIdentity"

  local token
  token="$(get_gcloud_access_token)"
  local resp_file http_code
  resp_file="$(mktemp)"
  http_code="$(curl -sS -o "${resp_file}" -w '%{http_code}' \
    -X POST \
    -H "Authorization: Bearer ${token}" \
    -H "X-Goog-User-Project: ${project_id}" \
    -H "Content-Type: application/json" \
    -d '{}' \
    "https://serviceusage.googleapis.com/v1beta1/projects/${project_id}/services/iap.googleapis.com:generateServiceIdentity")"

  if [[ "${http_code}" != "200" ]]; then
    echo "ERROR: Failed to generate IAP service identity (HTTP ${http_code}):" >&2
    cat "${resp_file}" >&2
    rm -f "${resp_file}"
    return 1
  fi

  local op_name op_done
  op_name="$(python3 -c 'import json, sys; d=json.load(open(sys.argv[1])); print(d.get("name", ""))' "${resp_file}")"
  op_done="$(python3 -c 'import json, sys; d=json.load(open(sys.argv[1])); print("true" if d.get("done") else "false")' "${resp_file}")"
  rm -f "${resp_file}"

  if [[ "${op_done}" != "true" && -n "${op_name}" ]]; then
    log_info "Waiting for IAP service identity operation (${op_name}) to finish..."
    local attempt
    for attempt in $(seq 1 30); do
      local poll_resp
      poll_resp="$(curl -sS \
        -H "Authorization: Bearer ${token}" \
        -H "X-Goog-User-Project: ${project_id}" \
        "https://serviceusage.googleapis.com/v1/${op_name}")"
      if printf '%s' "${poll_resp}" | python3 -c 'import json, sys; d=json.load(sys.stdin); sys.exit(0 if d.get("done") else 1)' 2>/dev/null; then
        break
      fi
      sleep 2
    done
  fi

  log_ok "IAP service identity ready: ${iap_sa}"
}

# Create, undelete, or update a minimal project-level custom IAM role.
ensure_custom_role() {
  local project_id="$1"
  local role_id="$2"
  local title="$3"
  local description="$4"
  local permissions_csv="$5"
  local role_name="projects/${project_id}/roles/${role_id}"

  log_info "Ensuring least-privilege custom IAM role '${role_id}' (${permissions_csv})..."
  local describe_out describe_err describe_rc=0
  describe_err="$(mktemp)"
  describe_out="$(gcloud iam roles describe "${role_id}" \
    --project="${project_id}" \
    --format='json(deleted,includedPermissions)' 2>"${describe_err}")" || describe_rc=$?

  if [[ ${describe_rc} -ne 0 ]]; then
    if grep -qiE 'NOT_FOUND|was not found|does not exist' "${describe_err}"; then
      rm -f "${describe_err}"
      run_cmd gcloud iam roles create "${role_id}" \
        --project="${project_id}" \
        --title="${title}" \
        --description="${description}" \
        --permissions="${permissions_csv}" \
        --stage=GA >/dev/null
      log_done "Created custom role: ${role_name} (${permissions_csv})"
      return 0
    fi
    echo "ERROR: Failed to inspect custom role '${role_id}':" >&2
    cat "${describe_err}" >&2
    rm -f "${describe_err}"
    return 1
  fi
  rm -f "${describe_err}"

  local is_deleted perms_match
  is_deleted="$(printf '%s' "${describe_out}" | python3 -c 'import json, sys; d=json.load(sys.stdin); print("true" if d.get("deleted") else "false")')"
  perms_match="$(printf '%s' "${describe_out}" | python3 -c '
import json, sys
d = json.load(sys.stdin)
actual = sorted(d.get("includedPermissions") or [])
wanted = sorted(p.strip() for p in sys.argv[1].split(",") if p.strip())
print("true" if actual == wanted else "false")
' "${permissions_csv}")"

  if [[ "${is_deleted}" == "true" ]]; then
    log_info "Custom role '${role_id}' is in GCP 7-day soft-delete state; restoring it..."
    run_cmd gcloud iam roles undelete "${role_id}" --project="${project_id}" >/dev/null
    perms_match="false"
  fi

  if [[ "${perms_match}" == "true" ]]; then
    log_ok "Custom role already configured: ${role_name} (${permissions_csv})"
  else
    run_cmd gcloud iam roles update "${role_id}" \
      --project="${project_id}" \
      --title="${title}" \
      --description="${description}" \
      --permissions="${permissions_csv}" \
      --stage=GA >/dev/null
    log_done "Updated custom role: ${role_name} (${permissions_csv})"
  fi
}

ensure_service_account() {
  local project_id="$1"
  local sa_id="$2"
  local display_name="$3"
  local description="$4"
  local sa_email
  sa_email="$(sa_email_for "${project_id}" "${sa_id}")"

  log_info "Ensuring dedicated service account '${sa_email}' (${display_name})..."
  local err_file rc=0
  err_file="$(mktemp)"
  gcloud iam service-accounts describe "${sa_email}" \
    --project="${project_id}" \
    --format='value(email)' >/dev/null 2>"${err_file}" || rc=$?

  if [[ ${rc} -eq 0 ]]; then
    rm -f "${err_file}"
    log_ok "Service account already exists: ${sa_email}"
    return 0
  fi

  if ! grep -qiE 'NOT_FOUND|does not exist|Unknown service account' "${err_file}"; then
    echo "ERROR: Failed to inspect service account '${sa_email}':" >&2
    cat "${err_file}" >&2
    rm -f "${err_file}"
    return 1
  fi
  rm -f "${err_file}"

  run_cmd gcloud iam service-accounts create "${sa_id}" \
    --project="${project_id}" \
    --display-name="${display_name}" \
    --description="${description}"

  # Wait briefly for newly created service account propagation before binding IAM.
  local attempt
  for attempt in $(seq 1 15); do
    if gcloud iam service-accounts describe "${sa_email}" \
      --project="${project_id}" --format='value(email)' >/dev/null 2>&1; then
      break
    fi
    sleep 2
  done
  log_done "Created service account: ${sa_email}"
}

ensure_project_iam_binding() {
  local project_id="$1"
  local member="$2"
  local role="$3"
  local reason="${4:-}"

  local already_present
  already_present="$(gcloud projects get-iam-policy "${project_id}" --format=json \
    | python3 -c '
import json, sys
role, member = sys.argv[1], sys.argv[2]
for b in json.load(sys.stdin).get("bindings") or []:
    if b.get("role") == role and not b.get("condition") and member in (b.get("members") or []):
        print("true")
        sys.exit(0)
print("false")
' "${role}" "${member}")"

  if [[ "${already_present}" == "true" ]]; then
    log_ok "IAM binding already present: ${member} -> ${role}${reason:+ (${reason})}"
    return 0
  fi

  log_info "Granting ${role} to ${member}${reason:+ (${reason})}..."
  log_cmd "gcloud projects add-iam-policy-binding ${project_id} --member='${member}' --role='${role}' --condition=None"
  gcloud projects add-iam-policy-binding "${project_id}" \
    --member="${member}" \
    --role="${role}" \
    --condition=None >/dev/null
  log_done "Granted ${role} to ${member}"
}

# Remove every project-level IAM binding for a specific member (serviceAccount:
# or principal://) so deleting an SA or Agent Runtime leaves zero orphaned entries.
remove_all_project_iam_bindings_for_member() {
  local project_id="$1"
  local member="$2"
  local dry_run="${3:-false}"

  local roles
  roles="$(gcloud projects get-iam-policy "${project_id}" \
    --flatten='bindings[].members' \
    --filter="bindings.members=${member}" \
    --format='value(bindings.role)' | sort -u)"

  if [[ -z "${roles}" ]]; then
    log_ok "No project IAM bindings found for ${member}"
    return 0
  fi

  local role
  while IFS= read -r role; do
    [[ -z "${role}" ]] && continue
    if [[ "${dry_run}" == "true" ]]; then
      log_info "[dry-run] Would remove project IAM binding: ${member} -> ${role}"
    else
      log_info "Removing project IAM binding: ${member} -> ${role}..."
      log_cmd "gcloud projects remove-iam-policy-binding ${project_id} --member='${member}' --role='${role}' --all"
      gcloud projects remove-iam-policy-binding "${project_id}" \
        --member="${member}" \
        --role="${role}" \
        --all >/dev/null
      log_done "Removed ${role} from ${member}"
    fi
  done <<< "${roles}"
}

read_metadata_engine_id() {
  local agent_dir="$1"
  local meta_file="${agent_dir}/deployment_metadata.json"
  if [[ ! -f "${meta_file}" ]]; then
    return 0
  fi
  python3 -c "import json, sys; d=json.load(open(sys.argv[1])); print(d.get('remote_agent_runtime_id') or d.get('remote_agent_engine_id') or '')" "${meta_file}" 2>/dev/null || true
}

fetch_agent_engine_json() {
  local resource_name="$1"
  if [[ -z "${resource_name}" ]]; then
    return 1
  fi
  local region
  region="$(python3 -c 'import re, sys; m=re.search(r"/locations/([^/]+)/", sys.argv[1]); print(m.group(1) if m else "")' "${resource_name}")"
  if [[ -z "${region}" ]]; then
    return 1
  fi
  local token
  token="$(get_gcloud_access_token)" || return 1
  local resp_file http_code
  resp_file="$(mktemp)"
  http_code="$(curl -sS -o "${resp_file}" -w '%{http_code}' \
    -H "Authorization: Bearer ${token}" \
    "https://${region}-aiplatform.googleapis.com/v1beta1/${resource_name}")"
  if [[ "${http_code}" != "200" ]]; then
    rm -f "${resp_file}"
    return 1
  fi
  cat "${resp_file}"
  rm -f "${resp_file}"
}

agent_engine_exists() {
  local resource_name="$1"
  fetch_agent_engine_json "${resource_name}" >/dev/null 2>&1
}

# Returns 0 only when the ReasoningEngine already has deployed agent code/image
# (false for a bare pre-created SPIFFE Agent Identity shell).
agent_engine_has_deployment() {
  local resource_name="$1"
  local body
  body="$(fetch_agent_engine_json "${resource_name}")" || return 1
  printf '%s' "${body}" | python3 -c '
import json, sys
spec = (json.load(sys.stdin).get("spec") or {})
has_code = bool(spec.get("sourceCodeSpec") or spec.get("packageSpec") or spec.get("containerSpec"))
sys.exit(0 if has_code else 1)
'
}

get_agent_engine_effective_identity() {
  local resource_name="$1"
  local body
  body="$(fetch_agent_engine_json "${resource_name}")" || return 1
  printf '%s' "${body}" | python3 -c '
import json, sys
spec = (json.load(sys.stdin).get("spec") or {})
print(spec.get("effectiveIdentity") or "")
'
}

find_agent_engine_by_display_name() {
  local project_id="$1"
  local region="$2"
  local display_name="$3"
  local token
  token="$(get_gcloud_access_token)" || return 0
  curl -sS \
    -H "Authorization: Bearer ${token}" \
    "https://${region}-aiplatform.googleapis.com/v1beta1/projects/${project_id}/locations/${region}/reasoningEngines" \
    | python3 -c '
import json, sys
target = sys.argv[1]
data = json.load(sys.stdin)
engines = data.get("reasoningEngines") or []
matches = [e for e in engines if e.get("displayName") == target]
if matches:
    matches.sort(key=lambda e: e.get("updateTime") or e.get("createTime") or "", reverse=True)
    print(matches[0].get("name", ""))
' "${display_name}" 2>/dev/null || true
}

# List all ReasoningEngine resource names matching an exact displayName.
list_agent_engines_by_display_name() {
  local project_id="$1"
  local region="$2"
  local display_name="$3"
  local token
  token="$(get_gcloud_access_token)" || return 0
  curl -sS \
    -H "Authorization: Bearer ${token}" \
    "https://${region}-aiplatform.googleapis.com/v1beta1/projects/${project_id}/locations/${region}/reasoningEngines" \
    | python3 -c '
import json, sys
target = sys.argv[1]
data = json.load(sys.stdin)
for e in data.get("reasoningEngines") or []:
    if e.get("displayName") == target and e.get("name"):
        print(e["name"])
' "${display_name}" 2>/dev/null || true
}

# Pre-create an empty Gemini Platform Agent Runtime with SPIFFE Agent Identity
# (identityType=AGENT_IDENTITY) and grant ONLY least-privilege IAM roles to its
# principal://<effectiveIdentity> (never roles/aiplatform.user).
# Echoes the resolved ReasoningEngine resource name on stdout.
ensure_spiffe_agent_runtime() {
  local project_id="$1"
  local region="$2"
  local display_name="$3"
  local model_role="projects/${project_id}/roles/${SGB7000_AGENT_MODEL_ROLE_ID}"

  log_info "Checking for existing Gemini Platform Agent Runtime '${display_name}' in ${project_id}/${region}..."
  local resource_name
  resource_name="$(find_agent_engine_by_display_name "${project_id}" "${region}" "${display_name}")"

  if [[ -n "${resource_name}" ]]; then
    log_ok "Agent Runtime '${display_name}' already exists: ${resource_name}"
  else
    log_info "Pre-creating bare SPIFFE Agent Runtime '${display_name}' (identityType=AGENT_IDENTITY) so least-privilege IAM is granted before deploying code..."
    log_cmd "POST https://${region}-aiplatform.googleapis.com/v1beta1/projects/${project_id}/locations/${region}/reasoningEngines (displayName=${display_name}, identityType=AGENT_IDENTITY)"

    local token resp_file http_code
    token="$(get_gcloud_access_token)"
    resp_file="$(mktemp)"
    http_code="$(curl -sS -o "${resp_file}" -w '%{http_code}' \
      -X POST \
      -H "Authorization: Bearer ${token}" \
      -H "Content-Type: application/json" \
      -d "{\"displayName\":\"${display_name}\",\"spec\":{\"identityType\":\"AGENT_IDENTITY\"}}" \
      "https://${region}-aiplatform.googleapis.com/v1beta1/projects/${project_id}/locations/${region}/reasoningEngines")"

    if [[ "${http_code}" != "200" ]]; then
      echo "ERROR: Failed to pre-create SPIFFE Agent Runtime '${display_name}' (HTTP ${http_code}):" >&2
      cat "${resp_file}" >&2
      rm -f "${resp_file}"
      return 1
    fi

    local op_name op_done
    op_name="$(python3 -c 'import json, sys; d=json.load(open(sys.argv[1])); print(d.get("name", ""))' "${resp_file}")"
    op_done="$(python3 -c 'import json, sys; d=json.load(open(sys.argv[1])); print("true" if d.get("done") else "false")' "${resp_file}")"

    if [[ "${op_done}" == "true" ]]; then
      resource_name="$(python3 -c 'import json, sys; d=json.load(open(sys.argv[1])); print((d.get("response") or {}).get("name") or d.get("name", ""))' "${resp_file}")"
      rm -f "${resp_file}"
    else
      rm -f "${resp_file}"
      log_info "Waiting for bare SPIFFE Agent Runtime creation operation (${op_name})..."
      local attempt poll_file
      poll_file="$(mktemp)"
      for attempt in $(seq 1 60); do
        curl -sS \
          -H "Authorization: Bearer ${token}" \
          "https://${region}-aiplatform.googleapis.com/v1beta1/${op_name}" > "${poll_file}"
        local status
        status="$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
if d.get("error"):
    print("ERROR:" + json.dumps(d["error"]))
elif d.get("done"):
    print("DONE:" + ((d.get("response") or {}).get("name") or ""))
else:
    print("PENDING")
' "${poll_file}")"
        if [[ "${status}" == ERROR:* ]]; then
          echo "ERROR: Bare SPIFFE Agent Runtime creation failed: ${status#ERROR:}" >&2
          rm -f "${poll_file}"
          return 1
        elif [[ "${status}" == DONE:* ]]; then
          resource_name="${status#DONE:}"
          break
        fi
        sleep 2
      done
      rm -f "${poll_file}"
    fi

    if [[ -z "${resource_name}" ]]; then
      resource_name="$(find_agent_engine_by_display_name "${project_id}" "${region}" "${display_name}")"
    fi
    if [[ -z "${resource_name}" ]]; then
      echo "ERROR: Could not resolve resource name after creating Agent Runtime '${display_name}'." >&2
      return 1
    fi
    log_done "Pre-created bare SPIFFE Agent Runtime: ${resource_name}"
  fi

  local effective_identity
  effective_identity="$(get_agent_engine_effective_identity "${resource_name}" || true)"
  if [[ -z "${effective_identity}" ]]; then
    log_warn "Agent Runtime '${display_name}' (${resource_name}) has no spec.effectiveIdentity yet."
    echo "${resource_name}"
    return 0
  fi

  if [[ "${effective_identity}" != agents.global.* && "${effective_identity}" != *".system.id.goog/"* ]]; then
    log_warn "Existing Agent Runtime '${display_name}' runs with legacy service account '${effective_identity}' instead of SPIFFE Agent Identity."
    log_warn "To migrate to least-privilege SPIFFE Agent Identity, run './deploy/teardown.sh' first and redeploy."
    echo "${resource_name}"
    return 0
  fi

  local principal="principal://${effective_identity}"
  log_info "Configuring least-privilege IAM for SPIFFE Agent Identity principal (zero roles/aiplatform.user): ${principal}"
  ensure_project_iam_binding "${project_id}" "${principal}" "${model_role}" "Gemini model inference only (aiplatform.endpoints.predict)"
  ensure_project_iam_binding "${project_id}" "${principal}" "roles/serviceusage.serviceUsageConsumer" "Consume enabled Google Cloud APIs"
  ensure_project_iam_binding "${project_id}" "${principal}" "roles/logging.logWriter" "Write agent runtime logs"
  ensure_project_iam_binding "${project_id}" "${principal}" "roles/cloudtrace.agent" "Export Cloud Trace spans"
  ensure_project_iam_binding "${project_id}" "${principal}" "roles/monitoring.metricWriter" "Export agent runtime metrics"

  echo "${resource_name}"
}

# Deploy or reuse an ADK agent on Gemini Platform Agent Runtime.
# When a pre-created bare SPIFFE runtime exists (from setup-prereqs.sh),
# updates it in place with --agent-identity and explicit sizing flags so
# google-agents-cli skips its default roles/aiplatform.user auto-grant.
# Echoes the resolved ReasoningEngine resource name on stdout (logs go to stderr).
deploy_or_reuse_agent() {
  local agent_dir="$1"
  local project_id="$2"
  local region="$3"
  local agent_name="$4"
  local env_vars="$5"
  local agent_identity="${6:-true}"
  local force_deploy="${7:-false}"
  local update_in_place="${8:-false}"

  local existing_id=""
  existing_id="$(read_metadata_engine_id "${agent_dir}")"
  if [[ -n "${existing_id}" ]] && agent_engine_exists "${existing_id}"; then
    if agent_engine_has_deployment "${existing_id}"; then
      if [[ "${force_deploy}" != "true" && "${update_in_place}" != "true" ]]; then
        log_ok "Reusing deployed Agent Runtime '${agent_name}': ${existing_id}"
        echo "${existing_id}"
        return 0
      fi
    else
      log_info "Recorded Agent Runtime ${existing_id} is a pre-configured bare SPIFFE shell; deploying ADK code into it..."
    fi
  elif [[ -n "${existing_id}" ]]; then
    log_info "Recorded engine ${existing_id} no longer exists; clearing stale deployment_metadata.json."
    rm -f "${agent_dir}/deployment_metadata.json" "${agent_dir}/deployment_metadata.json.lock"
    existing_id=""
  fi

  if [[ -z "${existing_id}" ]]; then
    local discovered_id=""
    discovered_id="$(find_agent_engine_by_display_name "${project_id}" "${region}" "${agent_name}")"
    if [[ -n "${discovered_id}" ]]; then
      if agent_engine_has_deployment "${discovered_id}" && [[ "${force_deploy}" != "true" && "${update_in_place}" != "true" ]]; then
        log_ok "Found existing deployed Agent Runtime '${agent_name}': ${discovered_id} (reusing; set FORCE_AGENT_DEPLOY=true to redeploy)"
        echo "${discovered_id}"
        return 0
      fi
      # Seed deployment_metadata.json so google-agents-cli updates this exact
      # pre-configured runtime in place instead of creating a duplicate.
      python3 -c '
import json, sys
with open(sys.argv[1], "w", encoding="utf-8") as fh:
    json.dump({"remote_agent_runtime_id": sys.argv[2]}, fh, indent=2)
' "${agent_dir}/deployment_metadata.json" "${discovered_id}"
      if agent_engine_has_deployment "${discovered_id}"; then
        log_info "Updating existing Agent Runtime '${agent_name}' in place: ${discovered_id}"
      else
        log_info "Deploying ADK code into pre-configured bare SPIFFE runtime '${agent_name}': ${discovered_id}"
      fi
    fi
  fi

  local identity_flag="--no-agent-identity"
  if [[ "${agent_identity}" == "true" ]]; then
    identity_flag="--agent-identity"
  fi

  # Resolve Agent Runtime sizing lazily after load_dotenv_preserving_cli so
  # CLI overrides > .env values > conservative defaults all work as documented.
  local agent_cpu="${AGENT_CPU:-1}"
  local agent_memory="${AGENT_MEMORY:-4Gi}"
  local agent_min_instances="${AGENT_MIN_INSTANCES:-0}"
  local agent_max_instances="${AGENT_MAX_INSTANCES:-10}"
  local agent_concurrency="${AGENT_CONCURRENCY:-8}"

  log_info "Running google-agents-cli deploy for '${agent_name}' (${identity_flag}, cpu=${agent_cpu}, memory=${agent_memory}, min=${agent_min_instances}, max=${agent_max_instances}, concurrency=${agent_concurrency})..."
  log_cmd "(cd ${agent_dir} && uvx google-agents-cli deploy --project ${project_id} --region ${region} --deployment-target agent_runtime --service-name ${agent_name} --env-vars '${env_vars}' ${identity_flag} --cpu ${agent_cpu} --memory ${agent_memory} --min-instances ${agent_min_instances} --max-instances ${agent_max_instances} --concurrency ${agent_concurrency} --no-confirm-project)"
  (
    cd "${agent_dir}" && \
    uvx google-agents-cli deploy \
      --project "${project_id}" \
      --region "${region}" \
      --deployment-target agent_runtime \
      --service-name "${agent_name}" \
      --env-vars "${env_vars}" \
      "${identity_flag}" \
      --cpu "${agent_cpu}" \
      --memory "${agent_memory}" \
      --min-instances "${agent_min_instances}" \
      --max-instances "${agent_max_instances}" \
      --concurrency "${agent_concurrency}" \
      --no-confirm-project >&2
  ) || {
    echo "ERROR: google-agents-cli deploy failed for '${agent_name}'." >&2
    return 1
  }

  local resolved_id
  resolved_id="$(read_metadata_engine_id "${agent_dir}")"
  if [[ -z "${resolved_id}" ]]; then
    echo "ERROR: Failed to read remote_agent_runtime_id from ${agent_dir}/deployment_metadata.json." >&2
    return 1
  fi
  echo "${resolved_id}"
}

get_cloud_run_image() {
  local project_id="$1"
  local region="$2"
  local service_name="$3"
  local err_file out rc=0
  err_file="$(mktemp)"
  out="$(gcloud run services describe "${service_name}" \
    --project="${project_id}" \
    --region="${region}" \
    --format='value(spec.template.spec.containers[0].image)' 2>"${err_file}")" || rc=$?

  if [[ ${rc} -eq 0 ]]; then
    rm -f "${err_file}"
    echo "${out}"
    return 0
  fi

  if grep -qiE 'NOT_FOUND|Cannot find service|could not be found' "${err_file}"; then
    rm -f "${err_file}"
    return 0
  fi

  echo "ERROR: Failed to inspect Cloud Run service '${service_name}' in ${project_id}/${region}:" >&2
  cat "${err_file}" >&2
  rm -f "${err_file}"
  return 1
}

get_cloud_run_url() {
  local project_id="$1"
  local region="$2"
  local service_name="$3"
  gcloud run services describe "${service_name}" \
    --project="${project_id}" \
    --region="${region}" \
    --format='value(status.url)'
}

get_cloud_run_sa() {
  local project_id="$1"
  local project_number="$2"
  local region="$3"
  local service_name="$4"
  local err_file sa rc=0
  err_file="$(mktemp)"
  sa="$(gcloud run services describe "${service_name}" \
    --project="${project_id}" \
    --region="${region}" \
    --format='value(spec.template.spec.serviceAccountName)' 2>"${err_file}")" || rc=$?

  if [[ ${rc} -ne 0 ]]; then
    if ! grep -qiE 'NOT_FOUND|Cannot find service|could not be found' "${err_file}"; then
      echo "ERROR: Failed to inspect service account for Cloud Run service '${service_name}':" >&2
      cat "${err_file}" >&2
      rm -f "${err_file}"
      return 1
    fi
    sa=""
  fi
  rm -f "${err_file}"

  if [[ -z "${sa}" ]]; then
    sa="${project_number}-compute@developer.gserviceaccount.com"
  fi
  echo "${sa}"
}

# Grant the 1-permission custom Agent Runtime invoker role
# (aiplatform.reasoningEngines.query) scoped directly to the target
# ReasoningEngine resource via v1beta1 :setIamPolicy (falling back to project
# binding only if per-resource IAM is unsupported in the target environment).
grant_agent_runtime_invoker() {
  local project_id="$1"
  local service_account="$2"
  local resource_name="${3:-}"
  local role="projects/${project_id}/roles/${SGB7000_AGENT_INVOKER_ROLE_ID}"
  local member="serviceAccount:${service_account}"

  if [[ -z "${resource_name}" ]]; then
    ensure_project_iam_binding "${project_id}" "${member}" "${role}" "Query Gemini Platform Agent Runtime"
    return 0
  fi

  local region
  region="$(python3 -c 'import re, sys; m=re.search(r"/locations/([^/]+)/", sys.argv[1]); print(m.group(1) if m else "")' "${resource_name}")"
  local token
  token="$(get_gcloud_access_token)"

  log_info "Granting least-privilege ${role} (aiplatform.reasoningEngines.query) to ${member} on ${resource_name}..."
  log_cmd "POST https://${region}-aiplatform.googleapis.com/v1beta1/${resource_name}:getIamPolicy + :setIamPolicy"

  local get_file get_code
  get_file="$(mktemp)"
  get_code="$(curl -sS -o "${get_file}" -w '%{http_code}' \
    -X POST \
    -H "Authorization: Bearer ${token}" \
    -H "Content-Type: application/json" \
    -d '{}' \
    "https://${region}-aiplatform.googleapis.com/v1beta1/${resource_name}:getIamPolicy")"

  if [[ "${get_code}" != "200" ]]; then
    log_warn "Per-resource :getIamPolicy returned HTTP ${get_code}; falling back to project-scoped binding for ${role}."
    rm -f "${get_file}"
    ensure_project_iam_binding "${project_id}" "${member}" "${role}" "Query Gemini Platform Agent Runtime"
    return 0
  fi

  local updated_policy
  updated_policy="$(python3 -c '
import json, sys
policy = json.load(open(sys.argv[1]))
role = sys.argv[2]
member = sys.argv[3]
bindings = policy.setdefault("bindings", [])
for b in bindings:
    if b.get("role") == role and not b.get("condition"):
        members = b.setdefault("members", [])
        if member in members:
            print("UNCHANGED")
            sys.exit(0)
        members.append(member)
        print(json.dumps({"policy": policy}))
        sys.exit(0)
bindings.append({"role": role, "members": [member]})
print(json.dumps({"policy": policy}))
' "${get_file}" "${role}" "${member}")"
  rm -f "${get_file}"

  if [[ "${updated_policy}" == "UNCHANGED" ]]; then
    log_ok "Per-resource IAM binding already present: ${member} -> ${role} on ${resource_name}"
    return 0
  fi

  local set_file set_code
  set_file="$(mktemp)"
  set_code="$(curl -sS -o "${set_file}" -w '%{http_code}' \
    -X POST \
    -H "Authorization: Bearer ${token}" \
    -H "Content-Type: application/json" \
    -d "${updated_policy}" \
    "https://${region}-aiplatform.googleapis.com/v1beta1/${resource_name}:setIamPolicy")"

  if [[ "${set_code}" == "200" ]]; then
    rm -f "${set_file}"
    log_done "Granted per-resource ${role} to ${member} on ${resource_name}"
    return 0
  fi

  log_warn "Per-resource :setIamPolicy returned HTTP ${set_code} ($(cat "${set_file}")); falling back to project-scoped binding for ${role}."
  rm -f "${set_file}"
  ensure_project_iam_binding "${project_id}" "${member}" "${role}" "Query Gemini Platform Agent Runtime"
}

configure_iap_frontend() {
  local project_id="$1"
  local project_number="$2"
  local region="$3"
  local service_name="$4"
  local org_domain="$5"

  log_info "Granting roles/run.invoker on ${service_name} to IAP service agent (service-${project_number}@gcp-sa-iap.iam.gserviceaccount.com)..."
  log_cmd "gcloud run services add-iam-policy-binding ${service_name} --project=${project_id} --region=${region} --member=serviceAccount:service-${project_number}@gcp-sa-iap.iam.gserviceaccount.com --role=roles/run.invoker"
  gcloud run services add-iam-policy-binding "${service_name}" \
    --project="${project_id}" \
    --region="${region}" \
    --member="serviceAccount:service-${project_number}@gcp-sa-iap.iam.gserviceaccount.com" \
    --role="roles/run.invoker" >/dev/null

  log_info "Restricting IAP access on ${service_name} to domain:${org_domain}..."
  log_cmd "gcloud iap web add-iam-policy-binding --project=${project_id} --region=${region} --resource-type=cloud-run --service=${service_name} --member=domain:${org_domain} --role=roles/iap.httpsResourceAccessor"
  gcloud iap web add-iam-policy-binding \
    --project="${project_id}" \
    --region="${region}" \
    --resource-type=cloud-run \
    --service="${service_name}" \
    --member="domain:${org_domain}" \
    --role="roles/iap.httpsResourceAccessor" >/dev/null

  log_info "Configuring IAP allowedDomainsSettings for ${service_name} (prevents Error 53 on both *.run.app URLs)..."
  local run_hosts
  run_hosts="$(gcloud run services describe "${service_name}" \
    --project="${project_id}" \
    --region="${region}" \
    --format="value(metadata.annotations.'run.googleapis.com/urls')" \
    | tr -d '[]"' | tr ',' '\n' | sed 's|https://||g' | sed '/^$/d')"
  local settings_file
  settings_file="$(mktemp)"
  {
    echo "accessSettings:"
    echo "  allowedDomainsSettings:"
    echo "    domains:"
    for host in ${run_hosts}; do
      echo "    - ${host}"
    done
    echo "    enable: true"
  } > "${settings_file}"
  log_cmd "gcloud iap settings set <allowedDomainsSettings> --project=${project_id} --resource-type=cloud-run --service=${service_name} --region=${region}"
  gcloud iap settings set "${settings_file}" \
    --project="${project_id}" \
    --resource-type=cloud-run \
    --service="${service_name}" \
    --region="${region}" >/dev/null
  rm -f "${settings_file}"
  log_done "IAP configured for ${service_name} (allowed domains: $(echo "${run_hosts}" | tr '\n' ' '))"
}

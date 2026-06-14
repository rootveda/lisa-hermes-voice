#!/usr/bin/env bash
# Detect Hermes Workspace + read-only Hermes profile state (never modifies YAML).
set -euo pipefail
_LISA_DETECT_HERMES_LOADED=1
_LISA_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Returns 0 if path looks like a Hermes Workspace source tree.
lisa_is_hermes_workspace_dir() {
  local dir="${1%/}"
  [ -n "${dir}" ] || return 1
  [ -d "${dir}" ] || return 1
  [ -f "${dir}/package.json" ] || return 1
  [ -f "${dir}/src/screens/chat/components/chat-composer.tsx" ] || return 1
  [ -d "${dir}/src" ] || return 1
  return 0
}

lisa_find_hermes_workspace_candidates() {
  local seen="" dir

  _emit() {
    local p="${1%/}"
    lisa_is_hermes_workspace_dir "${p}" || return 0
    case " ${seen} " in
      *" ${p} "*) return 0 ;;
    esac
    seen="${seen} ${p}"
    printf '%s\n' "${p}"
  }

  if [ -n "${HERMES_WORKSPACE_DIR:-}" ]; then
    _emit "${HERMES_WORKSPACE_DIR}"
  fi

  for dir in \
    "${HOME}/hermes-workspace" \
    "${HOME}/Documents/hermes-workspace" \
    "${HOME}/Projects/hermes-workspace" \
    "${HOME}/src/hermes-workspace" \
    ; do
    _emit "${dir}"
  done

  if [ -n "${LISA_BUNDLE_DIR:-}" ]; then
    _emit "${LISA_BUNDLE_DIR}/third_party/hermes-workspace"
  fi
}

lisa_resolve_hermes_workspace() {
  local candidates count
  candidates="$(lisa_find_hermes_workspace_candidates || true)"
  count="$(printf '%s\n' "${candidates}" | sed '/^$/d' | wc -l)"
  if [ "${count}" -eq 1 ]; then
    printf '%s\n' "${candidates}" | head -1
    return 0
  fi
  if [ -n "${HERMES_WORKSPACE_DIR:-}" ] && lisa_is_hermes_workspace_dir "${HERMES_WORKSPACE_DIR}"; then
    printf '%s\n' "${HERMES_WORKSPACE_DIR}"
    return 0
  fi
  return 1
}

lisa_hermes_workspace_http_up() {
  local host="${HERMES_WORKSPACE_HOST:-127.0.0.1}"
  local port="${HERMES_WORKSPACE_HOST_PORT:-13000}"
  curl -sf --connect-timeout 2 --max-time 4 "http://${host}:${port}/" >/dev/null 2>&1
}

lisa_hermes_gateway_up() {
  local port="${HERMES_GATEWAY_HOST_PORT:-8642}"
  curl -sf --connect-timeout 2 --max-time 4 "http://127.0.0.1:${port}/health" >/dev/null 2>&1
}

lisa_hermes_active_profile_name() {
  local hermes_home="${HERMES_HOME:-${HOME}/.hermes}"
  local active=""
  if [ -f "${hermes_home}/active_profile" ]; then
    active="$(tr -d '[:space:]' <"${hermes_home}/active_profile" 2>/dev/null || true)"
    if [ -n "${active}" ] && [ -d "${hermes_home}/profiles/${active}" ]; then
      printf '%s\n' "${active}"
      return 0
    fi
  fi
  if [ -d "${hermes_home}/profiles/default" ]; then
    printf 'default\n'
    return 0
  fi
  return 1
}

lisa_hermes_config_path() {
  local hermes_home="${HERMES_HOME:-${HOME}/.hermes}"
  local p active
  if command -v hermes >/dev/null 2>&1 && hermes --version >/dev/null 2>&1; then
    p="$(hermes config path 2>/dev/null | tr -d '[:space:]' || true)"
    if [ -n "${p}" ] && [ -f "${p}" ]; then
      printf '%s\n' "${p}"
      return 0
    fi
  fi
  if active="$(lisa_hermes_active_profile_name 2>/dev/null || true)" && [ -n "${active}" ]; then
    if [ -f "${hermes_home}/profiles/${active}/config.yaml" ]; then
      printf '%s\n' "${hermes_home}/profiles/${active}/config.yaml"
      return 0
    fi
  fi
  if [ -f "${hermes_home}/config.yaml" ]; then
    printf '%s\n' "${hermes_home}/config.yaml"
    return 0
  fi
  return 1
}

lisa_hermes_profile_env_path() {
  local hermes_home="${HERMES_HOME:-${HOME}/.hermes}"
  local active f
  if command -v hermes >/dev/null 2>&1 && hermes --version >/dev/null 2>&1; then
    f="$(hermes config env-path 2>/dev/null | tr -d '[:space:]' || true)"
    if [ -n "${f}" ] && [ -f "${f}" ]; then
      printf '%s\n' "${f}"
      return 0
    fi
  fi
  if active="$(lisa_hermes_active_profile_name 2>/dev/null || true)" && [ -n "${active}" ]; then
    f="${hermes_home}/profiles/${active}/.env"
    if [ -f "${f}" ]; then
      printf '%s\n' "${f}"
      return 0
    fi
  fi
  if [ -f "${hermes_home}/profiles/default/.env" ]; then
    printf '%s\n' "${hermes_home}/profiles/default/.env"
    return 0
  fi
  if [ -f "${hermes_home}/.env" ]; then
    printf '%s\n' "${hermes_home}/.env"
    return 0
  fi
  return 1
}

# Read-only: raw model field from active profile config.yaml (may be provider/id or tag).
lisa_hermes_profile_model() {
  local cfg=""
  cfg="$(lisa_hermes_config_path 2>/dev/null || true)"
  [ -n "${cfg}" ] && [ -f "${cfg}" ] || return 1
  python3 "${_LISA_LIB_DIR}/parse-hermes-model.py" read "${cfg}" 2>/dev/null || return 1
}

# Read-only: Workspace send-stream model id (e.g. ollama/gemma4:e2b-gpu-32k).
lisa_hermes_profile_workspace_model() {
  local cfg raw=""
  cfg="$(lisa_hermes_config_path 2>/dev/null || true)"
  [ -n "${cfg}" ] && [ -f "${cfg}" ] || return 1
  raw="$(lisa_hermes_profile_model 2>/dev/null || true)"
  [ -n "${raw}" ] || return 1
  python3 "${_LISA_LIB_DIR}/parse-hermes-model.py" workspace-id "${raw}" 2>/dev/null || return 1
}

# Read-only: Ollama tag from Hermes config when it is a local model (ignores cloud providers).
lisa_hermes_profile_ollama_tag() {
  local ws_id="" tag=""
  ws_id="$(lisa_hermes_profile_workspace_model 2>/dev/null || true)"
  [ -n "${ws_id}" ] || return 1
  case "${ws_id}" in
    ollama/*) tag="${ws_id#ollama/}" ;;
    */*) return 1 ;;
    *) tag="${ws_id}" ;;
  esac
  [ -n "${tag}" ] || return 1
  lisa_ollama_tag_over_20b "${tag}" && return 1
  printf '%s' "${tag}"
}

# True when Hermes config points at a local Ollama tag that is already on disk.
lisa_hermes_has_local_ollama_model() {
  local tag=""
  tag="$(lisa_hermes_profile_ollama_tag 2>/dev/null || true)"
  [ -n "${tag}" ] || return 1
  command -v ollama >/dev/null 2>&1 || return 1
  ollama list 2>/dev/null | awk 'NR>1 {print $1}' | grep -qx "${tag}"
}

# True when Lisa can use an existing local Ollama model without pulling a new one.
lisa_has_usable_local_llm() {
  # shellcheck source=gpu-detect.sh
  source "${_LISA_LIB_DIR}/gpu-detect.sh"
  lisa_pick_installed_ollama_model >/dev/null 2>&1 && return 0
  lisa_hermes_has_local_ollama_model && return 0
  return 1
}

# True when profile config names any model (read-only probe; Lisa ignores cloud-only entries).
lisa_hermes_profile_has_llm() {
  lisa_hermes_profile_model >/dev/null 2>&1
}

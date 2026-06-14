#!/usr/bin/env bash
# Install Hermes agent CLI (Nous upstream) and enable API gateway for Workspace.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/detect-hermes.sh
source "${SCRIPT_DIR}/lib/detect-hermes.sh"
# shellcheck source=lib/network-detect.sh
source "${SCRIPT_DIR}/lib/network-detect.sh"

NOUS_INSTALLER_URL="${NOUS_INSTALLER_URL:-https://raw.githubusercontent.com/NousResearch/hermes-agent/main/scripts/install.sh}"
GATEWAY_PORT="${HERMES_GATEWAY_HOST_PORT:-8642}"
HERMES_HOME="${HERMES_HOME:-${HOME}/.hermes}"

_ensure_path() {
  local candidate="$1"
  case ":${PATH}:" in
    *":${candidate}:"*) ;;
    *) export PATH="${candidate}:${PATH}" ;;
  esac
}

_normalize_hermes_profiles() {
  local prof_root="${HERMES_HOME}/profiles"
  local ap_file="${HERMES_HOME}/active_profile"
  local active=""

  [ -d "${prof_root}" ] || return 0

  if [ -d "${prof_root}/Lisa" ] && [ ! -e "${prof_root}/lisa" ]; then
    mv "${prof_root}/Lisa" "${prof_root}/lisa"
    echo "  normalized Hermes profile: Lisa → lisa"
    if [ -f "${ap_file}" ]; then
      active="$(tr -d '[:space:]' <"${ap_file}" 2>/dev/null || true)"
      if [ "${active}" = "Lisa" ]; then
        printf 'lisa\n' >"${ap_file}"
      fi
    fi
  fi
}

_ensure_hermes_profile() {
  local prof_root="${HERMES_HOME}/profiles"
  local ap_file="${HERMES_HOME}/active_profile"
  local entry has_any=0 first=""

  _normalize_hermes_profiles

  if [ -d "${prof_root}" ]; then
    for entry in "${prof_root}"/*; do
      [ -d "${entry}" ] || continue
      has_any=1
      [ -z "${first}" ] && first="$(basename "${entry}")"
    done
  fi

  if [ "${has_any}" = "1" ]; then
    if [ ! -f "${ap_file}" ] || [ -z "$(tr -d '[:space:]' <"${ap_file}" 2>/dev/null || true)" ]; then
      if [ -d "${prof_root}/default" ]; then
        printf 'default\n' >"${ap_file}"
      else
        printf '%s\n' "${first}" >"${ap_file}"
      fi
    fi
    return 0
  fi

  mkdir -p "${prof_root}/default"
  printf 'default\n' >"${ap_file}"
  echo "  created Hermes profile: default"
}

_configure_hermes_gateway() {
  local hermes_env api_key
  _ensure_path "${HERMES_HOME}/bin"
  hermes_env="$(hermes config env-path 2>/dev/null || echo "${HERMES_HOME}/.env")"
  mkdir -p "$(dirname "${hermes_env}")"
  touch "${hermes_env}"

  if grep -q '^API_SERVER_ENABLED=' "${hermes_env}" 2>/dev/null; then
    sed -i.bak 's/^API_SERVER_ENABLED=.*/API_SERVER_ENABLED=true/' "${hermes_env}" 2>/dev/null || \
      sed -i '' 's/^API_SERVER_ENABLED=.*/API_SERVER_ENABLED=true/' "${hermes_env}" 2>/dev/null || true
  else
    printf '\nAPI_SERVER_ENABLED=true\n' >>"${hermes_env}"
  fi

  if ! grep -q '^API_SERVER_KEY=.' "${hermes_env}" 2>/dev/null; then
    api_key="$(python3 -c "import secrets; print(secrets.token_urlsafe(24))")"
    printf 'API_SERVER_KEY=%s\n' "${api_key}" >>"${hermes_env}"
    echo "  created API_SERVER_KEY in ${hermes_env}"
  else
    echo "  ok     API_SERVER_KEY already set"
  fi

  echo "  ok     API gateway enabled in ${hermes_env}"
  _sync_root_env_api_key "${hermes_env}"
}

_sync_root_env_api_key() {
  local profile_env="$1"
  local root_env="${HERMES_HOME}/.env"
  local key=""

  [ -f "${profile_env}" ] || return 0
  key="$(grep -E '^API_SERVER_KEY=' "${profile_env}" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"'"'"'"' || true)"
  [ -n "${key}" ] || return 0

  if [ -f "${root_env}" ] && grep -q '^API_SERVER_KEY=' "${root_env}" 2>/dev/null; then
    local current
    current="$(grep -E '^API_SERVER_KEY=' "${root_env}" | head -1 | cut -d= -f2- | tr -d '"'"'"'"' || true)"
    if [ "${current}" != "${key}" ]; then
      sed -i.bak "s|^API_SERVER_KEY=.*|API_SERVER_KEY=${key}|" "${root_env}" 2>/dev/null || \
        sed -i '' "s|^API_SERVER_KEY=.*|API_SERVER_KEY=${key}|" "${root_env}" 2>/dev/null || true
      echo "  ✓ synced API_SERVER_KEY in ${root_env} (matches active profile)"
    fi
  fi
}

install_hermes_agent() {
  _ensure_path "${HERMES_HOME}/bin"
  _ensure_path "${HOME}/.local/bin"

  local nous_args=(--skip-setup)
  if [ "${NON_INTERACTIVE:-0}" = "1" ]; then
    nous_args+=(--non-interactive)
  fi

  if command -v hermes >/dev/null 2>&1 && hermes --version >/dev/null 2>&1; then
    echo "  ok     hermes-agent already installed ($(command -v hermes))"
  else
    if [ -f "${HOME}/.local/bin/hermes" ]; then
      rm -f "${HOME}/.local/bin/hermes"
      echo "  removed broken hermes shim (${HOME}/.local/bin/hermes)"
    fi
    echo "  Installing hermes-agent (Nous upstream)…"
    if ! curl -fsSL "${NOUS_INSTALLER_URL}" | bash -s -- "${nous_args[@]}"; then
      echo "ERROR: hermes-agent install failed." >&2
      exit 1
    fi
    _ensure_path "${HERMES_HOME}/bin"
    _ensure_path "${HOME}/.local/bin"
    if ! command -v hermes >/dev/null 2>&1; then
      echo "ERROR: hermes-agent installed but 'hermes' not on PATH." >&2
      exit 1
    fi
    echo "  ✓ hermes-agent installed"
  fi

  _ensure_hermes_profile
  _configure_hermes_gateway
  _sync_token_to_workspace
}

_sync_token_to_workspace() {
  local ws=""
  if ws="$(lisa_resolve_hermes_workspace 2>/dev/null)"; then
    lisa_write_internal_workspace_env "${ws}"
    echo "  ok     synced HERMES_API_TOKEN → ${ws}/.env"
  fi
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  install_hermes_agent
fi

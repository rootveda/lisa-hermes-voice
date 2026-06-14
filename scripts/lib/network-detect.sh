#!/usr/bin/env bash
# Network helpers for Lisa installer (LAN IP detection, access URLs).
set -euo pipefail

# shellcheck source=detect-hermes.sh
[ -n "${_LISA_DETECT_HERMES_LOADED:-}" ] || {
  _LISA_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=detect-hermes.sh
  source "${_LISA_LIB_DIR}/detect-hermes.sh" 2>/dev/null || true
}

LISA_WORKSPACE_PORT="${HERMES_WORKSPACE_HOST_PORT:-13000}"

lisa_primary_lan_ip() {
  local ip=""
  if command -v ip >/dev/null 2>&1; then
    ip="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i = 1; i <= NF; i++) if ($i == "src") { print $(i + 1); exit }}')"
  fi
  if [ -z "${ip}" ] && command -v hostname >/dev/null 2>&1; then
    ip="$(hostname -I 2>/dev/null | awk '{print $1}')"
  fi
  printf '%s' "${ip}"
}

lisa_stack_bind_host() {
  if [ "${LISA_ACCESS_MODE:-local}" = "lan" ]; then
    printf '0.0.0.0'
  else
    printf '127.0.0.1'
  fi
}

lisa_print_workspace_urls() {
  local port="${1:-${LISA_WORKSPACE_PORT}}"
  local indent="${2:-  }"
  local chat_path="${3:-}"
  echo "${indent}This computer:"
  echo "${indent}  http://127.0.0.1:${port}${chat_path}"
  echo "${indent}  http://localhost:${port}${chat_path}"
  if [ "${LISA_ACCESS_MODE:-local}" = "lan" ]; then
    local ip
    ip="$(lisa_primary_lan_ip)"
    if [ -n "${ip}" ]; then
      echo "${indent}Other devices on your network:"
      echo "${indent}  http://${ip}:${port}${chat_path}"
    else
      echo "${indent}LAN: (could not detect IP — run: hostname -I)"
    fi
  fi
}

lisa_primary_workspace_url() {
  local port="${1:-${LISA_WORKSPACE_PORT}}"
  local chat_path="${2:-}"
  local ip=""
  if [ "${LISA_ACCESS_MODE:-local}" = "lan" ]; then
    ip="$(lisa_primary_lan_ip)"
  fi
  if [ -n "${ip}" ]; then
    printf 'http://%s:%s%s' "${ip}" "${port}" "${chat_path}"
  else
    printf 'http://127.0.0.1:%s%s' "${port}" "${chat_path}"
  fi
}

lisa_lan_https_workspace_port() {
  printf '%s' "${HERMES_NGINX_WORKSPACE_PORT:-13080}"
}

lisa_lan_https_voice_port() {
  printf '%s' "${HERMES_NGINX_VOICE_PORT:-8088}"
}

# True when Hermes Voice nginx site symlinks exist (may still be broken).
lisa_lan_https_enabled() {
  [ -L /etc/nginx/sites-enabled/hermes-workspace.conf ] 2>/dev/null || \
    [ -f /etc/nginx/sites-enabled/hermes-workspace.conf ] 2>/dev/null
}

# True when nginx config references missing certs or fails nginx -t.
lisa_lan_https_needs_repair() {
  local conf="/etc/nginx/sites-available/hermes-workspace.conf" cert
  lisa_lan_https_enabled || return 1
  [ -f "${conf}" ] || return 0
  cert="$(grep -E '^\s*ssl_certificate\s+' "${conf}" 2>/dev/null | head -1 | awk '{print $2}' | tr -d ';')"
  if [ -n "${cert}" ] && [ ! -f "${cert}" ]; then
    return 0
  fi
  if ! nginx -t >/dev/null 2>&1; then
    return 0
  fi
  return 1
}

# True when LAN HTTPS is actually serving (not just symlink present).
lisa_lan_https_healthy() {
  local port
  lisa_lan_https_enabled || return 1
  if lisa_lan_https_needs_repair; then
    return 1
  fi
  if ! systemctl is-active nginx >/dev/null 2>&1; then
    return 1
  fi
  port="$(lisa_lan_https_workspace_port)"
  if command -v ss >/dev/null 2>&1; then
    ss -tln 2>/dev/null | grep -qE ":${port}\b"
    return $?
  fi
  curl -sk --connect-timeout 2 --max-time 5 "https://127.0.0.1:${port}/" >/dev/null 2>&1
}

lisa_primary_workspace_https_url() {
  local chat_path="${1:-}"
  local ip port
  port="$(lisa_lan_https_workspace_port)"
  ip="$(lisa_primary_lan_ip)"
  if [ -n "${ip}" ]; then
    printf 'https://%s:%s%s' "${ip}" "${port}" "${chat_path}"
  else
    printf 'https://127.0.0.1:%s%s' "${port}" "${chat_path}"
  fi
}

lisa_print_lan_https_urls() {
  local chat_path="${1:-}" indent="${2:-  }" include_voice="${3:-1}"
  local ip wport wsport
  ip="$(lisa_primary_lan_ip)"
  wsport="$(lisa_lan_https_workspace_port)"
  wport="$(lisa_lan_https_voice_port)"
  echo "${indent}LAN HTTPS (mic works on phones/tablets — accept cert warning once):"
  if [ -n "${ip}" ]; then
    echo "${indent}  https://${ip}:${wsport}${chat_path}"
    if [ "${include_voice}" = "1" ]; then
      echo "${indent}  wss://${ip}:${wport}/ws/mobile-voice"
    fi
  else
    echo "${indent}  https://<LAN-IP>:${wsport}${chat_path}"
    if [ "${include_voice}" = "1" ]; then
      echo "${indent}  wss://<LAN-IP>:${wport}/ws/mobile-voice"
    fi
  fi
}

lisa_dotenv_upsert() {
  local file="$1" key="$2" value="$3"
  [ -n "${file}" ] || return 1
  if [ -f "${file}" ] && grep -q "^${key}=" "${file}" 2>/dev/null; then
    sed -i.bak "s|^${key}=.*|${key}=${value}|" "${file}" 2>/dev/null || \
      sed -i '' "s|^${key}=.*|${key}=${value}|" "${file}" 2>/dev/null || true
    rm -f "${file}.bak" 2>/dev/null || true
  else
    printf '%s=%s\n' "${key}" "${value}" >>"${file}"
  fi
}

lisa_dotenv_get() {
  local file="$1" key="$2" line
  [ -f "${file}" ] || return 1
  line="$(grep -E "^${key}=" "${file}" 2>/dev/null | head -1 || true)"
  [ -n "${line}" ] || return 1
  printf '%s' "${line#*=}" | tr -d '"'"'"'"'
}

_lisa_upsert_loopback_url() {
  local file="$1" key="$2" url="$3" current
  current="$(lisa_dotenv_get "${file}" "${key}" 2>/dev/null || true)"
  case "${current}" in
    ""|http://127.0.0.1:*|http://localhost:*|https://127.0.0.1:*|https://localhost:*)
      lisa_dotenv_upsert "${file}" "${key}" "${url}" ;;
    *)
      echo "  note   keeping existing ${key}=${current} (not overriding your remote URL)" >&2 ;;
  esac
}

lisa_hermes_api_key() {
  local f key=""
  if f="$(lisa_hermes_profile_env_path 2>/dev/null || true)" && [ -n "${f}" ] && [ -f "${f}" ]; then
    key="$(grep -E '^API_SERVER_KEY=' "${f}" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"'"'"'"' || true)"
    [ -n "${key}" ] && { printf '%s' "${key}"; return 0; }
  fi
  return 1
}

lisa_write_internal_workspace_env() {
  local ws="${1:-}"
  local env_file="${ws}/.env"
  local gw_port="${HERMES_GATEWAY_HOST_PORT:-8642}"
  local dash_port="${HERMES_DASHBOARD_HOST_PORT:-9119}"
  local ws_port="${HERMES_WORKSPACE_HOST_PORT:-13000}"
  local bind_host token

  [ -n "${ws}" ] || return 0
  [ -f "${env_file}" ] || return 0

  bind_host="$(lisa_stack_bind_host)"

  _lisa_upsert_loopback_url "${env_file}" "HERMES_API_URL" "http://127.0.0.1:${gw_port}"
  _lisa_upsert_loopback_url "${env_file}" "HERMES_DASHBOARD_URL" "http://127.0.0.1:${dash_port}"
  lisa_dotenv_upsert "${env_file}" "COOKIE_SECURE" "0"
  lisa_dotenv_upsert "${env_file}" "HOST" "${bind_host}"
  lisa_dotenv_upsert "${env_file}" "PORT" "${ws_port}"

  if token="$(lisa_hermes_api_key)"; then
    lisa_dotenv_upsert "${env_file}" "HERMES_API_TOKEN" "${token}"
  fi
}

lisa_sync_voice_workspace_password() {
  local ws="${1:-${HERMES_WORKSPACE_DIR:-${HOME}/hermes-workspace}}"
  local ws_env="${ws}/.env"
  local voice_env="${2:-}"
  local pw=""
  [ -f "${ws_env}" ] || return 0
  pw="$(lisa_dotenv_get "${ws_env}" "HERMES_PASSWORD" 2>/dev/null || true)"
  if [ -z "${pw}" ]; then
    pw="$(lisa_dotenv_get "${ws_env}" "HERMES_WORKSPACE_PASSWORD" 2>/dev/null || true)"
  fi
  [ -n "${pw}" ] || return 0
  if [ -n "${voice_env}" ] && [ -f "${voice_env}" ]; then
    lisa_dotenv_upsert "${voice_env}" "HERMES_WORKSPACE_PASSWORD" "${pw}"
  fi
  export HERMES_WORKSPACE_PASSWORD="${pw}"
}

lisa_write_bootstrap_workspace_env() {
  local ws="$1" model="$2" session="${3:-main}"
  local env_file="${ws}/.env"
  [ -f "${env_file}" ] || return 0
  lisa_dotenv_upsert "${env_file}" "LISA_BOOTSTRAP_MODEL" "${model}"
  lisa_dotenv_upsert "${env_file}" "LISA_BOOTSTRAP_SESSION" "${session}"
  lisa_dotenv_upsert "${env_file}" "LISA_BOOTSTRAP_READY" "1"
}

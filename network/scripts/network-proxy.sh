#!/usr/bin/env bash
# Install/reload nginx LAN sites for Hermes Voice bridge (:8088) and Workspace (:13080).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NETWORK_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
ROOT_DIR="$(cd "${NETWORK_DIR}/.." && pwd)"
APP_DIR="${ROOT_DIR}/app"

HERMES_NGINX_VOICE_PORT="${HERMES_NGINX_VOICE_PORT:-8088}"
HERMES_NGINX_WORKSPACE_PORT="${HERMES_NGINX_WORKSPACE_PORT:-13080}"
HERMES_VOICE_WS_PORT="${HERMES_VOICE_WS_PORT:-7861}"
HERMES_WORKSPACE_PORT="${HERMES_WORKSPACE_HOST_PORT:-13000}"

HERMES_VOICE_SSL_DIR="${HERMES_VOICE_SSL_DIR:-/etc/hermes-voice/ssl}"

STAGING_CERT="${ROOT_DIR}/certs/localhost.crt"
STAGING_KEY="${ROOT_DIR}/certs/localhost.key"
CERT_FILE="${HERMES_NGINX_SSL_CERT:-${HERMES_VOICE_SSL_DIR}/lan.crt}"
KEY_FILE="${HERMES_NGINX_SSL_KEY:-${HERMES_VOICE_SSL_DIR}/lan.key}"

RUNTIME_JSON="${APP_DIR}/rag_data/network_proxy.json"

_usage() {
  cat <<EOF
Usage: $(basename "$0") {install|print-urls|status} [project_root]

  install      Copy nginx sites to /etc/nginx, enable, test, reload (needs sudo).
  print-urls   Show LAN URLs (no sudo).
  status       Whether Hermes Voice nginx sites are enabled.

Env:
  HERMES_NGINX_VOICE_PORT=${HERMES_NGINX_VOICE_PORT}
  HERMES_NGINX_WORKSPACE_PORT=${HERMES_NGINX_WORKSPACE_PORT}
  HERMES_VOICE_WS_PORT=${HERMES_VOICE_WS_PORT}
  HERMES_WORKSPACE_HOST_PORT=${HERMES_WORKSPACE_PORT}
EOF
}

_ensure_certs() {
  if [ -f "${STAGING_CERT}" ] && [ -f "${STAGING_KEY}" ]; then
    return 0
  fi
  mkdir -p "$(dirname "${STAGING_CERT}")"
  if ! command -v openssl >/dev/null 2>&1; then
    echo "ERROR: openssl required to generate ${STAGING_CERT}" >&2
    return 1
  fi
  local ip cn san
  # shellcheck source=../../scripts/lib/network-detect.sh
  source "${ROOT_DIR}/scripts/lib/network-detect.sh" 2>/dev/null || true
  ip="$(lisa_primary_lan_ip 2>/dev/null || true)"
  cn="${ip:-localhost}"
  san="DNS:localhost,DNS:127.0.0.1,IP:127.0.0.1"
  if [ -n "${ip}" ]; then
    san="${san},IP:${ip}"
  fi
  echo "Generating self-signed cert (${STAGING_CERT}) for LAN: ${cn}"
  openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 365 \
    -keyout "${STAGING_KEY}" \
    -out "${STAGING_CERT}" \
    -subj "/CN=${cn}" \
    -addext "subjectAltName=${san}" >/dev/null 2>&1
}

_install_system_certs() {
  local ng_cmd=()
  if [ "$(id -u)" -ne 0 ]; then
    ng_cmd=(sudo)
  fi
  "${ng_cmd[@]}" mkdir -p "${HERMES_VOICE_SSL_DIR}"
  "${ng_cmd[@]}" install -m 0644 -o root "${STAGING_CERT}" "${CERT_FILE}"
  "${ng_cmd[@]}" install -m 0600 -o root "${STAGING_KEY}" "${KEY_FILE}"
}

_nginx_service_apply() {
  local ng_cmd=()
  if [ "$(id -u)" -ne 0 ]; then
    ng_cmd=(sudo)
  fi
  "${ng_cmd[@]}" nginx -t
  if ! systemctl is-active nginx >/dev/null 2>&1; then
    "${ng_cmd[@]}" systemctl enable nginx
    "${ng_cmd[@]}" systemctl start nginx
  else
    "${ng_cmd[@]}" systemctl reload nginx
  fi
}

_verify_https_proxy() {
  local code
  code="$(curl -sk --connect-timeout 3 --max-time 8 \
    -o /dev/null -w "%{http_code}" "https://127.0.0.1:${HERMES_NGINX_WORKSPACE_PORT}/" 2>/dev/null || echo "000")"
  [ "${code}" != "000" ] && [ "${code}" != "" ]
}

_render_site() {
  local template="$1"
  local dest="$2"
  sed \
    -e "s|__HERMES_NGINX_VOICE_PORT__|${HERMES_NGINX_VOICE_PORT}|g" \
    -e "s|__HERMES_NGINX_WORKSPACE_PORT__|${HERMES_NGINX_WORKSPACE_PORT}|g" \
    -e "s|__HERMES_VOICE_WS_PORT__|${HERMES_VOICE_WS_PORT}|g" \
    -e "s|__HERMES_WORKSPACE_PORT__|${HERMES_WORKSPACE_PORT}|g" \
    -e "s|__LISA_NGINX_WORKSPACE_PORT__|${HERMES_NGINX_WORKSPACE_PORT}|g" \
    -e "s|__HERMES_WORKSPACE_PORT__|${HERMES_WORKSPACE_PORT}|g" \
    -e "s|__LISA_SSL_CERT__|${CERT_FILE}|g" \
    -e "s|__LISA_SSL_KEY__|${KEY_FILE}|g" \
    -e "s|__HERMES_SSL_CERT__|${CERT_FILE}|g" \
    -e "s|__HERMES_SSL_KEY__|${KEY_FILE}|g" \
    "${template}" >"${dest}"
}

_write_runtime_json() {
  mkdir -p "$(dirname "${RUNTIME_JSON}")"
  python3 - <<PY
import json, time
from pathlib import Path
p = Path("${RUNTIME_JSON}")
blob = {
    "enabled": True,
    "voice_nginx_port": int("${HERMES_NGINX_VOICE_PORT}"),
    "workspace_nginx_port": int("${HERMES_NGINX_WORKSPACE_PORT}"),
    "workspace_upstream_port": int("${HERMES_WORKSPACE_PORT}"),
    "voice_upstream_port": int("${HERMES_VOICE_WS_PORT}"),
    "updated_at": int(time.time()),
}
p.write_text(json.dumps(blob, indent=2) + "\\n")
PY
}

_cmd_install() {
  if [ -n "${1:-}" ]; then
    ROOT_DIR="$(cd "$1" && pwd)"
    APP_DIR="${ROOT_DIR}/app"
    STAGING_CERT="${ROOT_DIR}/certs/localhost.crt"
    STAGING_KEY="${ROOT_DIR}/certs/localhost.key"
    RUNTIME_JSON="${APP_DIR}/rag_data/network_proxy.json"
    shift
  fi
  _ensure_certs
  _install_system_certs
  local voice_tpl="${NETWORK_DIR}/nginx/hermes-voice-bot.conf"
  local ws_tpl="${NETWORK_DIR}/nginx/hermes-workspace.conf"
  if [ ! -f "${voice_tpl}" ] || [ ! -f "${ws_tpl}" ]; then
    echo "ERROR: missing nginx templates under ${NETWORK_DIR}/nginx" >&2
    exit 1
  fi
  local tmpdir
  tmpdir="$(mktemp -d)"
  trap 'rm -rf "${tmpdir}"' EXIT
  _render_site "${voice_tpl}" "${tmpdir}/hermes-voice-bot.conf"
  _render_site "${ws_tpl}" "${tmpdir}/hermes-workspace.conf"

  local ng_cmd=()
  if [ "$(id -u)" -ne 0 ]; then
    ng_cmd=(sudo)
  fi
  "${ng_cmd[@]}" mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled
  "${ng_cmd[@]}" cp "${tmpdir}/hermes-voice-bot.conf" /etc/nginx/sites-available/hermes-voice-bot.conf
  "${ng_cmd[@]}" cp "${tmpdir}/hermes-workspace.conf" /etc/nginx/sites-available/hermes-workspace.conf
  "${ng_cmd[@]}" ln -sf /etc/nginx/sites-available/hermes-voice-bot.conf /etc/nginx/sites-enabled/hermes-voice-bot.conf
  "${ng_cmd[@]}" ln -sf /etc/nginx/sites-available/hermes-workspace.conf /etc/nginx/sites-enabled/hermes-workspace.conf
  _nginx_service_apply

  if ! _verify_https_proxy; then
    echo "ERROR: nginx installed but https://127.0.0.1:${HERMES_NGINX_WORKSPACE_PORT}/ is not reachable." >&2
    echo "       Run: sudo nginx -t && sudo systemctl status nginx" >&2
    exit 1
  fi

  _write_runtime_json
  echo "nginx LAN proxy installed (certs: ${CERT_FILE})."
  _cmd_print_urls
}

_lan_ip_hint() {
  hostname -I 2>/dev/null | awk '{print $1}' || true
}

_cmd_print_urls() {
  # shellcheck source=../../scripts/lib/network-detect.sh
  source "${ROOT_DIR}/scripts/lib/network-detect.sh" 2>/dev/null || true
  lisa_print_lan_https_urls "/" "  "
}

_cmd_status() {
  local enabled=0 healthy=0
  if [ -L /etc/nginx/sites-enabled/hermes-voice-bot.conf ] || [ -f /etc/nginx/sites-enabled/hermes-voice-bot.conf ]; then
    enabled=1
  fi
  printf 'nginx_voice_enabled=%s\n' "${enabled}"
  if [ -L /etc/nginx/sites-enabled/hermes-workspace.conf ] || [ -f /etc/nginx/sites-enabled/hermes-workspace.conf ]; then
    printf 'nginx_workspace_enabled=1\n'
  else
    printf 'nginx_workspace_enabled=0\n'
  fi
  # shellcheck source=../../scripts/lib/network-detect.sh
  source "${ROOT_DIR}/scripts/lib/network-detect.sh" 2>/dev/null || true
  if lisa_lan_https_healthy 2>/dev/null; then
    healthy=1
  fi
  printf 'nginx_https_healthy=%s\n' "${healthy}"
  if lisa_lan_https_needs_repair 2>/dev/null; then
    printf 'nginx_needs_repair=1\n'
  else
    printf 'nginx_needs_repair=0\n'
  fi
  printf 'ssl_cert=%s\n' "${CERT_FILE}"
  printf 'voice_nginx_port=%s\n' "${HERMES_NGINX_VOICE_PORT}"
  printf 'workspace_nginx_port=%s\n' "${HERMES_NGINX_WORKSPACE_PORT}"
}

subcmd="${1:-install}"
shift || true
case "${subcmd}" in
  install) _cmd_install "$@" ;;
  print-urls) _cmd_print_urls ;;
  status) _cmd_status ;;
  -h|--help|help) _usage ;;
  *)
    echo "Unknown command: ${subcmd}" >&2
    _usage >&2
    exit 1
    ;;
esac

#!/usr/bin/env bash
# nginx HTTPS/WSS for LAN clients (mic requires secure context — not available on http://LAN-IP).
#
#   Workspace HTTPS :13080  → http://127.0.0.1:13000
#   Voice WSS       :8088   → http://127.0.0.1:7861
#
# Usage:
#   ./scripts/setup-lan-https.sh install    # needs sudo once
#   ./scripts/setup-lan-https.sh print-urls
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
NETWORK_DIR="${ROOT_DIR}/network"

# shellcheck source=lib/network-detect.sh
source "${SCRIPT_DIR}/lib/network-detect.sh"

HERMES_NGINX_VOICE_PORT="${HERMES_NGINX_VOICE_PORT:-8088}"
HERMES_NGINX_WORKSPACE_PORT="${HERMES_NGINX_WORKSPACE_PORT:-13080}"
HERMES_VOICE_WS_PORT="${HERMES_VOICE_WS_PORT:-7861}"
HERMES_WORKSPACE_PORT="${HERMES_WORKSPACE_HOST_PORT:-13000}"

CERT_FILE="${HERMES_NGINX_SSL_CERT:-${ROOT_DIR}/certs/lan.crt}"
KEY_FILE="${HERMES_NGINX_SSL_KEY:-${ROOT_DIR}/certs/lan.key}"
RUNTIME_JSON="${ROOT_DIR}/nemoclaw/network-proxy.json"

_usage() {
  cat <<EOF
Usage: $(basename "$0") {install|print-urls|status}

  install      Enable nginx HTTPS proxy for LAN voice + Workspace (needs sudo).
  print-urls   Show https:// and wss:// URLs for LAN clients.
  status       Whether Lisa nginx sites are enabled.

On your LAN device (phone/laptop), open the HTTPS Workspace URL — NOT http://LAN-IP:13000.
Accept the self-signed certificate warning once, then allow microphone when prompted.

Env:
  HERMES_NGINX_VOICE_PORT=${HERMES_NGINX_VOICE_PORT}
  HERMES_NGINX_WORKSPACE_PORT=${HERMES_NGINX_WORKSPACE_PORT}
EOF
}

_ensure_certs() {
  if [ -f "${CERT_FILE}" ] && [ -f "${KEY_FILE}" ]; then
    return 0
  fi
  mkdir -p "$(dirname "${CERT_FILE}")"
  if ! command -v openssl >/dev/null 2>&1; then
    echo "ERROR: openssl required to generate ${CERT_FILE}" >&2
    return 1
  fi
  local ip cn san
  ip="$(lisa_primary_lan_ip || true)"
  cn="${ip:-localhost}"
  san="DNS:localhost,DNS:127.0.0.1,IP:127.0.0.1"
  if [ -n "${ip}" ]; then
    san="${san},IP:${ip}"
  fi
  echo "Generating self-signed cert (${CERT_FILE}) for LAN: ${cn}"
  openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 365 \
    -keyout "${KEY_FILE}" \
    -out "${CERT_FILE}" \
    -subj "/CN=${cn}" \
    -addext "subjectAltName=${san}" >/dev/null 2>&1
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
  if ! command -v nginx >/dev/null 2>&1; then
    echo "ERROR: nginx not installed. Run: sudo apt install nginx" >&2
    exit 1
  fi
  _ensure_certs
  local voice_tpl="${NETWORK_DIR}/nginx/hermes-voice-bot.conf"
  local ws_tpl="${NETWORK_DIR}/nginx/hermes-workspace.conf"
  if [ ! -f "${voice_tpl}" ] || [ ! -f "${ws_tpl}" ]; then
    echo "ERROR: missing nginx templates under ${NETWORK_DIR}/nginx" >&2
    exit 1
  fi
  tmpdir="$(mktemp -d)"
  # set -u safe even when this fires after the function scope has unwound.
  trap 'rm -rf "${tmpdir:-}" 2>/dev/null || true' EXIT
  _render_site "${voice_tpl}" "${tmpdir}/hermes-voice-bot.conf"
  _render_site "${ws_tpl}" "${tmpdir}/hermes-workspace.conf"

  local ng_cmd=()
  if [ "$(id -u)" -ne 0 ]; then
    ng_cmd=(sudo)
  fi
  "${ng_cmd[@]}" mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled

  # Remove stale configs from older Lisa versions (sites were renamed lisa-* →
  # hermes-*). Their dangling cert paths break `nginx -t` and abort the reload.
  for stale in lisa-bot lisa-workspace; do
    "${ng_cmd[@]}" rm -f \
      "/etc/nginx/sites-enabled/${stale}.conf" \
      "/etc/nginx/sites-available/${stale}.conf" 2>/dev/null || true
  done

  "${ng_cmd[@]}" cp "${tmpdir}/hermes-voice-bot.conf" /etc/nginx/sites-available/hermes-voice-bot.conf
  "${ng_cmd[@]}" cp "${tmpdir}/hermes-workspace.conf" /etc/nginx/sites-available/hermes-workspace.conf
  "${ng_cmd[@]}" ln -sf /etc/nginx/sites-available/hermes-voice-bot.conf /etc/nginx/sites-enabled/hermes-voice-bot.conf
  "${ng_cmd[@]}" ln -sf /etc/nginx/sites-available/hermes-workspace.conf /etc/nginx/sites-enabled/hermes-workspace.conf

  local test_log="${tmpdir}/nginx-test.log"
  if ! "${ng_cmd[@]}" nginx -t 2>"${test_log}"; then
    echo "" >&2
    echo "  ! nginx config test failed:" >&2
    sed 's/^/      /' "${test_log}" >&2
    echo "" >&2
    echo "  A site in /etc/nginx/sites-enabled is broken (often a leftover config" >&2
    echo "  with a missing certificate). Remove or fix it, then re-run:" >&2
    echo "      sudo ./scripts/setup-lan-https.sh install" >&2
    exit 1
  fi
  "${ng_cmd[@]}" systemctl enable nginx
  "${ng_cmd[@]}" systemctl start nginx
  "${ng_cmd[@]}" systemctl reload nginx

  _write_runtime_json
  echo ""
  echo "  ✓ LAN HTTPS proxy enabled (nginx)"
  echo "  note Open firewall TCP ${HERMES_NGINX_WORKSPACE_PORT} and ${HERMES_NGINX_VOICE_PORT} on this host"
  echo ""
  _cmd_print_urls
  echo ""
  echo "  On your LAN device: use the HTTPS URL above (not http://…:13000)."
  echo "  Accept the certificate warning once, then allow microphone."
}

_lan_ip_hint() {
  lisa_primary_lan_ip || hostname -I 2>/dev/null | awk '{print $1}' || true
}

_cmd_print_urls() {
  local ip
  ip="$(_lan_ip_hint)"
  echo "  LAN voice URL (bookmark on phone/laptop):"
  echo "    https://${ip:-<LAN-IP>}:${HERMES_NGINX_WORKSPACE_PORT}/"
  echo "  (voice WebSocket is wss://${ip:-<LAN-IP>}:${HERMES_NGINX_VOICE_PORT}/ws/mobile-voice — automatic)"
}

_cmd_status() {
  local enabled=0
  if [ -L /etc/nginx/sites-enabled/hermes-voice-bot.conf ] || [ -f /etc/nginx/sites-enabled/hermes-voice-bot.conf ]; then
    enabled=1
  fi
  printf 'nginx_voice_enabled=%s\n' "${enabled}"
  if [ -L /etc/nginx/sites-enabled/hermes-workspace.conf ] || [ -f /etc/nginx/sites-enabled/hermes-workspace.conf ]; then
    printf 'nginx_workspace_enabled=1\n'
  else
    printf 'nginx_workspace_enabled=0\n'
  fi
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

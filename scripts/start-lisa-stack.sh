#!/usr/bin/env bash
# Start Hermes gateway + Workspace + Lisa voice backend (background, with health checks).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

WORKSPACE_DIR="${HERMES_WORKSPACE_DIR:-${HOME}/hermes-workspace}"
VOICE_ENV="${ROOT_DIR}/nemoclaw/hermes-voice.env"
WS_PORT="${HERMES_WORKSPACE_HOST_PORT:-13000}"
GW_PORT="${HERMES_GATEWAY_HOST_PORT:-8642}"

if [ -f "${VOICE_ENV}" ]; then
  set -a
  # shellcheck source=/dev/null
  source "${VOICE_ENV}"
  set +a
fi

WS_HOST="${HERMES_WORKSPACE_HOST:-127.0.0.1}"
LISA_ACCESS_MODE="${LISA_ACCESS_MODE:-local}"

GATEWAY_PID_FILE="/tmp/lisa-hermes-gateway.pid"
GATEWAY_LOG="/tmp/lisa-hermes-gateway.log"
WORKSPACE_PID_FILE="/tmp/lisa-hermes-workspace.pid"
WORKSPACE_LOG="/tmp/lisa-hermes-workspace.log"

# shellcheck source=lib/detect-hermes.sh
source "${SCRIPT_DIR}/lib/detect-hermes.sh"
# shellcheck source=lib/network-detect.sh
source "${SCRIPT_DIR}/lib/network-detect.sh"

_ensure_path() {
  case ":${PATH}:" in
    *":${HOME}/.hermes/bin:"*) ;;
    *) export PATH="${HOME}/.hermes/bin:${PATH}" ;;
  esac
  case ":${PATH}:" in
    *":${HOME}/.local/bin:"*) ;;
    *) export PATH="${HOME}/.local/bin:${PATH}" ;;
  esac
}

_gateway_up() {
  curl -sf --connect-timeout 2 --max-time 4 "http://127.0.0.1:${GW_PORT}/health" >/dev/null 2>&1
}

_workspace_up() {
  curl -sf --connect-timeout 2 --max-time 4 "http://127.0.0.1:${WS_PORT}/" >/dev/null 2>&1
}

_start_gateway() {
  _ensure_path
  if [ -f "${ROOT_DIR}/nemoclaw/lisa-chat-model.env" ]; then
    bash "${SCRIPT_DIR}/configure-hermes-ollama-gateway.sh" 2>/dev/null || true
  fi
  if _gateway_up; then
    echo "  ✓ Hermes gateway already running :${GW_PORT}"
    return 0
  fi
  if ! command -v hermes >/dev/null 2>&1; then
    echo "ERROR: hermes CLI missing. Run install first." >&2
    exit 1
  fi
  echo "  → Starting Hermes gateway on :${GW_PORT}…"
  : >"${GATEWAY_LOG}"
  nohup hermes gateway run --replace >>"${GATEWAY_LOG}" 2>&1 &
  echo $! >"${GATEWAY_PID_FILE}"
  local i=0
  while [ "${i}" -lt 60 ]; do
    if _gateway_up; then
      echo "  ✓ Hermes gateway ready"
      return 0
    fi
    sleep 2
    i=$((i + 1))
  done
  echo "ERROR: Hermes gateway did not start. See ${GATEWAY_LOG}" >&2
  tail -20 "${GATEWAY_LOG}" 2>/dev/null || true
  exit 1
}

_start_workspace() {
  if ! lisa_is_hermes_workspace_dir "${WORKSPACE_DIR}"; then
    echo "ERROR: Workspace not found: ${WORKSPACE_DIR}" >&2
    exit 1
  fi
  if _workspace_up; then
    echo "  ✓ Hermes Workspace already running (port ${WS_PORT})"
    lisa_print_workspace_urls "${WS_PORT}" "    "
    return 0
  fi
  if [ ! -f "${WORKSPACE_DIR}/server-entry.js" ] && [ ! -f "${WORKSPACE_DIR}/dist/server/server.js" ]; then
    echo "ERROR: Workspace not built. Run: cd ${WORKSPACE_DIR} && pnpm build" >&2
    exit 1
  fi
  echo "  → Starting Hermes Workspace (bind ${WS_HOST}:${WS_PORT})…"
  : >"${WORKSPACE_LOG}"
  (
    cd "${WORKSPACE_DIR}"
    set -a
    # shellcheck source=/dev/null
    [ -f .env ] && source .env
    set +a
    export HOST="${WS_HOST}"
    export PORT="${WS_PORT}"
    exec node server-entry.js
  ) >>"${WORKSPACE_LOG}" 2>&1 &
  echo $! >"${WORKSPACE_PID_FILE}"
  local i=0
  while [ "${i}" -lt 45 ]; do
    if _workspace_up; then
      echo "  ✓ Hermes Workspace ready"
      lisa_print_workspace_urls "${WS_PORT}" "    "
      return 0
    fi
    sleep 1
    i=$((i + 1))
  done
  echo "ERROR: Workspace did not start. See ${WORKSPACE_LOG}" >&2
  tail -20 "${WORKSPACE_LOG}" 2>/dev/null || true
  exit 1
}

_start_voice() {
  # shellcheck source=lib/venv.sh
  source "${SCRIPT_DIR}/lib/venv.sh"
  lisa_require_venv
  echo "  → Starting Lisa voice backend (ASR + TTS + bridge)…"
  echo "  Python: $(lisa_venv_python)"
  export HERMES_VOICE_HOST="${HERMES_VOICE_HOST:-${WS_HOST}}"
  export HERMES_WORKSPACE_DIR="${WORKSPACE_DIR}"
  bash "${SCRIPT_DIR}/voice_stack.sh" start
  local probe_host="127.0.0.1"
  if curl -sf --connect-timeout 2 "http://${probe_host}:7861/health" >/dev/null 2>&1; then
    echo "  ✓ Lisa voice bridge ready"
  else
    echo "WARN: Voice bridge health check failed. See /tmp/hermes-voice-bridge.log" >&2
  fi
}

start_lisa_stack() {
  echo "=== Step: Start Hermes + Lisa ==="
  if [ "${LISA_ACCESS_MODE}" = "lan" ]; then
    echo "  Network: LAN (Workspace + Lisa voice on all interfaces)"
  else
    echo "  Network: local only (127.0.0.1)"
  fi
  _start_gateway
  _start_workspace
  _start_voice
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  start_lisa_stack
fi

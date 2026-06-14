#!/usr/bin/env bash
# Stop every Lisa + Hermes service (gateway, dashboard, Workspace, voice, GPU containers).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

GW_PORT="${HERMES_GATEWAY_HOST_PORT:-8642}"
DASH_PORT="${HERMES_DASHBOARD_HOST_PORT:-9119}"
WS_PORT="${HERMES_WORKSPACE_HOST_PORT:-13000}"

GATEWAY_PID_FILE="/tmp/lisa-hermes-gateway.pid"
DASHBOARD_PID_FILE="/tmp/lisa-hermes-dashboard.pid"
WORKSPACE_PID_FILE="/tmp/lisa-hermes-workspace.pid"

_kill_pid_file() {
  local label="$1"
  local file="$2"
  local pid=""
  [ -f "${file}" ] || return 0
  pid="$(tr -d '[:space:]' <"${file}" 2>/dev/null || true)"
  if [ -n "${pid}" ] && kill -0 "${pid}" 2>/dev/null; then
    echo "  stopping ${label} (pid ${pid})…"
    kill "${pid}" 2>/dev/null || true
    sleep 1
    kill -9 "${pid}" 2>/dev/null || true
  fi
  rm -f "${file}" 2>/dev/null || true
}

echo "=== Stop Lisa + Hermes stack ==="

if [ -x "${SCRIPT_DIR}/voice_stack.sh" ]; then
  bash "${SCRIPT_DIR}/voice_stack.sh" stop || true
else
  pkill -f 'pipecat_bots/voice_bridge_server.py' 2>/dev/null || true
  pkill -f 'llm_voice_arbitrator.py' 2>/dev/null || true
  pkill -f 'asr_idle_watch.sh' 2>/dev/null || true
fi

_kill_pid_file "Hermes gateway" "${GATEWAY_PID_FILE}"
_kill_pid_file "Hermes dashboard" "${DASHBOARD_PID_FILE}"
_kill_pid_file "Hermes Workspace" "${WORKSPACE_PID_FILE}"

pkill -f 'hermes gateway run' 2>/dev/null || true
pkill -f 'hermes_cli.main.*dashboard' 2>/dev/null || true
pkill -f 'node server-entry.js' 2>/dev/null || true

sleep 1
echo "=== Stop finished ==="

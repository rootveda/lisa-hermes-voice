#!/usr/bin/env bash
# Create Workspace session `main`, seed first chat, write bootstrap env markers.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

# shellcheck source=lib/network-detect.sh
source "${SCRIPT_DIR}/lib/network-detect.sh"

WS="${HERMES_WORKSPACE_DIR:-}"
MODEL="${LISA_CHAT_MODEL:-}"
SESSION="${LISA_BOOTSTRAP_SESSION:-main}"

if [ -z "${WS}" ]; then
  echo "ERROR: HERMES_WORKSPACE_DIR required" >&2
  exit 1
fi

if [ -f "${ROOT_DIR}/nemoclaw/lisa-chat-model.env" ]; then
  # shellcheck source=/dev/null
  source "${ROOT_DIR}/nemoclaw/lisa-chat-model.env"
  MODEL="${LISA_CHAT_MODEL:-${MODEL}}"
fi

if [ -z "${MODEL}" ]; then
  echo "ERROR: LISA_CHAT_MODEL not set" >&2
  exit 1
fi

echo "=== Bootstrap Workspace (session ${SESSION}) ==="
echo "  Model: ${MODEL}"

lisa_write_bootstrap_workspace_env "${WS}" "${MODEL}" "${SESSION}"

if [ ! -x "${ROOT_DIR}/.venv/bin/python" ]; then
  echo "ERROR: Lisa .venv missing — run install step 2 first" >&2
  exit 1
fi

export LISA_WORKSPACE_URL="http://127.0.0.1:${HERMES_WORKSPACE_HOST_PORT:-13000}"
export LISA_CHAT_MODEL="${MODEL}"
export LISA_BOOTSTRAP_SESSION="${SESSION}"
export HERMES_WORKSPACE_DIR="${WS}"

"${ROOT_DIR}/.venv/bin/python" "${SCRIPT_DIR}/bootstrap-workspace-ready.py"

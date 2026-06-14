#!/usr/bin/env bash
# Post-install smoke: health probes + stack e2e (text chat + voice bridge).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

# shellcheck source=lib/health-probe.sh
source "${SCRIPT_DIR}/lib/health-probe.sh"
# shellcheck source=lib/network-detect.sh
source "${SCRIPT_DIR}/lib/network-detect.sh"

WS="${HERMES_WORKSPACE_DIR:-${HOME}/hermes-workspace}"
export HERMES_WORKSPACE_DIR="${WS}"

if [ -f "${ROOT_DIR}/nemoclaw/lisa-chat-model.env" ]; then
  # shellcheck source=/dev/null
  source "${ROOT_DIR}/nemoclaw/lisa-chat-model.env"
fi

echo "=== Lisa install smoke ==="
if ! lisa_health_summary "  "; then
  echo "ERROR: core services unhealthy" >&2
  exit 1
fi

export LISA_WORKSPACE_URL="http://127.0.0.1:${HERMES_WORKSPACE_HOST_PORT:-13000}"
export LISA_TEST_MODEL="${LISA_CHAT_MODEL:-ollama/gemma4:e2b-gpu-32k}"
export LISA_BOOTSTRAP_SESSION="${LISA_BOOTSTRAP_SESSION:-main}"

if [ ! -x "${ROOT_DIR}/.venv/bin/python" ]; then
  echo "ERROR: Lisa .venv missing" >&2
  exit 1
fi

"${ROOT_DIR}/.venv/bin/python" "${SCRIPT_DIR}/test-stack-e2e.py"
echo "PASS install smoke"

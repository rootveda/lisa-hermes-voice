#!/usr/bin/env bash
# Stop Lisa/Hermes and wipe local install state so ./scripts/install.sh runs from scratch.
# Does NOT install — run install.sh as the second command.
#
# Usage:
#   ./scripts/clear-for-fresh-install.sh
#   ./scripts/clear-for-fresh-install.sh --wipe-chats
#   ./scripts/clear-for-fresh-install.sh --keep-hermes-profiles
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

KEEP_PROFILES=0
WIPE_CHATS=0
WORKSPACE_DIR="${HERMES_WORKSPACE_DIR:-${HOME}/hermes-workspace}"

while [ $# -gt 0 ]; do
  case "$1" in
    --keep-hermes-profiles) KEEP_PROFILES=1; shift ;;
    --wipe-chats) WIPE_CHATS=1; shift ;;
    --workspace)
      WORKSPACE_DIR="${2:-}"
      [ -n "${WORKSPACE_DIR}" ] || { echo "ERROR: --workspace requires a path" >&2; exit 1; }
      shift 2
      ;;
    -h|--help)
      sed -n '2,12p' "$0"
      exit 0
      ;;
    *)
      echo "ERROR: unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

HERMES_HOME="${HERMES_HOME:-${HOME}/.hermes}"
STAMP="$(date +%Y%m%d-%H%M%S)"
STATE_FILE="${ROOT_DIR}/nemoclaw/.lisa-install.state"

echo "=== Clear for fresh Lisa install ==="
bash "${SCRIPT_DIR}/stop-lisa-stack.sh"

rm -f "${HOME}/.local/bin/hermes" 2>/dev/null || true
rm -f "${STATE_FILE}" 2>/dev/null || true
rm -f "${ROOT_DIR}/nemoclaw/.lisa-bootstrap.json" 2>/dev/null || true

if [ "${KEEP_PROFILES}" = "1" ]; then
  rm -rf "${HERMES_HOME}/hermes-agent" "${HERMES_HOME}/bin" 2>/dev/null || true
  echo "  ok     Hermes agent binaries removed (profiles kept)"
else
  if [ -d "${HERMES_HOME}" ]; then
    mv "${HERMES_HOME}" "${HERMES_HOME}.backup-${STAMP}"
    echo "  ok     ${HERMES_HOME} → ${HERMES_HOME}.backup-${STAMP}"
  fi
  mkdir -p "${HERMES_HOME}"
fi

if [ "${WIPE_CHATS}" = "1" ] && [ -d "${WORKSPACE_DIR}/.runtime" ]; then
  rm -rf "${WORKSPACE_DIR}/.runtime"
  echo "  ok     wiped chat history: ${WORKSPACE_DIR}/.runtime"
fi

echo ""
echo "  Cleared: running processes, install checkpoint, Hermes agent state"
echo "  Kept:    Ollama models, Workspace checkout, voice Docker images"
echo ""
echo "  Next — fresh install (interactive):"
echo "    cd \"${ROOT_DIR}\" && ./scripts/install.sh"
echo ""
echo "  Or automated LAN install:"
echo "    cd \"${ROOT_DIR}\" && ./scripts/install.sh --yes-all --integrate --lan --workspace \"${WORKSPACE_DIR}\""
echo ""

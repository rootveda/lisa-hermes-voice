#!/usr/bin/env bash
# Re-sync tokens, restart gateway + dashboard + Workspace + voice, print health.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

# shellcheck source=lib/detect-hermes.sh
source "${SCRIPT_DIR}/lib/detect-hermes.sh"
# shellcheck source=lib/network-detect.sh
source "${SCRIPT_DIR}/lib/network-detect.sh"
# shellcheck source=lib/health-probe.sh
source "${SCRIPT_DIR}/lib/health-probe.sh"

_resolve_workspace() {
  if [ -n "${HERMES_WORKSPACE_DIR:-}" ] && lisa_is_hermes_workspace_dir "${HERMES_WORKSPACE_DIR}"; then
    printf '%s\n' "$(cd "${HERMES_WORKSPACE_DIR}" && pwd)"
    return 0
  fi
  lisa_resolve_hermes_workspace
}

main() {
  echo "=== Repair Lisa stack ==="
  local ws
  if ! ws="$(_resolve_workspace 2>/dev/null)"; then
    echo "ERROR: Hermes Workspace not found. Set HERMES_WORKSPACE_DIR." >&2
    exit 1
  fi
  echo "  Workspace: ${ws}"
  if [ -f "${ROOT_DIR}/nemoclaw/lisa-chat-model.env" ]; then
    bash "${SCRIPT_DIR}/configure-hermes-ollama-gateway.sh" || true
  fi
  if lisa_lan_https_needs_repair 2>/dev/null; then
    echo "  → Repairing stale LAN HTTPS nginx config…"
    bash "${ROOT_DIR}/network/scripts/network-proxy.sh" install "${ROOT_DIR}" || true
  fi
  lisa_write_internal_workspace_env "${ws}"
  HERMES_WORKSPACE_DIR="${ws}" bash "${SCRIPT_DIR}/start-lisa-stack.sh" || true
  echo ""
  if lisa_health_summary "  "; then
    echo ""
    echo "  ✓ Repair complete — open: $(lisa_primary_workspace_url)/chat/main"
  else
    echo ""
    echo "  ! Some services down. Logs: /tmp/lisa-hermes-*.log"
    exit 1
  fi
}

main "$@"

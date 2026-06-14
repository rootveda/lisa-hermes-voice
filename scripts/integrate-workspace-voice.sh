#!/usr/bin/env bash
# Integrate Lisa voice hook into an EXISTING Hermes Workspace checkout.
#
# - Never touches Workspace .env, settings, or config
# - Never clones, builds, or purges Workspace
# - Optional backups before patching UI files
#
# Usage: ./scripts/integrate-workspace-voice.sh /path/to/hermes-workspace
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUNDLE_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
WORKSPACE_DIR="${1:-${HERMES_WORKSPACE_DIR:-}}"
PKG_DIR="${BUNDLE_DIR}/packages/hermes-voice-workspace"
BACKUP="${LISA_WORKSPACE_BACKUP:-1}"

# shellcheck source=lib/detect-hermes.sh
source "${SCRIPT_DIR}/lib/detect-hermes.sh"

if [ -z "${WORKSPACE_DIR}" ]; then
  echo "ERROR: usage: $(basename "$0") /path/to/hermes-workspace" >&2
  exit 1
fi

WORKSPACE_DIR="$(cd "${WORKSPACE_DIR}" && pwd)"

if ! lisa_is_hermes_workspace_dir "${WORKSPACE_DIR}"; then
  echo "ERROR: not a Hermes Workspace tree: ${WORKSPACE_DIR}" >&2
  exit 1
fi

if [ ! -f "${PKG_DIR}/install.mjs" ]; then
  echo "ERROR: missing ${PKG_DIR}/install.mjs" >&2
  exit 1
fi

# Guard: never write into Workspace config
for forbidden in .env .env.local .env.production; do
  if [ -f "${WORKSPACE_DIR}/${forbidden}" ]; then
    echo "  ok   ${forbidden} — will not be modified"
  fi
done

_backup_if_needed() {
  local rel="$1"
  local src="${WORKSPACE_DIR}/${rel}"
  local bak="${src}.lisa-backup"
  [ -f "${src}" ] || return 0
  if [ "${BACKUP}" != "1" ]; then
    return 0
  fi
  if [ ! -f "${bak}" ]; then
    cp -a "${src}" "${bak}"
    echo "  backup ${rel} -> ${rel}.lisa-backup"
  fi
}

echo "Integrating Lisa voice hook into ${WORKSPACE_DIR}..."

_backup_if_needed "src/screens/chat/components/chat-composer.tsx"
_backup_if_needed "src/screens/chat/chat-screen.tsx"

node "${PKG_DIR}/install.mjs" "${WORKSPACE_DIR}"

if [ -x "${BUNDLE_DIR}/.venv/bin/python" ]; then
  "${BUNDLE_DIR}/.venv/bin/python" - <<PY
from pathlib import Path
import sys
sys.path.insert(0, "${BUNDLE_DIR}/app")
from pipecat_bots.hermes_workspace_patches import apply_hermes_workspace_patches
try:
    actions = apply_hermes_workspace_patches(Path("${WORKSPACE_DIR}"), include_voice_hook=False)
except RuntimeError as exc:
    print(f"ERROR: {exc}", file=sys.stderr)
    sys.exit(1)
for line in actions:
    print(f"  + {line}")
PY
elif command -v python3 >/dev/null 2>&1; then
  python3 - <<PY
from pathlib import Path
import sys
sys.path.insert(0, "${BUNDLE_DIR}/app")
from pipecat_bots.hermes_workspace_patches import apply_hermes_workspace_patches
try:
    actions = apply_hermes_workspace_patches(Path("${WORKSPACE_DIR}"), include_voice_hook=False)
except RuntimeError as exc:
    print(f"ERROR: {exc}", file=sys.stderr)
    sys.exit(1)
for line in actions:
    print(f"  + {line}")
PY
fi

echo "Lisa workspace hook integration finished."

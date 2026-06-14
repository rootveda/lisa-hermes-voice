#!/usr/bin/env bash
# Prefer Node.js 22+ from nvm when the default `node` is too old.
set -euo pipefail

lisa_prefer_node22() {
  local major
  if command -v node >/dev/null 2>&1; then
    major="$(node -p "process.versions.node.split('.')[0]" 2>/dev/null || echo 0)"
    if [ "${major}" -ge 22 ] 2>/dev/null; then
      return 0
    fi
  fi

  if [ -s "${HOME}/.nvm/nvm.sh" ]; then
    # shellcheck source=/dev/null
    . "${HOME}/.nvm/nvm.sh"
    if nvm use 22 >/dev/null 2>&1 || nvm use 22.22.3 >/dev/null 2>&1; then
      export PATH="${NVM_BIN:-${HOME}/.nvm/versions/node/$(nvm current)/bin}:${PATH}"
      return 0
    fi
  fi

  major="$(node -p "process.versions.node.split('.')[0]" 2>/dev/null || echo 0)"
  if [ "${major}" -lt 22 ] 2>/dev/null; then
    echo "ERROR: Node.js 22+ required (found ${major}). Install Node 22+ or nvm." >&2
    return 1
  fi
}

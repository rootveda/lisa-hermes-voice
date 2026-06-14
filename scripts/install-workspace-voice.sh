#!/usr/bin/env bash
# Deprecated wrapper — use integrate-workspace-voice.sh
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "${SCRIPT_DIR}/integrate-workspace-voice.sh" "$@"

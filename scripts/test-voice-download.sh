#!/usr/bin/env bash
# Quick check that voice models download via direct HTTP (no Xet hang).
#
#   ./scripts/test-voice-download.sh            # list status only (non-destructive)
#   ./scripts/test-voice-download.sh --validate # exit 1 if any model missing
#   ./scripts/test-voice-download.sh --xtts     # re-download XTTS only (destructive)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
ASSETS="${ROOT_DIR}/assets"

# shellcheck source=lib/venv.sh
source "${SCRIPT_DIR}/lib/venv.sh"
lisa_require_venv

export HF_HUB_DISABLE_XET=1 HF_HUB_DISABLE_PROGRESS_BARS=1 PYTHONUNBUFFERED=1

case "${1:---list}" in
  --validate)
    lisa_python "${SCRIPT_DIR}/download_voice_models.py" --assets "${ASSETS}" --validate-only
    ;;
  --xtts)
    echo "Removing ${ASSETS}/xtts_tts_data to force a fresh XTTS download…"
    rm -rf "${ASSETS}/xtts_tts_data"
    lisa_python "${SCRIPT_DIR}/download_voice_models.py" --assets "${ASSETS}" --yes
    ;;
  --list|*)
    lisa_python "${SCRIPT_DIR}/download_voice_models.py" --assets "${ASSETS}" --list
    ;;
esac

#!/usr/bin/env bash
# Validate or interactively download Lisa voice models (ASR + XTTS).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
ASSETS="${ROOT_DIR}/assets"

# shellcheck source=lib/venv.sh
source "${SCRIPT_DIR}/lib/venv.sh"

YES=0
NON_INTERACTIVE=0
SHOW_BANNER=0

while [ $# -gt 0 ]; do
  case "$1" in
    --yes) YES=1; shift ;;
    --non-interactive) NON_INTERACTIVE=1; shift ;;
    --banner) SHOW_BANNER=1; shift ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

lisa_require_venv

if [ "${SHOW_BANNER}" = "1" ]; then
  # shellcheck source=lib/banner.sh
  source "${SCRIPT_DIR}/lib/banner.sh"
  print_hermes_voice_banner
fi

echo "=== Lisa voice models → ${ASSETS} ==="
echo "  Python: $(lisa_venv_python)"

# Migrate legacy runtime cache if present
ASR_SLUG="models--nvidia--nemotron-3.5-asr-streaming-0.6b"
RUNTIME="${ROOT_DIR}/.cache/huggingface/hub/${ASR_SLUG}"
DEST="${ASSETS}/hf_cache/hub/${ASR_SLUG}"
LEGACY="${ASSETS}/hf_cache/${ASR_SLUG}"
if [ -d "${RUNTIME}" ] && [ ! -d "${DEST}/snapshots" ]; then
  echo "  migrate ASR cache → assets/hf_cache/hub/"
  mkdir -p "${ASSETS}/hf_cache/hub"
  rsync -a "${RUNTIME}/" "${DEST}/"
elif [ -d "${LEGACY}" ] && [ ! -d "${DEST}/snapshots" ]; then
  echo "  migrate ASR cache → assets/hf_cache/hub/"
  mkdir -p "${ASSETS}/hf_cache/hub"
  mv "${LEGACY}" "${DEST}"
fi

_download_args=(--assets "${ASSETS}")
if [ "${YES}" = "1" ]; then
  _download_args+=(--yes)
fi
if [ "${NON_INTERACTIVE}" = "1" ]; then
  _download_args+=(--non-interactive)
fi

lisa_python "${SCRIPT_DIR}/download_voice_models.py" "${_download_args[@]}"

echo "=== Assets ready. HERMES_VOICE_ASSETS=${ASSETS} ==="

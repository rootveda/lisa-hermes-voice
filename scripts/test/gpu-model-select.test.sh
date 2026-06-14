#!/usr/bin/env bash
# Unit tests: VRAM-aware Ollama model selection (under 20B cap).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"

# shellcheck source=../lib/gpu-detect.sh
source "${SCRIPT_DIR}/../lib/gpu-detect.sh"
# shellcheck source=../lib/detect-hermes.sh
source "${SCRIPT_DIR}/../lib/detect-hermes.sh"

_pass=0
_fail=0

_assert_eq() {
  local got="$1" want="$2" label="$3"
  if [ "${got}" = "${want}" ]; then
    echo "  ok   ${label}"
    _pass=$((_pass + 1))
  else
    echo "  FAIL ${label}: got='${got}' want='${want}'" >&2
    _fail=$((_fail + 1))
  fi
}

_assert_ne() {
  local got="$1" not_want="$2" label="$3"
  if [ "${got}" != "${not_want}" ]; then
    echo "  ok   ${label}"
    _pass=$((_pass + 1))
  else
    echo "  FAIL ${label}: got unwanted '${got}'" >&2
    _fail=$((_fail + 1))
  fi
}

echo "=== gpu-model-select.test.sh ==="

LISA_GPU_VRAM_MB=24576
rec="$(lisa_recommend_ollama_model)"
tag="${rec%%|*}"
_assert_eq "${tag}" "gemma4:e2b-gpu-32k" "24GB VRAM picks under-20B default"

LISA_GPU_VRAM_MB=11264
rec="$(lisa_recommend_ollama_model)"
tag="${rec%%|*}"
_assert_eq "${tag}" "gemma4:e2b-it-q4_K_M" "11GB VRAM picks smaller fallback"

LISA_GPU_VRAM_MB=4096
rec="$(lisa_recommend_ollama_model)"
tag="${rec%%|*}"
_assert_eq "${tag}" "TOO_SMALL" "4GB VRAM reports TOO_SMALL"

if lisa_ollama_tag_over_20b "gemma4:31b-32k"; then
  echo "  ok   rejects 31b tag"
  _pass=$((_pass + 1))
else
  echo "  FAIL rejects 31b tag" >&2
  _fail=$((_fail + 1))
fi

if ! lisa_ollama_tag_over_20b "gemma4:e2b-gpu-32k"; then
  echo "  ok   accepts e2b tag"
  _pass=$((_pass + 1))
else
  echo "  FAIL accepts e2b tag" >&2
  _fail=$((_fail + 1))
fi

unset LISA_GPU_VRAM_MB

echo ""
echo "pass=${_pass} fail=${_fail}"
[ "${_fail}" -eq 0 ]

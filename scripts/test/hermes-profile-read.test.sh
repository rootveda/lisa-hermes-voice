#!/usr/bin/env bash
# Unit tests: read-only Hermes profile model parsing (Ollama tags only for Lisa).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FIXTURE_DIR="$(mktemp -d)"
trap 'rm -rf "${FIXTURE_DIR}"' EXIT

# shellcheck source=../lib/detect-hermes.sh
source "${SCRIPT_DIR}/../lib/detect-hermes.sh"
# shellcheck source=../lib/gpu-detect.sh
source "${SCRIPT_DIR}/../lib/gpu-detect.sh"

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

_assert_empty() {
  local got="$1" label="$2"
  if [ -z "${got}" ]; then
    echo "  ok   ${label}"
    _pass=$((_pass + 1))
  else
    echo "  FAIL ${label}: expected empty, got='${got}'" >&2
    _fail=$((_fail + 1))
  fi
}

PROFILE="${FIXTURE_DIR}/profiles/demo"
mkdir -p "${PROFILE}"
HERMES_HOME="${FIXTURE_DIR}"
export HERMES_HOME
printf 'demo\n' >"${HERMES_HOME}/active_profile"

echo "=== hermes-profile-read.test.sh ==="

cat >"${PROFILE}/config.yaml" <<'YAML'
model: gemma4:e2b-gpu-32k
YAML
_assert_eq "$(lisa_hermes_profile_model)" "gemma4:e2b-gpu-32k" "flat model field"
_assert_eq "$(lisa_hermes_profile_workspace_model)" "ollama/gemma4:e2b-gpu-32k" "workspace id for flat ollama tag"
_assert_eq "$(lisa_hermes_profile_ollama_tag)" "gemma4:e2b-gpu-32k" "ollama tag from flat model"

cat >"${PROFILE}/config.yaml" <<'YAML'
model:
  default: claude-sonnet-4-20250514
  provider: anthropic
YAML
_assert_empty "$(lisa_hermes_profile_ollama_tag 2>/dev/null || true)" "cloud-only Hermes model ignored for Lisa"

cat >"${PROFILE}/config.yaml" <<'YAML'
model: ollama/gemma4:e2b-it-q4_K_M
YAML
_assert_eq "$(lisa_hermes_profile_ollama_tag)" "gemma4:e2b-it-q4_K_M" "explicit ollama/ prefix"

echo ""
echo "pass=${_pass} fail=${_fail}"
[ "${_fail}" -eq 0 ]

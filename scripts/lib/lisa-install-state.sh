#!/usr/bin/env bash
# Checkpoint file for resumable installs.
set -euo pipefail

LISA_STATE_FILE="${LISA_STATE_FILE:-${ROOT_DIR:-$(pwd)}/nemoclaw/.lisa-install.state}"

lisa_state_init() {
  mkdir -p "$(dirname "${LISA_STATE_FILE}")"
  [ -f "${LISA_STATE_FILE}" ] || : >"${LISA_STATE_FILE}"
}

lisa_state_set() {
  local key="$1" value="$2"
  lisa_state_init
  if grep -q "^${key}=" "${LISA_STATE_FILE}" 2>/dev/null; then
    sed -i.bak "s|^${key}=.*|${key}=${value}|" "${LISA_STATE_FILE}" 2>/dev/null || \
      sed -i '' "s|^${key}=.*|${key}=${value}|" "${LISA_STATE_FILE}" 2>/dev/null || true
    rm -f "${LISA_STATE_FILE}.bak" 2>/dev/null || true
  else
    printf '%s=%s\n' "${key}" "${value}" >>"${LISA_STATE_FILE}"
  fi
}

lisa_state_get() {
  local key="$1" line
  [ -f "${LISA_STATE_FILE}" ] || return 1
  line="$(grep -E "^${key}=" "${LISA_STATE_FILE}" 2>/dev/null | head -1 || true)"
  [ -n "${line}" ] || return 1
  printf '%s' "${line#*=}"
}

lisa_state_mark() { lisa_state_set "$1" "done"; }

lisa_state_done() {
  local key="$1"
  [ -f "${LISA_STATE_FILE}" ] || return 1
  grep -q "^${key}=done$" "${LISA_STATE_FILE}" 2>/dev/null
}

lisa_state_clear() { rm -f "${LISA_STATE_FILE}" 2>/dev/null || true; }

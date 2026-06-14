#!/usr/bin/env bash
# Lisa Python venv — single source of truth for all installer/runtime scripts.
set -euo pipefail

_lisa_venv_lib_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LISA_REPO_ROOT="${LISA_REPO_ROOT:-$(cd "${_lisa_venv_lib_dir}/../.." && pwd)}"
LISA_VENV="${VENV_PATH:-${LISA_REPO_ROOT}/.venv}"
export LISA_REPO_ROOT LISA_VENV VENV_PATH="${LISA_VENV}"

lisa_venv_python() {
  printf '%s/bin/python' "${LISA_VENV}"
}

# Venv directory exists with a Python binary (setup may still be installing packages).
lisa_require_venv_dir() {
  local py
  py="$(lisa_venv_python)"
  if [ ! -x "${py}" ]; then
    echo "ERROR: Lisa Python venv missing at ${LISA_VENV}" >&2
    echo "       Run: ./scripts/setup_environment.sh" >&2
    exit 1
  fi
}

# Venv ready for runtime (voice bridge, model downloads, etc.).
lisa_require_venv() {
  lisa_require_venv_dir
  if ! "$(lisa_venv_python)" -c "import pipecat" >/dev/null 2>&1; then
    echo "ERROR: venv at ${LISA_VENV} is incomplete (pipecat missing)." >&2
    echo "       Run: ./scripts/setup_environment.sh" >&2
    exit 1
  fi
}

lisa_python() {
  lisa_require_venv
  "$(lisa_venv_python)" "$@"
}

lisa_activate_venv() {
  lisa_require_venv_dir
  # shellcheck source=/dev/null
  source "${LISA_VENV}/bin/activate"
}

#!/usr/bin/env bash
# Install Hermes Workspace (clone + build) when not already present.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

REPO_URL="${HERMES_WORKSPACE_REPO:-https://github.com/outsourc-e/hermes-workspace.git}"
REF="${HERMES_WORKSPACE_REF:-main}"
INSTALL_DIR="${HERMES_WORKSPACE_INSTALL_DIR:-${HOME}/hermes-workspace}"

# shellcheck source=lib/detect-hermes.sh
source "${SCRIPT_DIR}/lib/detect-hermes.sh"

_need_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "ERROR: missing required command: $1" >&2
    exit 1
  fi
}

_check_node_toolchain() {
  _need_cmd git
  _need_cmd node
  if ! command -v pnpm >/dev/null 2>&1; then
    if command -v corepack >/dev/null 2>&1; then
      corepack enable pnpm 2>/dev/null || true
    fi
  fi
  _need_cmd pnpm
  local major
  major="$(node -p "process.versions.node.split('.')[0]" 2>/dev/null || echo 0)"
  if [ "${major}" -lt 22 ] 2>/dev/null; then
    echo "ERROR: Node.js 22+ required for Hermes Workspace (found ${major})." >&2
    exit 1
  fi
}

_write_default_dotenv() {
  local ws_dir="$1"
  local env_file="${ws_dir}/.env"
  if [ -f "${env_file}" ]; then
    echo "  ok     ${env_file} (unchanged — Lisa does not modify existing config)"
    return 0
  fi
  local password bind_host
  password="$(python3 -c "import secrets; print(secrets.token_urlsafe(18))")"
  bind_host="${LISA_STACK_BIND_HOST:-127.0.0.1}"
  cat >"${env_file}" <<EOF
# Created by Lisa — Hermes Voice installer
HOST=${bind_host}
PORT=13000
HERMES_API_URL=http://127.0.0.1:8642
HERMES_DASHBOARD_URL=http://127.0.0.1:19119
HERMES_PASSWORD=${password}
# HTTP install (no TLS): allow session cookie on http://127.0.0.1 and LAN IP
COOKIE_SECURE=0
EOF
  chmod 600 "${env_file}" 2>/dev/null || true
  echo "  created ${env_file}"
  echo "  Workspace bind: ${bind_host}:13000"
  echo "  Workspace UI password: ${password}"
}

install_hermes_workspace() {
  local target="${INSTALL_DIR}"

  if [ -n "${HERMES_WORKSPACE_DIR:-}" ] && lisa_is_hermes_workspace_dir "${HERMES_WORKSPACE_DIR}"; then
    target="$(cd "${HERMES_WORKSPACE_DIR}" && pwd)"
    echo "=== Hermes Workspace already present ==="
    echo "  ${target}"
    printf '%s\n' "${target}"
    return 0
  fi

  if lisa_is_hermes_workspace_dir "${target}"; then
    echo "=== Hermes Workspace already present ==="
    echo "  ${target}"
    printf '%s\n' "${target}"
    return 0
  fi

  echo "  Cloning Hermes Workspace…"
  echo "    Repo: ${REPO_URL} (${REF})"
  echo "    Dir:  ${target}"
  _check_node_toolchain

  mkdir -p "$(dirname "${target}")"
  if [ ! -d "${target}/.git" ]; then
    git clone --depth 1 --branch "${REF}" "${REPO_URL}" "${target}"
  fi

  echo "  → pnpm install…"
  (cd "${target}" && pnpm install --frozen-lockfile 2>/dev/null || pnpm install)

  echo "  → pnpm build…"
  (cd "${target}" && pnpm build)

  _write_default_dotenv "${target}"

  echo "  ✓ Hermes Workspace ready at ${target}"
  printf '%s\n' "${target}"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  install_hermes_workspace
fi

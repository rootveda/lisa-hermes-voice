#!/usr/bin/env bash
# Clear + install in one shot. Prefer two commands:
#   ./scripts/clear-for-fresh-install.sh --wipe-chats
#   ./scripts/install.sh
#
# Usage (interactive):
#   ./scripts/reset-fresh-install.sh --lan --wipe-chats
#
# Usage (fully automated):
#   ./scripts/reset-fresh-install.sh --lan --wipe-chats --yes-all
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

KEEP_PROFILES=0
WIPE_CHATS=0
YES_ALL=0
LISA_ACCESS_MODE="${LISA_ACCESS_MODE:-lan}"
WORKSPACE_DIR="${HERMES_WORKSPACE_DIR:-${HOME}/hermes-workspace}"

while [ $# -gt 0 ]; do
  case "$1" in
    --keep-hermes-profiles) KEEP_PROFILES=1; shift ;;
    --wipe-chats) WIPE_CHATS=1; shift ;;
    --lan) LISA_ACCESS_MODE=lan; shift ;;
    --local) LISA_ACCESS_MODE=local; shift ;;
    --yes-all) YES_ALL=1; shift ;;
    --non-interactive)
      echo "WARN: --non-interactive is deprecated; use --yes-all for no prompts." >&2
      YES_ALL=1
      shift
      ;;
    --workspace)
      WORKSPACE_DIR="${2:-}"
      [ -n "${WORKSPACE_DIR}" ] || { echo "ERROR: --workspace requires a path" >&2; exit 1; }
      shift 2
      ;;
    -h|--help)
      sed -n '2,14p' "$0"
      exit 0
      ;;
    *)
      echo "ERROR: unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

clear_args=(--workspace "${WORKSPACE_DIR}")
[ "${KEEP_PROFILES}" = "1" ] && clear_args=(--keep-hermes-profiles "${clear_args[@]}")
[ "${WIPE_CHATS}" = "1" ] && clear_args=(--wipe-chats "${clear_args[@]}")

bash "${SCRIPT_DIR}/clear-for-fresh-install.sh" "${clear_args[@]}"

install_args=(--integrate --reset-state --workspace "${WORKSPACE_DIR}")
[ "${LISA_ACCESS_MODE}" = "lan" ] && install_args=(--lan "${install_args[@]}")
[ "${LISA_ACCESS_MODE}" = "local" ] && install_args=(--access local "${install_args[@]}")
[ "${YES_ALL}" = "1" ] && install_args=(--yes-all "${install_args[@]}")

if [ "${YES_ALL}" = "1" ]; then
  echo "  Install mode: automated (--yes-all, no y/n prompts)"
else
  echo "  Install mode: interactive (you will get y/n prompts)"
fi
echo ""

bash "${SCRIPT_DIR}/install.sh" "${install_args[@]}"

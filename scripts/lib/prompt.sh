#!/usr/bin/env bash
# Interactive yes/no prompt. Default is N unless LISA_DEFAULT_YES=1.
lisa_prompt_is_tty() {
  [ -t 0 ] && [ -t 1 ]
}

lisa_prompt_yes_no() {
  local question="$1"
  local default="${LISA_DEFAULT_YES:-0}"
  local hint="y/N"
  local reply

  if ! lisa_prompt_is_tty; then
    echo "" >&2
    echo "ERROR: Installer prompt requires an interactive terminal (stdin/stdout TTY)." >&2
    echo "       Run this in a real shell, not piped/background, or use --yes-all for auto-install." >&2
    echo "       Prompt was: ${question}" >&2
    exit 1
  fi

  if [ "${default}" = "1" ]; then
    hint="Y/n"
  fi

  while true; do
    read -r -p "${question} [${hint}] " reply || reply=""
    reply="$(printf '%s' "${reply}" | tr '[:upper:]' '[:lower:]')"
    if [ -z "${reply}" ]; then
      if [ "${default}" = "1" ]; then
        return 0
      fi
      return 1
    fi
    case "${reply}" in
      y|yes) return 0 ;;
      n|no) return 1 ;;
      *) echo "  Please answer yes or no." ;;
    esac
  done
}

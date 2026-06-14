#!/usr/bin/env bash
# Pre-push guard: block paths, secrets, and certs from being committed.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

FAIL=0

_report() {
  echo "  PUSH GUARD: $*" >&2
  FAIL=1
}

echo "=== Git push guard ==="

# Local machine paths
if git grep -nE '/home/[^/]+/Documents/cursor|backup_11_may_nvidia_voice' -- ':!scripts/git-push-guard.sh' 2>/dev/null | head -10; then
  _report "local machine paths found in tracked files (see matches above)"
fi

# Forbidden tracked paths
for p in \
  nemoclaw/hermes-voice.env \
  nemoclaw/hermes-workspace.env \
  nemoclaw/lisa-chat-model.env \
  nemoclaw/.lisa-bootstrap.json \
  nemoclaw/.lisa-install.state
do
  if git ls-files --error-unmatch "${p}" >/dev/null 2>&1; then
    _report "forbidden tracked file: ${p}"
  fi
done

if git ls-files 'certs/*' 2>/dev/null | grep -q .; then
  _report "TLS certs must not be tracked (certs/)"
fi

if git ls-files '.venv/*' 'assets/hf_cache/*' 'assets/xtts_*' 2>/dev/null | grep -q .; then
  _report "venv or model caches must not be tracked"
fi

# Obvious secrets in tracked content
if git grep -nE 'HERMES_PASSWORD=[^$"'\''[:space:]]{6,}' -- ':!*.example' ':!scripts/git-push-guard.sh' 2>/dev/null | head -5; then
  _report "possible HERMES_PASSWORD value in repo (see matches above)"
fi

if [ "${FAIL}" -ne 0 ]; then
  echo "" >&2
  echo "Push blocked. Fix issues above, then retry." >&2
  exit 1
fi

echo "  OK   push guard passed"
exit 0

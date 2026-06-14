#!/usr/bin/env bash
# Lisa install contract — explicit pass/fail for everything required for chat + voice.
# Run after install, after repair, or any time you are unsure what is missing.
#
# Usage:
#   ./scripts/verify-lisa-stack.sh
#   ./scripts/verify-lisa-stack.sh --quick    # skip slow chat inference probe
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
QUICK=0

while [ $# -gt 0 ]; do
  case "$1" in
    --quick) QUICK=1; shift ;;
    -h|--help)
      sed -n '2,10p' "$0"
      exit 0
      ;;
    *)
      echo "ERROR: unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

# shellcheck source=lib/detect-hermes.sh
source "${SCRIPT_DIR}/lib/detect-hermes.sh"
# shellcheck source=lib/network-detect.sh
source "${SCRIPT_DIR}/lib/network-detect.sh"
# shellcheck source=lib/health-probe.sh
source "${SCRIPT_DIR}/lib/health-probe.sh"

WS="${HERMES_WORKSPACE_DIR:-${HOME}/hermes-workspace}"
GW_PORT="${HERMES_GATEWAY_HOST_PORT:-8642}"
WS_PORT="${HERMES_WORKSPACE_HOST_PORT:-13000}"
CHAT_MODEL_ENV="${ROOT_DIR}/nemoclaw/lisa-chat-model.env"
export ROOT_DIR

FAIL=0
WARN=0

_ok() { echo "  ✓ $1"; }
_fail() { echo "  ✗ $1"; FAIL=1; }
_warn() { echo "  ! $1"; WARN=1; }

echo "=== Lisa stack verification ==="
echo "  Project:   ${ROOT_DIR}"
echo "  Workspace: ${WS}"
echo ""

echo "── Install artifacts"
if [ -f "${CHAT_MODEL_ENV}" ]; then
  # shellcheck source=/dev/null
  source "${CHAT_MODEL_ENV}"
  _ok "Chat model env (${LISA_CHAT_MODEL:-?})"
else
  _fail "Chat model env missing — run install step 6 (setup-ollama-model.sh)"
fi

if [ -f "${ROOT_DIR}/nemoclaw/.lisa-install.state" ]; then
  _ok "Install checkpoint present"
else
  _warn "Install checkpoint missing (ok if you never ran install.sh)"
fi

if [ -d "${ROOT_DIR}/.venv" ]; then
  _ok "Lisa Python .venv"
else
  _fail "Lisa .venv missing — run install step 2"
fi

if [ -f "${WS}/.env" ] && grep -q '^HERMES_API_TOKEN=.' "${WS}/.env" 2>/dev/null; then
  _ok "Workspace API token (.env)"
else
  _fail "Workspace HERMES_API_TOKEN missing — re-run install or repair-lisa-stack.sh"
fi

if grep -q '^LISA_BOOTSTRAP_READY=1' "${WS}/.env" 2>/dev/null; then
  _ok "Workspace bootstrap marker (session main)"
else
  _warn "Workspace not bootstrapped — run bootstrap-workspace-ready.sh"
fi

echo ""
echo "── Hermes gateway ↔ Ollama (required for chat)"
if command -v ollama >/dev/null 2>&1 && curl -sf --connect-timeout 2 http://127.0.0.1:11434/api/tags >/dev/null 2>&1; then
  _ok "Ollama responding :11434"
else
  _fail "Ollama not responding on :11434"
fi

if [ -n "${LISA_OLLAMA_TAG:-}" ] && command -v ollama >/dev/null 2>&1; then
  if ollama list 2>/dev/null | awk 'NR>1 {print $1}' | grep -qx "${LISA_OLLAMA_TAG}"; then
    _ok "Ollama model tag installed (${LISA_OLLAMA_TAG})"
  else
    _fail "Ollama model ${LISA_OLLAMA_TAG} not installed — ollama pull ${LISA_OLLAMA_TAG}"
  fi
fi

CONFIG_PATH="${HERMES_HOME:-${HOME}/.hermes}/config.yaml"
if command -v hermes >/dev/null 2>&1; then
  CONFIG_PATH="$(hermes config path 2>/dev/null || echo "${CONFIG_PATH}")"
fi

if python3 - "${CONFIG_PATH}" "${LISA_OLLAMA_TAG:-}" <<'PY'
import sys
from pathlib import Path
try:
    import yaml
except ImportError:
    print("missing_pyyaml")
    sys.exit(2)
path = Path(sys.argv[1])
tag = sys.argv[2]
if not path.is_file():
    print("no_config")
    sys.exit(1)
cfg = yaml.safe_load(path.read_text(encoding="utf-8")) or {}
providers = cfg.get("custom_providers") or []
has_ollama = any(
    isinstance(p, dict) and p.get("name") == "ollama"
    for p in providers
)
model = cfg.get("model")
if isinstance(model, dict):
    default = str(model.get("default") or "")
    provider = str(model.get("provider") or "")
    ctx = model.get("context_length") or model.get("ollama_num_ctx") or 0
else:
    default = str(model or "")
    provider = str(cfg.get("provider") or "")
    ctx = 0
if not has_ollama:
    print("no_ollama_provider")
    sys.exit(3)
if tag and default != tag:
    print(f"model_mismatch:{default}!={tag}")
    sys.exit(4)
if provider not in ("ollama", "custom"):
    print(f"bad_provider:{provider}")
    sys.exit(5)
try:
    ctx = int(ctx)
except (TypeError, ValueError):
    ctx = 0
if ctx and ctx < 65536:
    print(f"low_ctx:{ctx}")
    sys.exit(6)
print("ok")
PY
then
  _ok "Hermes config wired to Ollama (${CONFIG_PATH})"
else
  case "$?" in
    3) _fail "Hermes config missing custom_providers.ollama — run ./scripts/configure-hermes-ollama-gateway.sh" ;;
    4) _fail "Hermes default model does not match LISA_OLLAMA_TAG — run ./scripts/configure-hermes-ollama-gateway.sh" ;;
    5) _fail "Hermes provider not set to ollama — run ./scripts/configure-hermes-ollama-gateway.sh" ;;
    6) _fail "Hermes Ollama context < 65536 — run ./scripts/configure-hermes-ollama-gateway.sh" ;;
    *) _fail "Hermes config missing or unreadable (${CONFIG_PATH})" ;;
  esac
fi

echo ""
echo "── Lisa voice (Workspace send-stream auth)"
WS_PW="$(lisa_dotenv_get "${WS}/.env" "HERMES_PASSWORD" 2>/dev/null || lisa_dotenv_get "${WS}/.env" "HERMES_WORKSPACE_PASSWORD" 2>/dev/null || true)"
if [ -n "${WS_PW}" ]; then
  _ok "Workspace password available for voice bridge"
else
  _fail "HERMES_PASSWORD missing in ${WS}/.env — Lisa voice cannot authenticate"
fi

if curl -sf --connect-timeout 2 http://127.0.0.1:7861/health >/dev/null 2>&1; then
  if [ -n "${WS_PW}" ] && [ -x "${ROOT_DIR}/.venv/bin/python" ]; then
    if HERMES_WORKSPACE_PASSWORD="${WS_PW}" "${ROOT_DIR}/.venv/bin/python" - <<'PY'
import asyncio, os, sys
sys.path.insert(0, os.path.join(os.environ["ROOT_DIR"], "app"))
from pipecat_bots.workspace_bridge_llm import mint_workspace_session_token
async def main():
    tok = await mint_workspace_session_token("http://127.0.0.1:13000", os.environ["HERMES_WORKSPACE_PASSWORD"])
    sys.exit(0 if tok else 1)
asyncio.run(main())
PY
    then
      _ok "Voice bridge can mint Workspace session (HERMES_WORKSPACE_PASSWORD)"
    else
      _fail "Voice bridge password login failed — check HERMES_PASSWORD matches Workspace"
    fi
  fi
else
  _warn "Voice bridge not running — skipped session mint probe"
fi

echo ""
echo "── Running services"
if ! lisa_health_summary "  "; then
  FAIL=1
fi

if [ "${QUICK}" != "1" ] && [ -f "${WS}/.env" ]; then
  echo ""
  echo "── Chat inference (gateway)"
  TOKEN="$(grep -E '^HERMES_API_TOKEN=' "${WS}/.env" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"'"'"'"' || true)"
  MODEL="${LISA_CHAT_MODEL:-ollama/gemma4:e2b-gpu-32k}"
  if [ -n "${TOKEN}" ]; then
    RESP="$(curl -s --connect-timeout 3 --max-time 90 \
      -H "Authorization: Bearer ${TOKEN}" \
      -H "Content-Type: application/json" \
      -d "{\"model\":\"${MODEL}\",\"messages\":[{\"role\":\"user\",\"content\":\"ping\"}],\"max_tokens\":16}" \
      "http://127.0.0.1:${GW_PORT}/v1/chat/completions" 2>/dev/null || true)"
    if echo "${RESP}" | python3 -c "import sys,json; d=json.load(sys.stdin); c=d.get('choices',[{}])[0].get('message',{}).get('content',''); h=d.get('hermes',{}); sys.exit(0 if c and not h.get('failed') else 1)" 2>/dev/null; then
      _ok "Gateway chat completion (${MODEL})"
    elif echo "${RESP}" | grep -q 'No inference provider configured'; then
      _fail "Gateway chat: no inference provider — ./scripts/configure-hermes-ollama-gateway.sh"
    else
      _fail "Gateway chat failed — see /tmp/lisa-hermes-gateway.log"
    fi
  else
    _warn "Skipped gateway chat probe (no token)"
  fi
fi

echo ""
if [ "${FAIL}" = "0" ]; then
  echo "RESULT: READY — chat and core services should work."
  echo "  Open: $(lisa_primary_workspace_url "${WS_PORT}" "/chat/main")"
  if [ "${WARN}" != "0" ]; then
    echo "  (${WARN} optional warning(s) above)"
  fi
  exit 0
fi

echo "RESULT: NOT READY — fix ✗ items above, then re-run:"
echo "  ./scripts/repair-lisa-stack.sh"
echo "  ./scripts/verify-lisa-stack.sh"
exit 1

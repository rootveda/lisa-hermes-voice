#!/usr/bin/env bash
# Point Hermes gateway at local Ollama (required for Workspace chat).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
HERMES_HOME="${HERMES_HOME:-${HOME}/.hermes}"
OLLAMA_BASE_URL="${HERMES_OLLAMA_BASE_URL:-http://127.0.0.1:11434/v1}"
OLLAMA_TAG="${LISA_OLLAMA_TAG:-}"
OLLAMA_NUM_CTX="${HERMES_OLLAMA_NUM_CTX:-65536}"
RESTART_GATEWAY="${LISA_RESTART_GATEWAY:-1}"

if [ -f "${ROOT_DIR}/nemoclaw/lisa-chat-model.env" ]; then
  # shellcheck source=/dev/null
  source "${ROOT_DIR}/nemoclaw/lisa-chat-model.env"
  OLLAMA_TAG="${LISA_OLLAMA_TAG:-${OLLAMA_TAG}}"
fi

if [ -z "${OLLAMA_TAG}" ]; then
  echo "ERROR: LISA_OLLAMA_TAG not set — run scripts/setup-ollama-model.sh first" >&2
  exit 1
fi

if ! command -v hermes >/dev/null 2>&1; then
  echo "ERROR: hermes CLI missing" >&2
  exit 1
fi

CONFIG_PATH="$(hermes config path 2>/dev/null || echo "${HERMES_HOME}/config.yaml")"
ENV_PATH="$(hermes config env-path 2>/dev/null || echo "${HERMES_HOME}/.env")"

python3 - <<PY
import os
from pathlib import Path

try:
    import yaml
except ImportError:
    raise SystemExit("ERROR: PyYAML required (pip install pyyaml)")

config_path = Path("${CONFIG_PATH}")
env_path = Path("${ENV_PATH}")
tag = "${OLLAMA_TAG}"
base_url = "${OLLAMA_BASE_URL}".rstrip("/")
num_ctx = int("${OLLAMA_NUM_CTX}")

cfg = {}
if config_path.is_file():
    loaded = yaml.safe_load(config_path.read_text(encoding="utf-8"))
    if isinstance(loaded, dict):
        cfg = loaded

model_block = cfg.get("model")
if isinstance(model_block, dict):
    model_block = {**model_block}
else:
    model_block = {}
model_block["default"] = tag
model_block["provider"] = "ollama"
model_block["base_url"] = base_url
model_block["context_length"] = num_ctx
model_block["ollama_num_ctx"] = num_ctx
cfg["model"] = model_block
cfg["provider"] = "ollama"

providers = [
    entry for entry in (cfg.get("custom_providers") or [])
    if isinstance(entry, dict) and entry.get("name") != "ollama"
]
providers.append({
    "name": "ollama",
    "base_url": base_url,
    "api_key": "ollama",
    "api_mode": "chat_completions",
})
cfg["custom_providers"] = providers

config_path.parent.mkdir(parents=True, exist_ok=True)
config_path.write_text(yaml.dump(cfg, sort_keys=False), encoding="utf-8")
print(f"  ok     Hermes gateway → ollama/{tag} @ {base_url}")
print(f"         config: {config_path}")

if env_path.is_file():
    lines = env_path.read_text(encoding="utf-8").splitlines()
else:
    lines = []
out = []
seen_key = False
for line in lines:
    if line.startswith("OLLAMA_API_KEY="):
        out.append("OLLAMA_API_KEY=ollama")
        seen_key = True
    else:
        out.append(line)
if not seen_key:
    if out and out[-1].strip():
        out.append("")
    out.append("OLLAMA_API_KEY=ollama")
env_path.parent.mkdir(parents=True, exist_ok=True)
env_path.write_text("\n".join(out).rstrip() + "\n", encoding="utf-8")
PY

if [ "${RESTART_GATEWAY}" = "1" ]; then
  GW_PORT="${HERMES_GATEWAY_HOST_PORT:-8642}"
  if curl -sf --connect-timeout 2 "http://127.0.0.1:${GW_PORT}/health" >/dev/null 2>&1; then
    echo "  → Restarting Hermes gateway to load Ollama config…"
    pkill -f 'hermes gateway run' 2>/dev/null || true
    sleep 1
    nohup hermes gateway run --replace >>/tmp/lisa-hermes-gateway.log 2>&1 &
    echo $! >/tmp/lisa-hermes-gateway.pid
    for _ in $(seq 1 30); do
      if curl -sf --connect-timeout 2 "http://127.0.0.1:${GW_PORT}/health" >/dev/null 2>&1; then
        echo "  ✓ Hermes gateway restarted"
        break
      fi
      sleep 1
    done
  fi
fi

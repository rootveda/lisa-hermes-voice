#!/usr/bin/env bash
# Lisa — Hermes Voice guided installer (Hermes + Ollama + Lisa voice, one-shot ready).
#
# Fresh install (two commands):
#   ./scripts/clear-for-fresh-install.sh --wipe-chats
#   ./scripts/install.sh
#
# Usage:
#   ./scripts/install.sh
#   ./scripts/install.sh --workspace /path/to/hermes-workspace
#   ./scripts/install.sh --non-interactive --integrate --yes-all --lan --workspace ~/hermes-workspace
#   ./scripts/install.sh --resume
#   ./scripts/install.sh --from-step 6
#   ./scripts/install.sh --reset-state
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${ROOT_DIR}"

# shellcheck source=lib/banner.sh
source "${SCRIPT_DIR}/lib/banner.sh"
# shellcheck source=lib/detect-hermes.sh
source "${SCRIPT_DIR}/lib/detect-hermes.sh"
# shellcheck source=lib/prompt.sh
source "${SCRIPT_DIR}/lib/prompt.sh"
# shellcheck source=lib/gpu-detect.sh
source "${SCRIPT_DIR}/lib/gpu-detect.sh"
# shellcheck source=lib/network-detect.sh
source "${SCRIPT_DIR}/lib/network-detect.sh"
# shellcheck source=lib/lisa-install-state.sh
source "${SCRIPT_DIR}/lib/lisa-install-state.sh"
# shellcheck source=lib/health-probe.sh
source "${SCRIPT_DIR}/lib/health-probe.sh"

NON_INTERACTIVE=0
RESUME=0
FROM_STEP=""
RESET_STATE=0
INTEGRATE=""
WORKSPACE_ARG=""
DOWNLOAD_MODELS_YES=0
OLLAMA_YES=0
START_STACK_YES=0
YES_ALL=0
LAN_HTTPS_YES=0
OLLAMA_MODEL=""
LISA_ACCESS_MODE=""

while [ $# -gt 0 ]; do
  case "$1" in
    --non-interactive) NON_INTERACTIVE=1; shift ;;
    --integrate) INTEGRATE=1; shift ;;
    --no-integrate) INTEGRATE=0; shift ;;
    --yes-download-models) DOWNLOAD_MODELS_YES=1; shift ;;
    --yes-ollama) OLLAMA_YES=1; shift ;;
    --yes-start-stack) START_STACK_YES=1; shift ;;
    --yes-all) YES_ALL=1; DOWNLOAD_MODELS_YES=1; OLLAMA_YES=1; START_STACK_YES=1; shift ;;
    --yes-lan-https) LAN_HTTPS_YES=1; shift ;;
    --access)
      LISA_ACCESS_MODE="${2:-}"
      case "${LISA_ACCESS_MODE}" in
        local|lan) ;;
        *) echo "ERROR: --access must be local or lan" >&2; exit 1 ;;
      esac
      shift 2
      ;;
    --lan) LISA_ACCESS_MODE=lan; shift ;;
    --resume) RESUME=1; shift ;;
    --from-step)
      FROM_STEP="${2:-}"
      case "${FROM_STEP}" in
        [1-9]) ;;
        *) echo "ERROR: --from-step must be 1-9" >&2; exit 1 ;;
      esac
      shift 2
      ;;
    --reset-state) RESET_STATE=1; shift ;;
    --ollama-model) OLLAMA_MODEL="${2:-}"; shift 2 ;;
    --workspace)
      WORKSPACE_ARG="${2:-}"
      [ -n "${WORKSPACE_ARG}" ] || { echo "ERROR: --workspace requires a path" >&2; exit 1; }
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

[ "${YES_ALL}" = "1" ] && NON_INTERACTIVE=1
[ "${YES_ALL}" = "1" ] && [ -z "${LISA_ACCESS_MODE}" ] && LISA_ACCESS_MODE=lan
[ "${YES_ALL}" = "1" ] && [ "${LISA_ACCESS_MODE}" = "lan" ] && LAN_HTTPS_YES=1

_need_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "ERROR: missing required command: $1" >&2
    exit 1
  fi
}

_step() {
  echo ""
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "  $1"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo ""
}

_skip_phase() {
  local num="$1" key="$2"
  if [ -n "${FROM_STEP}" ]; then
    [ "${num}" -lt "${FROM_STEP}" ] && return 0
    return 1
  fi
  if [ "${RESUME}" = "1" ] && lisa_state_done "${key}"; then
    return 0
  fi
  return 1
}

_restore_workspace_context() {
  if ! WORKSPACE_DIR="$(_resolve_workspace_for_install 2>/dev/null)"; then
    echo "ERROR: cannot resume — Hermes Workspace not found." >&2
    exit 1
  fi
  if [ -z "${LISA_ACCESS_MODE}" ]; then
    LISA_ACCESS_MODE="$(lisa_state_get LISA_ACCESS_MODE 2>/dev/null || echo local)"
  fi
  export LISA_ACCESS_MODE
  export LISA_STACK_BIND_HOST="$(lisa_stack_bind_host)"
  export HERMES_WORKSPACE_HOST="${LISA_STACK_BIND_HOST}"
  export HERMES_VOICE_HOST="${LISA_STACK_BIND_HOST}"
}

_load_chat_model_env() {
  if [ -f "${ROOT_DIR}/nemoclaw/lisa-chat-model.env" ]; then
    # shellcheck source=/dev/null
    source "${ROOT_DIR}/nemoclaw/lisa-chat-model.env"
  fi
}

_check_voice_compat() {
  _step "Step 1/9 — System check (Lisa voice needs NVIDIA + Docker)"
  # shellcheck source=lib/node-path.sh
  source "${SCRIPT_DIR}/lib/node-path.sh"
  lisa_prefer_node22
  _need_cmd python3
  _need_cmd curl
  _need_cmd docker
  _need_cmd node
  if ! docker info >/dev/null 2>&1; then
    echo "ERROR: Docker daemon is not running. Start Docker and re-run this installer." >&2
    exit 1
  fi
  if ! command -v nvidia-smi >/dev/null 2>&1 || ! nvidia-smi -L >/dev/null 2>&1; then
    echo "ERROR: NVIDIA GPU required (nvidia-smi). Lisa voice does not run on CPU-only or Mac." >&2
    exit 1
  fi
  local major gpu vram
  major="$(node -p "process.versions.node.split('.')[0]" 2>/dev/null || echo 0)"
  if [ "${major}" -lt 22 ] 2>/dev/null; then
    echo "ERROR: Node.js 22+ required (found ${major}). Install Node 22+ and re-run." >&2
    exit 1
  fi
  gpu="$(lisa_gpu_name)"
  vram="$(lisa_gpu_total_vram_mb)"
  echo "  ✓ NVIDIA GPU: ${gpu} (${vram} MB)"
  echo "  ✓ Docker running"
  echo "  ✓ Node.js ${major}"
  echo ""
  echo "  Lisa will install: Hermes agent → Workspace → Ollama (under 20B) → Lisa voice → bootstrap session main."
}

_setup_python_venv() {
  _step "Step 2/9 — Python environment (Lisa .venv)"
  echo "  All Lisa Python packages and scripts run inside: ${ROOT_DIR}/.venv"
  echo ""
  bash "${SCRIPT_DIR}/setup_environment.sh"
}

_install_hermes_agent_step() {
  _step "Step 3/9 — Hermes agent (API gateway for Workspace chat)"
  NON_INTERACTIVE="${NON_INTERACTIVE}" bash "${SCRIPT_DIR}/install-hermes-agent.sh"
}

_lisa_env_set() {
  local file="$1" key="$2" value="$3"
  if grep -q "^export ${key}=" "${file}" 2>/dev/null; then
    sed -i.bak "s|^export ${key}=.*|export ${key}=\"${value}\"|" "${file}" 2>/dev/null || \
      sed -i '' "s|^export ${key}=.*|export ${key}=\"${value}\"|" "${file}" 2>/dev/null || true
  else
    printf 'export %s="%s"\n' "${key}" "${value}" >>"${file}"
  fi
}

_ask_network_access_mode() {
  if [ -n "${LISA_ACCESS_MODE}" ]; then
    :
  elif [ "${NON_INTERACTIVE}" = "1" ]; then
    LISA_ACCESS_MODE=local
  else
    echo ""
    echo "  How will you open Hermes Workspace?"
    echo "    • This computer only — http://127.0.0.1:13000 (most private)"
    echo "    • This computer + LAN devices — phone/tablet/other PCs on your network"
    echo ""
    if lisa_prompt_yes_no "Allow access from other devices on your network (LAN)?"; then
      LISA_ACCESS_MODE=lan
    else
      LISA_ACCESS_MODE=local
    fi
  fi

  export LISA_ACCESS_MODE
  export LISA_STACK_BIND_HOST="$(lisa_stack_bind_host)"
  export HERMES_WORKSPACE_HOST="${LISA_STACK_BIND_HOST}"
  export HERMES_VOICE_HOST="${LISA_STACK_BIND_HOST}"

  if [ "${LISA_ACCESS_MODE}" = "lan" ]; then
    local ip
    ip="$(lisa_primary_lan_ip)"
    echo "  ✓ LAN access (bind 0.0.0.0${ip:+ — e.g. http://${ip}:13000})"
    echo "  note Allow TCP ports 13000, 7861, 13080, 8088 in your firewall for LAN clients"
    echo "  note Browsers block the mic on http://LAN-IP — use HTTPS :13080 for Lisa on phones"
    _ask_lan_https
  else
    echo "  ✓ Local access only (127.0.0.1)"
  fi
}

_ask_lan_https() {
  [ "${LISA_ACCESS_MODE}" = "lan" ] || return 0
  if [ "${LAN_HTTPS_YES}" = "1" ]; then
    return 0
  fi
  if [ "${NON_INTERACTIVE}" = "1" ]; then
    return 0
  fi
  echo ""
  echo "  For Lisa voice from phones/tablets on Wi‑Fi, browsers require HTTPS."
  echo "  Lisa can install nginx with a self-signed cert (needs sudo once):"
  echo "    Workspace  https://<LAN-IP>:13080/chat/main"
  echo "    Voice WSS  wss://<LAN-IP>:8088/ws/mobile-voice"
  echo ""
  if lisa_prompt_yes_no "Set up LAN HTTPS now (recommended for Lisa mic on other devices)?"; then
    LAN_HTTPS_YES=1
  fi
}

_apply_network_access_config() {
  local ws="$1"
  local target="${ROOT_DIR}/nemoclaw/hermes-voice.env"
  local bind_host env_file current_host

  bind_host="$(lisa_stack_bind_host)"
  _lisa_env_set "${target}" "LISA_ACCESS_MODE" "${LISA_ACCESS_MODE}"
  _lisa_env_set "${target}" "HERMES_WORKSPACE_HOST" "${bind_host}"
  _lisa_env_set "${target}" "HERMES_VOICE_HOST" "${bind_host}"

  env_file="${ws}/.env"
  [ -f "${env_file}" ] || return 0

  current_host="$(grep -E '^HOST=' "${env_file}" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"'"'"'"' || true)"

  if [ "${LISA_ACCESS_MODE}" = "lan" ]; then
    if [ "${current_host}" = "0.0.0.0" ]; then
      echo "  ok     Workspace HOST=0.0.0.0 (LAN)"
    elif [ "${NON_INTERACTIVE}" = "1" ] || lisa_prompt_yes_no "Set Workspace HOST=0.0.0.0 so LAN devices can connect?"; then
      if grep -q '^HOST=' "${env_file}" 2>/dev/null; then
        sed -i.bak 's/^HOST=.*/HOST=0.0.0.0/' "${env_file}" 2>/dev/null || \
          sed -i '' 's/^HOST=.*/HOST=0.0.0.0/' "${env_file}" 2>/dev/null || true
      else
        printf '\nHOST=0.0.0.0\n' >>"${env_file}"
      fi
      echo "  ✓ Workspace HOST=0.0.0.0 (LAN)"
    else
      echo "  WARN   LAN chosen but Workspace HOST unchanged — only this PC may connect" >&2
    fi
  fi

  if grep -q '^COOKIE_SECURE=' "${env_file}" 2>/dev/null; then
    sed -i.bak 's/^COOKIE_SECURE=.*/COOKIE_SECURE=0/' "${env_file}" 2>/dev/null || \
      sed -i '' 's/^COOKIE_SECURE=.*/COOKIE_SECURE=0/' "${env_file}" 2>/dev/null || true
  else
    printf '\nCOOKIE_SECURE=0\n' >>"${env_file}"
  fi
  echo "  ok     COOKIE_SECURE=0 (HTTP login works on LAN and localhost)"
  lisa_write_internal_workspace_env "${ws}"
  lisa_sync_voice_workspace_password "${ws}" "${ROOT_DIR}/nemoclaw/hermes-voice.env"
}

_install_hermes_workspace_step() {
  _step "Step 4/9 — Hermes Workspace (UI for chat + Lisa button)"
  _ask_network_access_mode

  if WORKSPACE_DIR="$(_resolve_workspace_for_install 2>/dev/null)"; then
    echo "  Found existing checkout:"
    echo "    ${WORKSPACE_DIR}"
    return 0
  fi

  if [ "${NON_INTERACTIVE}" = "1" ]; then
    echo "ERROR: Hermes Workspace not found. Use --workspace or install Hermes first." >&2
    exit 1
  fi

  echo "  Hermes Workspace was not found on this machine."
  if ! lisa_prompt_yes_no "Install Hermes Workspace now? (clone + build to ~/hermes-workspace)"; then
    echo "ERROR: Lisa requires Hermes Workspace." >&2
    exit 1
  fi

  WORKSPACE_DIR="$(LISA_STACK_BIND_HOST="${LISA_STACK_BIND_HOST}" bash "${SCRIPT_DIR}/install-hermes-workspace.sh" | tail -1)"
  if ! lisa_is_hermes_workspace_dir "${WORKSPACE_DIR}"; then
    echo "ERROR: Hermes Workspace install failed." >&2
    exit 1
  fi
}

_resolve_workspace_for_install() {
  local ws=""
  if [ -n "${WORKSPACE_ARG}" ]; then
    ws="$(cd "${WORKSPACE_ARG}" && pwd)"
    if ! lisa_is_hermes_workspace_dir "${ws}"; then
      echo "ERROR: not a Hermes Workspace tree: ${ws}" >&2
      exit 1
    fi
    printf '%s\n' "${ws}"
    return 0
  fi
  if ws="$(lisa_resolve_hermes_workspace 2>/dev/null)"; then
    printf '%s\n' "${ws}"
    return 0
  fi
  return 1
}

_bootstrap_lisa_env() {
  _step "Step 5/9 — Lisa voice config + ASR/TTS models"
  local example="${ROOT_DIR}/nemoclaw/hermes-voice.env.example"
  local target="${ROOT_DIR}/nemoclaw/hermes-voice.env"
  if [ ! -f "${example}" ]; then
    echo "ERROR: missing ${example}" >&2
    exit 1
  fi
  if [ ! -f "${target}" ]; then
    cp "${example}" "${target}"
    echo "  created ${target}"
  else
    echo "  ok     ${target}"
  fi
  if ! grep -q '^export HERMES_VOICE_ASSETS=' "${target}" 2>/dev/null; then
    printf '\nexport HERMES_VOICE_ASSETS="%s/assets"\n' "${ROOT_DIR}" >>"${target}"
  fi
  lisa_sync_voice_workspace_password "${WORKSPACE_DIR}" "${target}"
  chmod 600 "${target}" 2>/dev/null || true
  _apply_network_access_config "${WORKSPACE_DIR}"

  local asset_args=(--banner)
  [ "${DOWNLOAD_MODELS_YES}" = "1" ] && asset_args+=(--yes)
  [ "${NON_INTERACTIVE}" = "1" ] && asset_args+=(--non-interactive)
  bash "${SCRIPT_DIR}/install-voice-assets.sh" "${asset_args[@]}"
}

_setup_ollama_step() {
  _step "Step 6/9 — Local LLM (Ollama under 20B — required for Lisa chat + voice)"
  local ollama_args=()
  [ "${OLLAMA_YES}" = "1" ] && ollama_args+=(--yes)
  [ "${NON_INTERACTIVE}" = "1" ] && ollama_args+=(--non-interactive)
  [ -n "${OLLAMA_MODEL}" ] && ollama_args+=(--model "${OLLAMA_MODEL}")
  bash "${SCRIPT_DIR}/setup-ollama-model.sh" "${ollama_args[@]}" | tee /tmp/lisa-ollama-step.log | tail -1
  _load_chat_model_env
  if [ -n "${LISA_CHAT_MODEL:-}" ]; then
    echo "  ✓ Chat model: ${LISA_CHAT_MODEL} (${LISA_CHAT_MODEL_SOURCE:-resolved})"
  fi
}

_integrate_and_build() {
  local ws="$1"
  _step "Step 7/9 — Lisa UI hook (Lisa button + microphone in Workspace)"

  echo "  Workspace: ${ws}"
  echo ""

  if [ -z "${INTEGRATE}" ]; then
    if [ "${NON_INTERACTIVE}" = "1" ]; then
      INTEGRATE=1
    elif lisa_prompt_yes_no "Integrate Lisa into this Hermes Workspace?"; then
      INTEGRATE=1
    else
      INTEGRATE=0
    fi
  fi

  if [ "${INTEGRATE}" != "1" ]; then
    echo "  Skipped UI integration."
    return 1
  fi

  bash "${SCRIPT_DIR}/integrate-workspace-voice.sh" "${ws}"
  echo "  → Rebuilding Workspace (pnpm build)…"
  # shellcheck source=lib/node-path.sh
  source "${SCRIPT_DIR}/lib/node-path.sh"
  lisa_prefer_node22
  (cd "${ws}" && pnpm build)
  echo "  ✓ Workspace rebuilt with Lisa hook"
  return 0
}

_start_stack_step() {
  local ws="$1"
  _step "Step 8/9 — Start everything"

  if [ "${START_STACK_YES}" != "1" ] && [ "${NON_INTERACTIVE}" != "1" ]; then
    if ! lisa_prompt_yes_no "Start Hermes gateway, Workspace, and Lisa voice now?"; then
      echo "  Skipped auto-start. Run later:"
      echo "    ./scripts/start-lisa-stack.sh"
      return 1
    fi
  elif [ "${NON_INTERACTIVE}" = "1" ] && [ "${START_STACK_YES}" != "1" ]; then
    return 1
  fi

  export HERMES_WORKSPACE_DIR="${ws}"
  if bash "${SCRIPT_DIR}/start-lisa-stack.sh"; then
    return 0
  fi
  echo "  ERROR: Stack did not start. Fix errors above, then run:" >&2
  echo "    export HERMES_WORKSPACE_DIR=\"${ws}\"" >&2
  echo "    ./scripts/start-lisa-stack.sh" >&2
  return 1
}

_setup_lan_https_step() {
  [ "${LISA_ACCESS_MODE}" = "lan" ] || return 0
  [ "${LAN_HTTPS_YES}" = "1" ] || return 0
  if lisa_lan_https_healthy; then
    echo "  ok     LAN HTTPS nginx running"
    return 0
  fi
  if lisa_lan_https_needs_repair; then
    echo "  WARN   LAN HTTPS config is stale or nginx is down — reinstalling…" >&2
  fi
  if [ ! -f "${ROOT_DIR}/network/scripts/network-proxy.sh" ]; then
    echo "  WARN   network-proxy.sh missing — skip LAN HTTPS" >&2
    return 0
  fi
  echo ""
  echo "  → Installing LAN HTTPS proxy (nginx :13080 + WSS :8088)…"
  if bash "${ROOT_DIR}/network/scripts/network-proxy.sh" install "${ROOT_DIR}"; then
    if lisa_lan_https_healthy; then
      echo "  ✓ LAN HTTPS ready"
      return 0
    fi
    echo "  WARN   LAN HTTPS install finished but proxy is not reachable" >&2
    return 0
  fi
  echo "  WARN   LAN HTTPS install failed — use HTTP on this PC only, or run:" >&2
  echo "         sudo ${ROOT_DIR}/network/scripts/network-proxy.sh install ${ROOT_DIR}" >&2
  return 0
}

_bootstrap_and_verify_step() {
  local ws="$1"
  _step "Step 9/9 — Bootstrap session main + health + e2e"

  export HERMES_WORKSPACE_DIR="${ws}"
  _load_chat_model_env

  if ! bash "${SCRIPT_DIR}/bootstrap-workspace-ready.sh"; then
    echo "ERROR: Workspace bootstrap failed. See logs above." >&2
    return 1
  fi

  if ! lisa_health_summary "  "; then
    echo "  WARN   Some health checks failed — trying repair hint below" >&2
  fi

  echo ""
  echo "  Running install contract verification…"
  if ! bash "${SCRIPT_DIR}/verify-lisa-stack.sh" --quick; then
    echo "" >&2
    echo "ERROR: Install verification failed. Fix items above, then:" >&2
    echo "  ./scripts/repair-lisa-stack.sh" >&2
    echo "  ./scripts/verify-lisa-stack.sh" >&2
    return 1
  fi

  if [ "${YES_ALL}" = "1" ]; then
    echo ""
    echo "  Running stack e2e (text chat + voice bridge)…"
    export LISA_WORKSPACE_URL="http://127.0.0.1:${HERMES_WORKSPACE_HOST_PORT:-13000}"
    export LISA_TEST_MODEL="${LISA_CHAT_MODEL:-}"
    export LISA_BOOTSTRAP_SESSION="${LISA_BOOTSTRAP_SESSION:-main}"
    if ! "${ROOT_DIR}/.venv/bin/python" "${SCRIPT_DIR}/test-stack-e2e.py"; then
      echo "" >&2
      echo "ERROR: Stack e2e failed. Logs:" >&2
      echo "  Workspace: /tmp/hermes-voice-workspace.log" >&2
      echo "  Voice:     /tmp/lisa-voice-bridge.log (if present)" >&2
      echo "  Ollama:    /tmp/lisa-ollama.log" >&2
      return 1
    fi
    echo "  ✓ Stack e2e passed"
  else
    echo "  Skipped e2e (use --yes-all to run automatically)"
  fi
  return 0
}

_workspace_password() {
  local ws="$1" env_file="${ws}/.env" pw=""
  if [ -f "${env_file}" ]; then
    pw="$(grep -E '^HERMES_PASSWORD=' "${env_file}" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"'"'"'"' || true)"
    if [ -z "${pw}" ]; then
      pw="$(grep -E '^HERMES_WORKSPACE_PASSWORD=' "${env_file}" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"'"'"'"' || true)"
    fi
  fi
  printf '%s' "${pw}"
}

_print_success() {
  local ws="$1" integrated="$2" started="$3" bootstrapped="$4"
  local pw model port chat_path
  pw="$(_workspace_password "${ws}")"
  _load_chat_model_env
  model="${LISA_CHAT_MODEL:-unknown}"
  port="${HERMES_WORKSPACE_HOST_PORT:-13000}"
  chat_path="/chat/main"

  echo ""
  if [ "${started}" = "1" ]; then
    echo "  Bookmark this URL:"
    if lisa_lan_https_healthy; then
      echo "    $(lisa_primary_workspace_https_url "${chat_path}")"
      echo ""
      lisa_print_lan_https_urls "${chat_path}" "  " "0"
      echo ""
      echo "  HTTP (this PC only — mic works on localhost):"
      lisa_print_workspace_urls "${port}" "  " "${chat_path}"
    else
      echo "    $(lisa_primary_workspace_url "${port}" "${chat_path}")"
      echo ""
      echo "  All ways to open Hermes Workspace:"
      lisa_print_workspace_urls "${port}" "  " "${chat_path}"
      if [ "${LISA_ACCESS_MODE:-}" = "lan" ]; then
        echo ""
        echo "  LAN mic tip: run sudo ./network/scripts/network-proxy.sh install"
        echo "               then open https://$(lisa_primary_lan_ip || echo '<LAN-IP>'):13080${chat_path}"
      fi
    fi
    if [ -n "${pw}" ]; then
      echo ""
      echo "  Login password: ${pw}"
    fi
    echo ""
    if [ "${bootstrapped}" = "1" ]; then
      echo "  Chat ready on session main — model ${model} — click Lisa to talk."
    else
      echo "  Open /chat/main, then click Lisa to talk."
      echo "  Model: ${model}"
    fi
    echo ""
  else
    echo "  Start the stack:"
    echo "    export HERMES_WORKSPACE_DIR=\"${ws}\""
    echo "    ./scripts/start-lisa-stack.sh"
    echo "    ./scripts/bootstrap-workspace-ready.sh"
    echo ""
    echo "  Then open:"
    lisa_print_workspace_urls "${port}" "  " "${chat_path}"
  fi
  if [ "${integrated}" != "1" ]; then
    echo ""
    echo "  Note: Lisa UI hook was not integrated. Re-run:"
    echo "    ./scripts/install.sh --workspace \"${ws}\" --integrate"
  fi
  echo ""
  echo "  Docs: docs/INSTALL.md"
  echo ""
}

# --- main ---
print_hermes_voice_banner
echo "  Guided install — Hermes + Ollama (under 20B) + Lisa voice + bootstrap session main."
echo ""

if [ "${NON_INTERACTIVE}" = "1" ] || [ "${YES_ALL}" = "1" ]; then
  echo "  Mode: automated (--yes-all / --non-interactive) — no y/n prompts."
else
  echo "  Mode: interactive — you'll be asked y/n about LAN, voice models, Ollama, integrate, and start."
  echo "        (Skip prompts with --yes-all)"
fi
echo ""

if [ "${RESET_STATE}" = "1" ]; then
  lisa_state_clear
  echo "  Cleared install checkpoint (${LISA_STATE_FILE})."
fi
if [ "${RESUME}" = "1" ] || [ -n "${FROM_STEP}" ]; then
  echo "  Resuming install (checkpoint: ${LISA_STATE_FILE})."
  echo ""
fi

if _skip_phase 1 step_system; then echo "  ↳ Step 1 already done — skipping system check"; else
  _check_voice_compat; lisa_state_mark step_system
fi

if _skip_phase 2 step_venv; then echo "  ↳ Step 2 already done — skipping Python venv"; else
  _setup_python_venv; lisa_state_mark step_venv
fi

if _skip_phase 3 step_hermes_agent; then echo "  ↳ Step 3 already done — skipping Hermes agent"; else
  _install_hermes_agent_step; lisa_state_mark step_hermes_agent
fi

WORKSPACE_DIR=""
if _skip_phase 4 step_workspace; then
  echo "  ↳ Step 4 already done — using existing Hermes Workspace"
  _restore_workspace_context
else
  _install_hermes_workspace_step
  lisa_state_set LISA_ACCESS_MODE "${LISA_ACCESS_MODE}"
  lisa_state_mark step_workspace
fi

export HERMES_WORKSPACE_DIR="${WORKSPACE_DIR}"

if _skip_phase 5 step_voice_assets; then echo "  ↳ Step 5 already done — skipping Lisa voice config + assets"; else
  _bootstrap_lisa_env; lisa_state_mark step_voice_assets
fi

if _skip_phase 6 step_ollama; then
  echo "  ↳ Step 6 already done — loading chat model env"
  _load_chat_model_env
  if [ -f "${ROOT_DIR}/nemoclaw/lisa-chat-model.env" ]; then
    bash "${SCRIPT_DIR}/configure-hermes-ollama-gateway.sh" || true
  fi
else
  _setup_ollama_step
  lisa_state_mark step_ollama
fi

INTEGRATED=0
if _skip_phase 7 step_integrate; then
  echo "  ↳ Step 7 already done — skipping Lisa UI integration"
  INTEGRATED=1
elif _integrate_and_build "${WORKSPACE_DIR}"; then
  INTEGRATED=1
  lisa_state_mark step_integrate
fi

STARTED=0
if _skip_phase 8 step_start; then
  echo "  ↳ Step 8 already done — assuming stack running"
  STARTED=1
elif _start_stack_step "${WORKSPACE_DIR}"; then
  STARTED=1
  lisa_state_mark step_start
fi

BOOTSTRAPPED=0
E2E_OK=1
if [ "${STARTED}" = "1" ]; then
  _setup_lan_https_step || true
  if _skip_phase 9 step_bootstrap; then
    echo "  ↳ Step 9 already done — skipping bootstrap/e2e"
    BOOTSTRAPPED=1
  elif _bootstrap_and_verify_step "${WORKSPACE_DIR}"; then
    BOOTSTRAPPED=1
    lisa_state_mark step_bootstrap
  else
    E2E_OK=0
  fi
fi

_print_success "${WORKSPACE_DIR}" "${INTEGRATED}" "${STARTED}" "${BOOTSTRAPPED}"

if [ "${STARTED}" = "1" ] && [ "${E2E_OK}" != "1" ]; then
  exit 1
fi

if [ "${NON_INTERACTIVE}" != "1" ] && [ "${YES_ALL}" != "1" ] && [ "${RESUME}" != "1" ] && [ -z "${FROM_STEP}" ]; then
  if lisa_state_done step_bootstrap 2>/dev/null; then
    echo ""
    echo "  Note: install checkpoint shows all steps complete. Re-run with --reset-state to"
    echo "        go through interactive prompts again (or delete nemoclaw/.lisa-install.state)."
    echo ""
  fi
fi

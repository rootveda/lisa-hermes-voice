#!/usr/bin/env bash
#
# Hermes Voice backend: ASR + GPU XTTS + optional local LLM + WebSocket bridge.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
APP_DIR="${ROOT_DIR}/app"
REPO_ROOT="${ROOT_DIR}"

# shellcheck source=lib/venv.sh
source "${SCRIPT_DIR}/lib/venv.sh"

VOICE_ENV="${ROOT_DIR}/nemoclaw/hermes-voice.env"
WORKSPACE_ENV="${LISA_HERMES_WORKSPACE_ENV:-}"
VOICE_PID_FILE="${HERMES_VOICE_PID_FILE:-/tmp/hermes_voice_bridge.pid}"
VOICE_LOG="${HERMES_VOICE_LOG:-/tmp/hermes-voice-bridge.log}"
ARBITRATOR_PID_FILE="${HERMES_LLM_ARBITRATOR_PID_FILE:-/tmp/hermes_llm_arbitrator.pid}"
ARBITRATOR_LOG="${HERMES_LLM_ARBITRATOR_LOG:-/tmp/hermes_llm_arbitrator.log}"
STACK_MODE_FILE="${HERMES_STACK_MODE_FILE:-/tmp/hermes_stack_mode.txt}"
ASR_IDLE_PID_FILE="${HERMES_ASR_IDLE_PID_FILE:-/tmp/hermes_asr_idle_watch.pid}"

_sync_workspace_password_for_voice() {
  if [ -n "${HERMES_WORKSPACE_PASSWORD:-}" ]; then
    return 0
  fi
  local ws_dir="${HERMES_WORKSPACE_DIR:-${HOME}/hermes-workspace}"
  local ws_env="${ws_dir}/.env"
  local pw=""
  [ -f "${ws_env}" ] || return 0
  pw="$(grep -E '^HERMES_PASSWORD=' "${ws_env}" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"'"'"'"' || true)"
  if [ -z "${pw}" ]; then
    pw="$(grep -E '^HERMES_WORKSPACE_PASSWORD=' "${ws_env}" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"'"'"'"' || true)"
  fi
  [ -n "${pw}" ] && export HERMES_WORKSPACE_PASSWORD="${pw}"
}

# Vendored plugin assets (see scripts/install-voice-assets.sh).
HERMES_VOICE_ASSETS="${HERMES_VOICE_ASSETS:-${ROOT_DIR}/assets}"
HERMES_VOICE_LEGACY_REPO="${HERMES_VOICE_LEGACY_REPO:-}"

unload_ollama_gpu_runners() {
  local pause_sec="${1:-4}"
  command -v ollama >/dev/null 2>&1 || return 0
  echo "  Unloading Ollama GPU runners..."
  for _m in gemma4:26b-a4b-it-q4_K_M gemma4:31b gemma4:e2b-it-q4_K_M gemma4:e4b; do
    ollama stop "${_m}" >/dev/null 2>&1 || true
  done
  if ollama ps >/dev/null 2>&1; then
    while IFS= read -r _n; do
      [ -n "${_n}" ] && ollama stop "${_n}" >/dev/null 2>&1 || true
    done < <(ollama ps 2>/dev/null | awk 'NR>1 {print $1}')
  fi
  sleep "${pause_sec}"
}

_load_env() {
  if [ -f "${VOICE_ENV}" ]; then
    set -a
    # shellcheck source=/dev/null
    source "${VOICE_ENV}"
    set +a
  fi
  if [ -f "${WORKSPACE_ENV}" ]; then
    set -a
    # shellcheck source=/dev/null
    source "${WORKSPACE_ENV}"
    set +a
  fi

  _sync_workspace_password_for_voice

  if [ -f "${ROOT_DIR}/nemoclaw/lisa-chat-model.env" ]; then
    # shellcheck source=/dev/null
    source "${ROOT_DIR}/nemoclaw/lisa-chat-model.env"
    export LISA_CHAT_MODEL="${LISA_CHAT_MODEL:-}"
    export LISA_OLLAMA_TAG="${LISA_OLLAMA_TAG:-}"
    if [ -n "${LISA_OLLAMA_TAG:-}" ] && [ -z "${HERMES_OLLAMA_MODEL:-}" ]; then
      export HERMES_OLLAMA_MODEL="${LISA_OLLAMA_TAG}"
    fi
  fi

  export HERMES_VOICE_PLUGIN="${HERMES_VOICE_PLUGIN:-1}"
  export HERMES_VOICE_ASSETS="${HERMES_VOICE_ASSETS:-${ROOT_DIR}/assets}"
  export USE_LOCAL_LLAMA_PRIMARY="${USE_LOCAL_LLAMA_PRIMARY:-0}"
  export HERMES_VOICE_DIRECT_LLM="${HERMES_VOICE_DIRECT_LLM:-0}"
  export STACK_UNLOAD_OLLAMA_AT_START="${STACK_UNLOAD_OLLAMA_AT_START:-0}"
  export ASR_IDLE_SHUTDOWN="${ASR_IDLE_SHUTDOWN:-1}"
  export ASR_IDLE_SHUTDOWN_SEC="${ASR_IDLE_SHUTDOWN_SEC:-120}"
  export LOCAL_LLAMA_IMAGE="${LOCAL_LLAMA_IMAGE:-hermes-llama-gemma4:latest}"
  export LOCAL_LLAMA_CONTAINER="${LOCAL_LLAMA_CONTAINER:-hermes-llama-primary}"
  export LOCAL_LLAMA_MODEL_FILE="${LOCAL_LLAMA_MODEL_FILE:-${HERMES_VOICE_ASSETS}/models/gemma-4-26B-A4B-it-Q4_K_M.gguf}"
  export LOCAL_LLAMA_MODEL_NAME="${LOCAL_LLAMA_MODEL_NAME:-gemma4-26b-a4b-it-q4_K_M-local}"
  export LOCAL_LLAMA_N_GPU_LAYERS="${LOCAL_LLAMA_N_GPU_LAYERS:-28}"
  export LOCAL_LLAMA_CTX_SIZE="${LOCAL_LLAMA_CTX_SIZE:-49152}"
  export LOCAL_LLAMA_HEALTH_TIMEOUT="${LOCAL_LLAMA_HEALTH_TIMEOUT:-300}"
  export LOCAL_LLAMA_UPSTREAM_PORT="${LOCAL_LLAMA_UPSTREAM_PORT:-8000}"
  export HERMES_LLM_ARBITRATOR_PORT="${HERMES_LLM_ARBITRATOR_PORT:-7999}"

  export HERMES_VOICE_HOST="${HERMES_VOICE_HOST:-127.0.0.1}"
  export HERMES_VOICE_WS_PORT="${HERMES_VOICE_WS_PORT:-7861}"
  export NVIDIA_ASR_URL="${NVIDIA_ASR_URL:-ws://127.0.0.1:8080}"
  export NVIDIA_ASR_MODEL="${NVIDIA_ASR_MODEL:-nvidia/nemotron-3.5-asr-streaming-0.6b}"
  export NVIDIA_ASR_LANG="${NVIDIA_ASR_LANG:-en-US}"
  export NVIDIA_ASR_RIGHT_CONTEXT="${NVIDIA_ASR_RIGHT_CONTEXT:-1}"
  export NVIDIA_ASR_STRIP_LANG_TAGS="${NVIDIA_ASR_STRIP_LANG_TAGS:-1}"
  export VOICE_COMPLETION_MAX_TOKENS_DEFAULT="${VOICE_COMPLETION_MAX_TOKENS_DEFAULT:-8192}"
  export PIPECAT_USE_STUN="${PIPECAT_USE_STUN:-0}"
  export PIPECAT_USE_TURN="${PIPECAT_USE_TURN:-0}"
  export XTTS_TTS_URL="${XTTS_TTS_URL:-http://127.0.0.1:80}"
  export XTTS_VOICE_ID="${XTTS_VOICE_ID:-Andrew Chipper}"
  export XTTS_TTS_DATA_DIR="${XTTS_TTS_DATA_DIR:-${HERMES_VOICE_ASSETS}/xtts_tts_data}"
  export XTTS_HF_CACHE_DIR="${XTTS_HF_CACHE_DIR:-${HERMES_VOICE_ASSETS}/xtts_hf_cache}"
  export XTTS_OFFLINE="${XTTS_OFFLINE:-1}"
  export HF_CACHE_ROOT_OVERRIDE="${HF_CACHE_ROOT_OVERRIDE:-${HERMES_VOICE_ASSETS}/hf_cache}"
  export STT_PROVIDER="${STT_PROVIDER:-nemotron-websocket}"
  export TTS_PROVIDER="${TTS_PROVIDER:-xtts}"
  export COMFYUI_ENABLE="${COMFYUI_ENABLE:-0}"

  export NVIDIA_LLM_MODEL="${NVIDIA_LLM_MODEL:-${LOCAL_LLAMA_MODEL_NAME:-user-selected}}"
  export NVIDIA_LLM_API_KEY="${NVIDIA_LLM_API_KEY:-not-needed}"
  export LLM_CONTEXT_SIZE="${LLM_CONTEXT_SIZE:-${LOCAL_LLAMA_CTX_SIZE:-65536}}"
  export HERMES_WORKSPACE_HOST="${HERMES_WORKSPACE_HOST:-127.0.0.1}"
  export HERMES_WORKSPACE_HOST_PORT="${HERMES_WORKSPACE_HOST_PORT:-13000}"
}

_stop_llm_arbitrator() {
  if [ -f "${ARBITRATOR_PID_FILE}" ]; then
    local _ap
    _ap="$(cat "${ARBITRATOR_PID_FILE}" 2>/dev/null || true)"
    if [ -n "${_ap}" ] && kill -0 "${_ap}" 2>/dev/null; then
      echo "  Stopping LLM arbitrator (pid ${_ap})..."
      kill "${_ap}" 2>/dev/null || true
    fi
    rm -f "${ARBITRATOR_PID_FILE}" 2>/dev/null || true
  fi
  pkill -f 'llm_voice_arbitrator.py' 2>/dev/null || true
}

_start_llm_arbitrator() {
  _stop_llm_arbitrator
  echo "  Starting LLM voice arbitrator on :${HERMES_LLM_ARBITRATOR_PORT} (upstream :${LOCAL_LLAMA_UPSTREAM_PORT})..."
  local _arb_extra_hosts="${HERMES_VOICE_LLM_ARBITRATOR_EXTRA_HOSTS:-}"
  if [ -z "${_arb_extra_hosts}" ]; then
    _arb_extra_hosts="$(docker network inspect openshell-docker \
      -f '{{(index .IPAM.Config 0).Gateway}}' 2>/dev/null || true)"
  fi
  nohup env \
    HERMES_VOICE_RUNTIME_STATUS_URL="http://127.0.0.1:${HERMES_VOICE_WS_PORT}/api/runtime-status" \
    LISA_RUNTIME_STATUS_URL="http://127.0.0.1:${HERMES_VOICE_WS_PORT}/api/runtime-status" \
    HERMES_LLM_ARBITRATOR_PORT="${HERMES_LLM_ARBITRATOR_PORT}" \
    LISA_LLM_ARBITRATOR_PORT="${HERMES_LLM_ARBITRATOR_PORT}" \
    HERMES_LLM_UPSTREAM_PORT="${LOCAL_LLAMA_UPSTREAM_PORT}" \
    LISA_LLM_UPSTREAM_PORT="${LOCAL_LLAMA_UPSTREAM_PORT}" \
    HERMES_LLM_UPSTREAM_URL="http://127.0.0.1:${LOCAL_LLAMA_UPSTREAM_PORT}" \
    LISA_LLM_UPSTREAM_URL="http://127.0.0.1:${LOCAL_LLAMA_UPSTREAM_PORT}" \
    HERMES_LLM_QUEUE_MAX="${HERMES_LLM_QUEUE_MAX:-8}" \
    HERMES_LLM_QUEUE_TIMEOUT_SEC="${HERMES_LLM_QUEUE_TIMEOUT_SEC:-120}" \
    HERMES_VOICE_LLM_ARBITRATOR_EXTRA_HOSTS="${_arb_extra_hosts}" \
    "$(lisa_venv_python)" "${APP_DIR}/scripts/llm_voice_arbitrator.py" \
      --host 127.0.0.1 \
      --port "${HERMES_LLM_ARBITRATOR_PORT}" \
      --upstream "http://127.0.0.1:${LOCAL_LLAMA_UPSTREAM_PORT}" \
    >"${ARBITRATOR_LOG}" 2>&1 &
  local _arb_pid="$!"
  echo "${_arb_pid}" > "${ARBITRATOR_PID_FILE}"
  local _i=0
  while [ "${_i}" -lt 60 ]; do
    if curl -sf --connect-timeout 1 "http://127.0.0.1:${HERMES_LLM_ARBITRATOR_PORT}/health" >/dev/null 2>&1 \
      || curl -sf --connect-timeout 1 "http://127.0.0.1:${HERMES_LLM_ARBITRATOR_PORT}/v1/models" >/dev/null 2>&1; then
      export NVIDIA_LLM_URL="http://127.0.0.1:${HERMES_LLM_ARBITRATOR_PORT}/v1"
      echo "  LLM arbitrator ready."
      return 0
    fi
    if ! kill -0 "${_arb_pid}" 2>/dev/null; then
      echo "ERROR: LLM arbitrator exited early; see ${ARBITRATOR_LOG}" >&2
      tail -15 "${ARBITRATOR_LOG}" 2>/dev/null || true
      return 1
    fi
    sleep 0.5
    _i=$((_i + 1))
  done
  echo "WARN: LLM arbitrator health wait timed out; continuing." >&2
  export NVIDIA_LLM_URL="http://127.0.0.1:${HERMES_LLM_ARBITRATOR_PORT}/v1"
  return 0
}

_start_local_llama() {
  docker rm -f "${LOCAL_LLAMA_CONTAINER}" >/dev/null 2>&1 || true
  if [ "${USE_LOCAL_LLAMA_PRIMARY}" != "1" ] || [ ! -f "${LOCAL_LLAMA_MODEL_FILE}" ]; then
    echo "WARN: local llama disabled or model missing: ${LOCAL_LLAMA_MODEL_FILE}" >&2
    return 1
  fi
  if ! docker image inspect "${LOCAL_LLAMA_IMAGE}" >/dev/null 2>&1; then
    echo "  Building local Gemma4 llama runtime image (one-time)..."
    local _dockerfile="${ROOT_DIR}/Dockerfile.llama-gemma4-runtime"
    if [ ! -f "${_dockerfile}" ] && [ -f "${HERMES_VOICE_LEGACY_REPO}/Dockerfile.llama-gemma4-runtime" ]; then
      _dockerfile="${HERMES_VOICE_LEGACY_REPO}/Dockerfile.llama-gemma4-runtime"
    fi
    if [ ! -f "${_dockerfile}" ]; then
      echo "ERROR: Dockerfile.llama-gemma4-runtime not found." >&2
      return 1
    fi
    docker build -f "${_dockerfile}" -t "${LOCAL_LLAMA_IMAGE}" "$(dirname "${_dockerfile}")"
  fi
  echo "  Starting local llama on :${LOCAL_LLAMA_UPSTREAM_PORT} (ctx=${LOCAL_LLAMA_CTX_SIZE}, n-gpu-layers=${LOCAL_LLAMA_N_GPU_LAYERS})..."
  if ! docker run -d \
    --name "${LOCAL_LLAMA_CONTAINER}" \
    --gpus all \
    --network host \
    -v "${LOCAL_LLAMA_MODEL_FILE}:/models/model.gguf:ro" \
    "${LOCAL_LLAMA_IMAGE}" \
      -m /models/model.gguf \
      --alias "${LOCAL_LLAMA_MODEL_NAME}" \
      --host 127.0.0.1 \
      --port "${LOCAL_LLAMA_UPSTREAM_PORT}" \
      --n-gpu-layers "${LOCAL_LLAMA_N_GPU_LAYERS}" \
      --ctx-size "${LOCAL_LLAMA_CTX_SIZE}" \
      --parallel 1 \
      --flash-attn on \
      --no-mmap \
      --no-warmup \
      --jinja \
      --reasoning off \
      --reasoning-budget 0 \
      --reasoning-format none >/dev/null; then
    echo "ERROR: local llama container failed to start." >&2
    return 1
  fi
  local _i=0
  while [ "${_i}" -lt "${LOCAL_LLAMA_HEALTH_TIMEOUT}" ]; do
    if curl -sf "http://127.0.0.1:${LOCAL_LLAMA_UPSTREAM_PORT}/health" >/dev/null 2>&1; then
      echo "  Local llama ready."
      return 0
    fi
    if ! docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "${LOCAL_LLAMA_CONTAINER}"; then
      echo "ERROR: local llama container exited; check: docker logs ${LOCAL_LLAMA_CONTAINER}" >&2
      docker logs "${LOCAL_LLAMA_CONTAINER}" 2>&1 | tail -20 >&2 || true
      return 1
    fi
    sleep 1
    _i=$((_i + 1))
  done
  echo "ERROR: local llama did not become healthy within ${LOCAL_LLAMA_HEALTH_TIMEOUT}s." >&2
  docker logs "${LOCAL_LLAMA_CONTAINER}" 2>&1 | tail -20 >&2 || true
  return 1
}

_write_stack_mode() {
  local provider="$1"
  local url="$2"
  local model="$3"
  printf "mode=primary\nprovider=%s\nurl=%s\nmodel=%s\nllama_upstream=http://127.0.0.1:%s\n" \
    "${provider}" "${url}" "${model}" "${LOCAL_LLAMA_UPSTREAM_PORT}" > "${STACK_MODE_FILE}"
}

_kill_pid_file() {
  local label="$1"
  local pidfile="$2"
  if [ -f "${pidfile}" ]; then
    local pid
    pid="$(cat "${pidfile}" 2>/dev/null || true)"
    if [ -n "${pid}" ] && kill -0 "${pid}" 2>/dev/null; then
      echo "  Stopping ${label} (pid ${pid})..."
      kill "${pid}" 2>/dev/null || true
      sleep 1
      kill -9 "${pid}" 2>/dev/null || true
    fi
    rm -f "${pidfile}" 2>/dev/null || true
  fi
}

_require_gpu() {
  if ! command -v nvidia-smi >/dev/null 2>&1; then
    echo "ERROR: nvidia-smi not found. Hermes Voice plugin requires a CUDA GPU." >&2
    exit 1
  fi
  if ! nvidia-smi -L >/dev/null 2>&1; then
    echo "ERROR: No NVIDIA GPU detected." >&2
    exit 1
  fi
}

_check_plugin_assets() {
  local missing=0
  local asr_slug="models--nvidia--nemotron-3.5-asr-streaming-0.6b"
  for sub in hf_cache xtts_tts_data; do
    if [ ! -d "${HERMES_VOICE_ASSETS}/${sub}" ] || [ -z "$(ls -A "${HERMES_VOICE_ASSETS}/${sub}" 2>/dev/null || true)" ]; then
      echo "ERROR: Missing ${HERMES_VOICE_ASSETS}/${sub}. Run: ./scripts/install.sh" >&2
      missing=1
    fi
  done
  if [ ! -d "${HERMES_VOICE_ASSETS}/hf_cache/hub/${asr_slug}/snapshots" ]; then
    echo "ERROR: Missing ASR model ${asr_slug} under ${HERMES_VOICE_ASSETS}/hf_cache/hub/" >&2
    echo "       Run: ./scripts/install-voice-assets.sh" >&2
    missing=1
  fi
  if [ ! -f "${HERMES_VOICE_ASSETS}/xtts_tts_data/tts_models--multilingual--multi-dataset--xtts_v2/model.pth" ]; then
    echo "ERROR: Missing XTTS model.pth under ${HERMES_VOICE_ASSETS}/xtts_tts_data/" >&2
    missing=1
  fi
  if [ ! -f "${ROOT_DIR}/scripts/start_unified.sh" ]; then
    echo "ERROR: Missing ${ROOT_DIR}/scripts/start_unified.sh (required for Nemotron ASR Docker)." >&2
    echo "       Run: git pull in the Lisa repo" >&2
    missing=1
  fi
  if [ "${missing}" -eq 1 ]; then
    exit 1
  fi
}

_start_asr_idle_watch() {
  if [ "${ASR_IDLE_SHUTDOWN}" != "1" ]; then
    return 0
  fi
  _kill_pid_file "ASR idle watch" "${ASR_IDLE_PID_FILE}"
  if [ ! -x "${SCRIPT_DIR}/asr_idle_watch.sh" ]; then
    echo "WARN: asr_idle_watch.sh missing; ASR idle shutdown disabled." >&2
    return 0
  fi
  nohup env \
    HERMES_VOICE_WS_PORT="${HERMES_VOICE_WS_PORT}" \
    ASR_IDLE_SHUTDOWN_SEC="${ASR_IDLE_SHUTDOWN_SEC}" \
    APP_DIR="${APP_DIR}" \
    bash "${SCRIPT_DIR}/asr_idle_watch.sh" \
    >>/tmp/hermes_asr_idle_watch.log 2>&1 &
  echo $! >"${ASR_IDLE_PID_FILE}"
}

cmd_stop() {
  echo "=== Hermes Voice backend: stopping ==="
  _kill_pid_file "ASR idle watch" "${ASR_IDLE_PID_FILE}"
  _kill_pid_file "voice bridge" "${VOICE_PID_FILE}"
  pkill -f 'pipecat_bots/voice_bridge_server.py' 2>/dev/null || true
  _stop_llm_arbitrator

  echo "  Stopping local llama..."
  docker stop "${LOCAL_LLAMA_CONTAINER:-hermes-llama-primary}" >/dev/null 2>&1 || true
  docker rm -f "${LOCAL_LLAMA_CONTAINER:-hermes-llama-primary}" >/dev/null 2>&1 || true

  echo "  Stopping XTTS..."
  docker stop xtts-tts >/dev/null 2>&1 || true
  docker rm -f xtts-tts >/dev/null 2>&1 || true

  echo "  Stopping Nemotron ASR..."
  if [ -x "${APP_DIR}/scripts/nemotron.sh" ]; then
    (cd "${APP_DIR}" && ./scripts/nemotron.sh stop) || true
  fi
  echo "=== Stop finished ==="
}

cmd_start() {
  _load_env
  _require_gpu
  _check_plugin_assets
  cmd_stop

  echo "=== Hermes Voice backend: starting (plugin, GPU inference) ==="
  if [ "${USE_LOCAL_LLAMA_PRIMARY}" = "1" ]; then
    echo "  ASR → Ollama unload → GPU XTTS → local llama → arbitrator → voice bridge (:${HERMES_VOICE_WS_PORT})"
  else
    echo "  ASR → GPU XTTS → voice bridge (:${HERMES_VOICE_WS_PORT}); LLM via Workspace session model"
  fi

  if [ ! -x "${APP_DIR}/scripts/nemotron.sh" ]; then
    echo "ERROR: ${APP_DIR}/scripts/nemotron.sh not found." >&2
    exit 1
  fi
  echo "  [1/4] Nemotron ASR (GPU)..."
  (cd "${APP_DIR}" && SERVICE_TIMEOUT="${NEMOTRON_SERVICE_TIMEOUT:-180}" ./scripts/nemotron.sh start --no-llm --no-tts)

  local i=0
  while [ "${i}" -lt 120 ]; do
    if curl -sf --connect-timeout 1 "http://127.0.0.1:8080/health" >/dev/null 2>&1; then
      break
    fi
    if ! docker ps --format '{{.Names}}' 2>/dev/null | grep -qx nemotron; then
      echo "ERROR: Nemotron ASR container exited; check: cd app && ./scripts/nemotron.sh logs asr" >&2
      exit 1
    fi
    sleep 2
    i=$((i + 1))
  done
  if [ "${i}" -ge 120 ]; then
    echo "ERROR: Nemotron ASR did not become ready on :8080 within 240s" >&2
    exit 1
  fi

  if [ "${STACK_UNLOAD_OLLAMA_AT_START}" = "1" ]; then
    echo "  [2/4] Ollama GPU unload..."
    if curl -sf --connect-timeout 2 "http://127.0.0.1:11434/api/tags" >/dev/null 2>&1; then
      unload_ollama_gpu_runners 4
    else
      echo "  WARN: Ollama not reachable — skipping GPU unload."
    fi
  else
    echo "  [2/4] Ollama GPU unload skipped (STACK_UNLOAD_OLLAMA_AT_START=0)."
  fi

  echo "  [3/4] XTTS (GPU)..."
  docker rm -f xtts-tts >/dev/null 2>&1 || true
  bash "${APP_DIR}/scripts/start_xtts.sh"

  i=0
  while [ "${i}" -lt 120 ]; do
    if curl -sf --connect-timeout 2 "${XTTS_TTS_URL}/studio_speakers" >/dev/null 2>&1; then
      echo "  XTTS ready."
      break
    fi
    if ! docker ps --format '{{.Names}}' 2>/dev/null | grep -qx xtts-tts; then
      echo "ERROR: XTTS container exited (often GPU OOM). Check: docker logs xtts-tts" >&2
      docker logs xtts-tts 2>&1 | tail -15 >&2 || true
      exit 1
    fi
    sleep 2
    i=$((i + 1))
  done
  if [ "${i}" -ge 120 ]; then
    echo "ERROR: XTTS did not become ready at ${XTTS_TTS_URL} within 240s" >&2
    exit 1
  fi

  if [ "${USE_LOCAL_LLAMA_PRIMARY}" = "1" ]; then
    echo "  [4/6] Local llama-server..."
    if ! _start_local_llama; then
      echo "ERROR: local llama required when USE_LOCAL_LLAMA_PRIMARY=1." >&2
      exit 1
    fi

    echo "  [5/6] LLM voice arbitrator..."
    if ! _start_llm_arbitrator; then
      export NVIDIA_LLM_URL="http://127.0.0.1:${LOCAL_LLAMA_UPSTREAM_PORT}/v1"
      echo "  WARN: using llama direct (no arbitrator)."
    fi
    _write_stack_mode "local-llama" "${NVIDIA_LLM_URL}" "${NVIDIA_LLM_MODEL}"
    echo "  LLM: ${NVIDIA_LLM_URL} model=${NVIDIA_LLM_MODEL}"
    echo "  [6/6] Voice bridge server..."
  else
    unset NVIDIA_LLM_URL 2>/dev/null || true
    _write_stack_mode "workspace-bridge" \
      "http://${HERMES_WORKSPACE_HOST}:${HERMES_WORKSPACE_HOST_PORT}/api/send-stream" \
      "user-selected"
    echo "  LLM: Workspace send-stream (session model from UI)"
    echo "  [4/4] Voice bridge server..."
  fi

  lisa_require_venv
  : >"${VOICE_LOG}"
  (
    cd "${APP_DIR}"
    export PYTHONPATH="${APP_DIR}"
    export NVIDIA_LLM_URL NVIDIA_LLM_MODEL NVIDIA_LLM_API_KEY
    export HERMES_VOICE_DIRECT_LLM HERMES_WORKSPACE_PASSWORD
    export HERMES_WORKSPACE_HOST HERMES_WORKSPACE_HOST_PORT
    export NVIDIA_ASR_MODEL NVIDIA_ASR_LANG NVIDIA_ASR_RIGHT_CONTEXT NVIDIA_ASR_STRIP_LANG_TAGS
    export STT_PROVIDER TTS_PROVIDER VOICE_COMPLETION_MAX_TOKENS_DEFAULT STT_TTFS_P99_LATENCY
    export PIPECAT_USE_STUN PIPECAT_USE_TURN
    export XTTS_TTS_URL XTTS_VOICE_ID LOCAL_LLAMA_MODEL_FILE LOCAL_LLAMA_CTX_SIZE
    export XTTS_TTS_DATA_DIR XTTS_HF_CACHE_DIR HF_CACHE_ROOT_OVERRIDE LLM_CONTEXT_SIZE
    export HERMES_VOICE_PLUGIN HERMES_VOICE_ASSETS ASR_IDLE_SHUTDOWN
    exec "$(lisa_venv_python)" pipecat_bots/voice_bridge_server.py
  ) >>"${VOICE_LOG}" 2>&1 &
  echo $! >"${VOICE_PID_FILE}"

  i=0
  while [ "${i}" -lt 30 ]; do
    if curl -sf --connect-timeout 1 "http://${HERMES_VOICE_HOST}:${HERMES_VOICE_WS_PORT}/health" >/dev/null 2>&1; then
      echo "Hermes Voice backend ready: ws://${HERMES_VOICE_HOST}:${HERMES_VOICE_WS_PORT}/ws/mobile-voice"
      if [ "${USE_LOCAL_LLAMA_PRIMARY}" = "1" ]; then
        echo "  LLM:  ${NVIDIA_LLM_MODEL} via ${NVIDIA_LLM_URL}"
      else
        echo "  LLM:  Workspace session model via http://${HERMES_WORKSPACE_HOST}:${HERMES_WORKSPACE_HOST_PORT}/api/send-stream"
      fi
      echo "  STT:  ${NVIDIA_ASR_MODEL} (${STT_PROVIDER})"
      echo "  TTS:  ${TTS_PROVIDER} (${XTTS_VOICE_ID})"
      echo "  log:  ${VOICE_LOG}"
      _start_asr_idle_watch
      exit 0
    fi
    sleep 1
    i=$((i + 1))
  done
  echo "WARN: voice bridge HTTP probe failed; check ${VOICE_LOG}" >&2
  tail -n 15 "${VOICE_LOG}" 2>/dev/null || true
  exit 1
}

cmd_status() {
  _load_env
  echo "=== Hermes Voice backend status ==="
  if curl -sf --connect-timeout 2 "http://${HERMES_VOICE_HOST}:${HERMES_VOICE_WS_PORT}/health" >/dev/null 2>&1; then
    echo "  OK   voice bridge http://${HERMES_VOICE_HOST}:${HERMES_VOICE_WS_PORT}/health"
  else
    echo "  DOWN voice bridge"
  fi
  if [ "${USE_LOCAL_LLAMA_PRIMARY}" = "1" ]; then
    if curl -sf --connect-timeout 2 "http://127.0.0.1:${HERMES_LLM_ARBITRATOR_PORT}/v1/models" >/dev/null 2>&1; then
      echo "  OK   LLM arbitrator :${HERMES_LLM_ARBITRATOR_PORT} (${NVIDIA_LLM_MODEL})"
    else
      echo "  ?    LLM arbitrator :${HERMES_LLM_ARBITRATOR_PORT}"
    fi
    if curl -sf --connect-timeout 2 "http://127.0.0.1:${LOCAL_LLAMA_UPSTREAM_PORT}/health" >/dev/null 2>&1; then
      echo "  OK   local llama :${LOCAL_LLAMA_UPSTREAM_PORT}"
    else
      echo "  ?    local llama :${LOCAL_LLAMA_UPSTREAM_PORT}"
    fi
  else
    echo "  OK   LLM via Workspace send-stream (session model)"
  fi
  if curl -sf --connect-timeout 2 "${XTTS_TTS_URL}/studio_speakers" >/dev/null 2>&1; then
    echo "  OK   XTTS ${XTTS_TTS_URL} (GPU unless XTTS_CPU=1)"
  else
    echo "  ?    XTTS ${XTTS_TTS_URL}"
  fi
  if curl -sf --connect-timeout 2 "http://127.0.0.1:8080/health" >/dev/null 2>&1; then
    echo "  OK   Nemotron ASR :8080 (GPU)"
  else
    echo "  ?    Nemotron ASR :8080"
  fi
}

usage() {
  echo "Usage: $(basename "$0") {start|stop|restart|status}"
  echo "  Voice backend: ASR + GPU XTTS + WebSocket bridge (LLM via Workspace unless USE_LOCAL_LLAMA_PRIMARY=1)."
}

case "${1:-}" in
  start) cmd_start ;;
  stop) cmd_stop ;;
  restart) cmd_stop; cmd_start ;;
  status) cmd_status ;;
  *) usage; exit 1 ;;
esac

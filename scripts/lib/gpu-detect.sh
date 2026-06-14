#!/usr/bin/env bash
# GPU VRAM detection and Lisa-capable Ollama model recommendation (<20B only).
set -euo pipefail

LISA_VOICE_VRAM_HEADROOM_MB="${LISA_VOICE_VRAM_HEADROOM_MB:-6144}"

lisa_gpu_total_vram_mb() {
  if [ -n "${LISA_GPU_VRAM_MB:-}" ]; then
    printf '%s' "${LISA_GPU_VRAM_MB}"
    return 0
  fi
  if ! command -v nvidia-smi >/dev/null 2>&1; then
    echo "0"
    return 0
  fi
  nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>/dev/null | head -1 | tr -d ' '
}

lisa_gpu_name() {
  if ! command -v nvidia-smi >/dev/null 2>&1; then
    echo "unknown"
    return 0
  fi
  nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null | head -1
}

lisa_gpu_available_for_llm_mb() {
  local total_mb="${1:-$(lisa_gpu_total_vram_mb)}"
  echo $((total_mb - LISA_VOICE_VRAM_HEADROOM_MB))
}

# Minimum VRAM (after voice headroom) to host gemma4:e2b-gpu-32k (~7 GB model weights).
LISA_OLLAMA_MIN_AVAILABLE_MB="${LISA_OLLAMA_MIN_AVAILABLE_MB:-7168}"

# Prints: model_tag|size_label|notes  (tags are all under 20B params)
lisa_recommend_ollama_model() {
  local total_mb available_mb
  total_mb="$(lisa_gpu_total_vram_mb)"
  available_mb="$(lisa_gpu_available_for_llm_mb "${total_mb}")"

  if [ "${total_mb}" -le 0 ] 2>/dev/null; then
    echo "gemma4:e2b-gpu-32k|~7 GB|Default under-20B pick (GPU VRAM unknown)"
    return 0
  fi

  if [ "${available_mb}" -ge "${LISA_OLLAMA_MIN_AVAILABLE_MB}" ] 2>/dev/null; then
    echo "gemma4:e2b-gpu-32k|~7 GB|Under-20B default for Lisa voice + chat (${total_mb} MB GPU, ~6 GB reserved for ASR/TTS)"
  elif [ "${available_mb}" -ge 5000 ] 2>/dev/null; then
    echo "gemma4:e2b-it-q4_K_M|~7 GB|Smaller under-20B fallback; may be tight (${total_mb} MB GPU)"
  else
    echo "TOO_SMALL|0|GPU ${total_mb} MB — not enough VRAM for Ollama + Lisa voice after ~6 GB ASR/TTS headroom"
  fi
}

# True if tag looks like a 20B+ class model (installer should never pull these).
lisa_ollama_tag_over_20b() {
  local tag="${1,,}"
  case "${tag}" in
    *31b*|*35b*|*26b*|*27b*|*32b*|*70b*) return 0 ;;
  esac
  return 1
}

# Print one installed Ollama tag per line (under 20B only), if ollama CLI is available.
lisa_list_installed_ollama_under_20b() {
  local tag
  command -v ollama >/dev/null 2>&1 || return 0
  while IFS= read -r tag; do
    [ -n "${tag}" ] || continue
    lisa_ollama_tag_over_20b "${tag}" && continue
    printf '%s\n' "${tag}"
  done < <(ollama list 2>/dev/null | awk 'NR>1 {print $1}')
}

# Pick best already-installed under-20B tag: recommended tag first, else first listed.
lisa_pick_installed_ollama_model() {
  local preferred="${1:-}" tag pick=""
  if [ -n "${preferred}" ]; then
    while IFS= read -r tag; do
      [ "${tag}" = "${preferred}" ] || continue
      printf '%s' "${tag}"
      return 0
    done < <(lisa_list_installed_ollama_under_20b)
  fi
  pick="$(lisa_list_installed_ollama_under_20b | head -1)"
  [ -n "${pick}" ] || return 1
  printf '%s' "${pick}"
}

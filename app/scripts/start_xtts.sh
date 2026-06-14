#!/usr/bin/env bash
# Start Coqui XTTS v2 streaming server via Docker.
# XTTS listens on port 80 inside container (image may ignore PORT env). Use 80 for bot URL.
#
# Usage:
#   ./scripts/start_xtts.sh              # Use locally-built xtts-gpu:<stack> if present
#   XTTS_CPU=1 ./scripts/start_xtts.sh    # Force CPU (slow but works on any host)
#   XTTS_GPU_DEVICE=1 ./scripts/start_xtts.sh   # Pin XTTS to GPU index 1 (frees GPU 0 for LLM/Ollama)
#
# Bot: TTS_PROVIDER=xtts XTTS_TTS_URL=http://localhost:8002

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CONTAINER_NAME="${XTTS_CONTAINER_NAME:-xtts-tts}"

# Image selection is capability-based, not GPU-name based. A locally-built
# xtts-gpu:<stack> (from ./scripts/build-voice-images.sh) is preferred because it
# matches this GPU's CUDA arch; otherwise fall back to the pre-built public image.
# Compute the stack in a subshell so gpu-detect.sh's shell options don't leak here.
LISA_CUDA_STACK_DEFAULT="cuda13"
if [ -f "${REPO_ROOT}/scripts/lib/gpu-detect.sh" ]; then
  LISA_CUDA_STACK_DEFAULT="$(bash -c "source '${REPO_ROOT}/scripts/lib/gpu-detect.sh'; lisa_gpu_cuda_stack" 2>/dev/null || echo cuda13)"
fi
STACK="${LISA_CUDA_STACK:-${LISA_CUDA_STACK_DEFAULT}}"
LOCAL_XTTS_IMAGE="xtts-gpu:${STACK}"
if docker image inspect "${LOCAL_XTTS_IMAGE}" >/dev/null 2>&1; then
  IMAGE_NAME="${XTTS_IMAGE:-${LOCAL_XTTS_IMAGE}}"
  USING_GPU="${LOCAL_XTTS_IMAGE} (GPU, locally built)"
else
  IMAGE_NAME="${XTTS_IMAGE:-ghcr.io/coqui-ai/xtts-streaming-server:latest-cuda121}"
  USING_GPU="pre-built cuda121 (may fail on newer GPUs — build ${LOCAL_XTTS_IMAGE})"
fi
HOST_PORT="${XTTS_PORT:-80}"

# Force CPU
if [ -n "${XTTS_CPU:-}" ]; then
  if [ "${HERMES_VOICE_PLUGIN:-0}" = "1" ] || [ -f "${REPO_ROOT}/plugin.manifest.json" ]; then
    echo "ERROR: XTTS_CPU is not allowed in Hermes Voice plugin mode (GPU-only inference)." >&2
    exit 1
  fi
  IMAGE_NAME="ghcr.io/coqui-ai/xtts-streaming-server:latest-cpu"
  USING_GPU="CPU"
fi

echo "============================================"
echo "Coqui XTTS v2 Streaming Server"
echo "============================================"
echo "  Container: $CONTAINER_NAME"
echo "  Image:     $IMAGE_NAME ($USING_GPU)"
echo "  Port:      $HOST_PORT"
echo "============================================"

if docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
  echo "Container '$CONTAINER_NAME' is already running."
  echo "  Bot: TTS_PROVIDER=xtts XTTS_TTS_URL=http://localhost:${HOST_PORT}"
  exit 0
fi

# Recover from a previous OOM/crash (docker run --name fails if name exists).
if docker ps -a --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
  echo "Removing stopped container '$CONTAINER_NAME'..."
  docker rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
fi

# Pull if not local
if [[ "$IMAGE_NAME" == *"/"* ]] && ! docker image inspect "$IMAGE_NAME" >/dev/null 2>&1; then
  echo "Pulling $IMAGE_NAME ..."
  docker pull "$IMAGE_NAME"
fi

# GPU (XTTS_GPU_DEVICE=0|1|... pins a single device to avoid sharing VRAM with LLM)
GPU_ARGS=""
if docker run --help 2>/dev/null | grep -q '\-\-gpus'; then
  if [ -n "${XTTS_GPU_DEVICE:-}" ]; then
    GPU_ARGS="--gpus device=${XTTS_GPU_DEVICE}"
    echo "  GPU:      device ${XTTS_GPU_DEVICE} (XTTS_GPU_DEVICE)"
  else
    GPU_ARGS="--gpus all"
  fi
else
  echo "ERROR: Docker GPU support (--gpus) required for XTTS." >&2
  exit 1
fi

# Coqui TTS stores models in ~/.local/share/tts (not HF cache). Mount XTTS_TTS_DATA_DIR so model persists.
# Set XTTS_TTS_DATA_DIR to a host path; container will use it as /root/.local/share/tts.
# Set XTTS_OFFLINE=1 to use cache only (HF_HUB_OFFLINE=1); leave unset on first run so model can download.
VOLUME_ARGS=()
if [ -n "${XTTS_TTS_DATA_DIR:-}" ] && [ -d "$XTTS_TTS_DATA_DIR" ]; then
  VOLUME_ARGS+=(-v "${XTTS_TTS_DATA_DIR}:/root/.local/share/tts")
  echo "  TTS data: $XTTS_TTS_DATA_DIR (mounted; model persists here)"
fi
if [ -n "${XTTS_HF_CACHE_DIR:-}" ] && [ -d "$XTTS_HF_CACHE_DIR" ]; then
  VOLUME_ARGS+=(-v "${XTTS_HF_CACHE_DIR}:/root/.cache/huggingface")
  echo "  HF cache: $XTTS_HF_CACHE_DIR (mounted)"
fi
OFFLINE_ARGS=()
if [ "${XTTS_OFFLINE:-0}" = "1" ]; then
  OFFLINE_ARGS=(-e "HF_HUB_OFFLINE=1")
  echo "  Mode:   offline (HF_HUB_OFFLINE=1)"
fi

# Same binding as Nemotron: host network, service on host port.
docker run -d \
  --name "$CONTAINER_NAME" \
  --restart unless-stopped \
  $GPU_ARGS \
  --network=host \
  -e COQUI_TOS_AGREED=1 \
  -e PORT="${HOST_PORT}" \
  "${VOLUME_ARGS[@]}" \
  "${OFFLINE_ARGS[@]}" \
  "$IMAGE_NAME"

echo ""
echo "XTTS server starting on http://localhost:${HOST_PORT}"
echo "  Studio speakers: curl -s http://localhost:${HOST_PORT}/studio_speakers | head -c 200"
echo ""
echo "Run the voice bot with XTTS:"
echo "  export TTS_PROVIDER=xtts"
echo "  export XTTS_TTS_URL=http://localhost:${HOST_PORT}"
echo "  cd $REPO_ROOT/app && uv run pipecat_bots/bot_interleaved_streaming.py"
echo ""
echo "If you see CUDA 'no kernel image' errors, build images for this GPU's CUDA stack:"
echo "  ./scripts/build-voice-images.sh"
echo ""
echo "Stop: docker stop $CONTAINER_NAME && docker rm $CONTAINER_NAME"

#!/usr/bin/env bash
# Build the Lisa voice GPU Docker images for THIS machine's CUDA stack.
#
# Architecture-neutral: the image tag is chosen from the GPU compute capability
# (cuda13 for Blackwell sm_120/sm_121, cuda12 for older Ampere/Ada/Hopper), never
# from a GPU marketing name. Re-running is safe — existing images are skipped and
# Docker's layer cache makes partial rebuilds fast.
#
# Usage:
#   ./scripts/build-voice-images.sh             # build missing images for this GPU
#   ./scripts/build-voice-images.sh --force     # rebuild even if images exist
#   LISA_CUDA_STACK=cuda12 ./scripts/build-voice-images.sh   # override autodetect
#
# Note: a from-scratch build of nemotron-unified compiles PyTorch + vLLM + llama.cpp
# and can take 2-3 hours. Progress is mirrored to /tmp/lisa-docker-build.log.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=lib/gpu-detect.sh
source "${SCRIPT_DIR}/lib/gpu-detect.sh"

FORCE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --force) FORCE=1; shift ;;
    -h|--help) sed -n '2,18p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

BUILD_LOG="/tmp/lisa-docker-build.log"
STACK="${LISA_CUDA_STACK:-$(lisa_gpu_cuda_stack)}"
UNIFIED_IMAGE="nemotron-unified:${STACK}"
XTTS_IMAGE="xtts-gpu:${STACK}"

_image_present() {
  docker image inspect "$1" >/dev/null 2>&1
}

_build() {
  local dockerfile="$1" image="$2"
  shift 2
  echo "  → Building ${image} (logs: ${BUILD_LOG})"
  echo "    docker build -f ${dockerfile} -t ${image} $* ${ROOT_DIR}"
  if docker build -f "${dockerfile}" -t "${image}" "$@" "${ROOT_DIR}" 2>&1 | tee -a "${BUILD_LOG}"; then
    echo "  ✓ Built ${image}"
  else
    echo "ERROR: build failed for ${image}. See ${BUILD_LOG}" >&2
    exit 1
  fi
}

build_voice_images() {
  if ! command -v docker >/dev/null 2>&1; then
    echo "ERROR: docker is required to build voice images." >&2
    exit 1
  fi

  echo "=== Lisa voice GPU images ==="
  echo "  GPU:           $(lisa_gpu_name)"
  echo "  Compute cap:   $(lisa_gpu_compute_cap || echo unknown)"
  echo "  Driver:        $(lisa_gpu_driver_version || echo unknown)"
  echo "  CUDA stack:    ${STACK}"
  echo "  Images:        ${UNIFIED_IMAGE}, ${XTTS_IMAGE}"
  echo ""
  : >"${BUILD_LOG}"

  if [ "${FORCE}" != "1" ] && _image_present "${UNIFIED_IMAGE}"; then
    echo "  ✓ ${UNIFIED_IMAGE} already built (skip)"
  else
    _build "${ROOT_DIR}/docker/Dockerfile.unified" "${UNIFIED_IMAGE}"
  fi

  if [ "${FORCE}" != "1" ] && _image_present "${XTTS_IMAGE}"; then
    echo "  ✓ ${XTTS_IMAGE} already built (skip)"
  else
    _build "${ROOT_DIR}/docker/Dockerfile.xtts-gpu" "${XTTS_IMAGE}" --build-arg "BASE_IMAGE=${UNIFIED_IMAGE}"
  fi

  echo ""
  echo "  ✓ Voice images ready for ${STACK}"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  build_voice_images
fi

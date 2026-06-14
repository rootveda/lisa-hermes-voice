#!/usr/bin/env bash
# Stop Nemotron ASR when no voice WebSocket is active (reduces idle CPU).
set -euo pipefail

PORT="${HERMES_VOICE_WS_PORT:-7861}"
IDLE_SEC="${ASR_IDLE_SHUTDOWN_SEC:-120}"
APP_DIR="${APP_DIR:-.}"
POLL_SEC="${ASR_IDLE_POLL_SEC:-3}"
idle_for=0

while true; do
  sleep "${POLL_SEC}"
  active=0
  if curl -sf --connect-timeout 2 "http://127.0.0.1:${PORT}/api/runtime-status" >/dev/null 2>&1; then
    active="$(curl -sf "http://127.0.0.1:${PORT}/api/runtime-status" \
      | python3 -c "import sys,json; d=json.load(sys.stdin); print(int(d.get('voice',{}).get('voice_ws_active',0)))" 2>/dev/null \
      || echo 0)"
  fi
  if [ "${active}" -gt 0 ]; then
    idle_for=0
    if ! docker ps --format '{{.Names}}' 2>/dev/null | grep -qx nemotron; then
      echo "[asr-idle] voice active; starting Nemotron ASR..."
      (cd "${APP_DIR}" && ./scripts/nemotron.sh start --no-llm --no-tts) || true
    fi
    continue
  fi
  idle_for=$((idle_for + POLL_SEC))
  if [ "${idle_for}" -lt "${IDLE_SEC}" ]; then
    continue
  fi
  if docker ps --format '{{.Names}}' 2>/dev/null | grep -qx nemotron; then
    echo "[asr-idle] no voice WS for ${IDLE_SEC}s; stopping Nemotron ASR..."
    (cd "${APP_DIR}" && ./scripts/nemotron.sh stop) || docker stop nemotron >/dev/null 2>&1 || true
  fi
  idle_for=0
done

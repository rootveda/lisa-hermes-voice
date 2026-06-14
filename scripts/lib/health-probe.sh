#!/usr/bin/env bash
# Loopback-only health probes for the Lisa stack.
set -euo pipefail

lisa_health_summary() {
  local indent="${1:-  }"
  local gw_port="${HERMES_GATEWAY_HOST_PORT:-8642}"
  local dash_port="${HERMES_DASHBOARD_HOST_PORT:-9119}"
  local ws_port="${HERMES_WORKSPACE_HOST_PORT:-13000}"
  local token="${HERMES_API_TOKEN:-}"
  local critical_ok=0

  if [ -z "${token}" ] && command -v lisa_hermes_api_key >/dev/null 2>&1; then
    token="$(lisa_hermes_api_key 2>/dev/null || true)"
  fi

  echo "${indent}Health checks (loopback only):"

  if curl -sf --connect-timeout 2 --max-time 5 "http://127.0.0.1:${gw_port}/health" >/dev/null 2>&1; then
    echo "${indent}  ✓ Hermes gateway   http://127.0.0.1:${gw_port}/health"
  else
    echo "${indent}  ✗ Hermes gateway   http://127.0.0.1:${gw_port}/health"
    critical_ok=1
  fi

  if curl -sf --connect-timeout 2 --max-time 5 "http://127.0.0.1:${dash_port}/api/status" >/dev/null 2>&1; then
    echo "${indent}  ✓ Hermes dashboard http://127.0.0.1:${dash_port}/api/status"
  else
    echo "${indent}  ! Hermes dashboard http://127.0.0.1:${dash_port}/api/status"
  fi

  if [ -n "${token}" ]; then
    if curl -sf --connect-timeout 2 --max-time 8 -H "Authorization: Bearer ${token}" \
      "http://127.0.0.1:${gw_port}/v1/models" >/dev/null 2>&1; then
      echo "${indent}  ✓ Gateway models   /v1/models (token accepted)"
    else
      echo "${indent}  ! Gateway models   /v1/models (token rejected)"
    fi
    local gw_chat_ok=0 gw_resp="" chat_model="${LISA_CHAT_MODEL:-ollama/gemma4:e2b-gpu-32k}"
    gw_resp="$(curl -s --connect-timeout 2 --max-time 45 \
      -H "Authorization: Bearer ${token}" \
      -H "Content-Type: application/json" \
      -d "{\"model\":\"${chat_model}\",\"messages\":[{\"role\":\"user\",\"content\":\"ping\"}],\"max_tokens\":8}" \
      "http://127.0.0.1:${gw_port}/v1/chat/completions" 2>/dev/null || true)"
    if echo "${gw_resp}" | grep -q 'No inference provider configured'; then
      echo "${indent}  ✗ Gateway chat     no inference provider (run configure-hermes-ollama-gateway.sh)"
      critical_ok=1
    elif echo "${gw_resp}" | python3 -c "import sys,json; d=json.load(sys.stdin); c=d.get('choices',[{}])[0].get('message',{}).get('content',''); h=d.get('hermes',{}); sys.exit(0 if c and not h.get('failed') else 1)" 2>/dev/null; then
      echo "${indent}  ✓ Gateway chat     inference OK"
    else
      echo "${indent}  ! Gateway chat     probe inconclusive (run verify-lisa-stack.sh)"
    fi
  else
    echo "${indent}  ! Gateway models   (no HERMES_API_TOKEN)"
  fi

  if curl -sf --connect-timeout 2 --max-time 5 "http://127.0.0.1:${ws_port}/" >/dev/null 2>&1; then
    echo "${indent}  ✓ Hermes Workspace http://127.0.0.1:${ws_port}/"
  else
    echo "${indent}  ✗ Hermes Workspace http://127.0.0.1:${ws_port}/"
    critical_ok=1
  fi

  if curl -sf --connect-timeout 2 --max-time 5 "http://127.0.0.1:7861/health" >/dev/null 2>&1; then
    echo "${indent}  ✓ Lisa voice bridge http://127.0.0.1:7861/health"
  else
    echo "${indent}  ! Lisa voice bridge http://127.0.0.1:7861/health"
  fi

  if command -v lisa_lan_https_enabled >/dev/null 2>&1 && lisa_lan_https_enabled; then
    local https_port
    https_port="$(lisa_lan_https_workspace_port 2>/dev/null || echo 13080)"
    if lisa_lan_https_healthy 2>/dev/null; then
      echo "${indent}  ✓ LAN HTTPS proxy  https://127.0.0.1:${https_port}/"
    else
      echo "${indent}  ! LAN HTTPS proxy  https://127.0.0.1:${https_port}/ (optional — sudo ./network/scripts/network-proxy.sh install)"
    fi
  fi

  return "${critical_ok}"
}

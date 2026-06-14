#!/usr/bin/env python3
"""Minimal Hermes Voice bridge — STT/TTS WebSocket only (no Lisa UI or admin APIs)."""

from __future__ import annotations

import os
import sys
from pathlib import Path

_APP_ROOT = Path(__file__).resolve().parent.parent
if str(_APP_ROOT) not in sys.path:
    sys.path.insert(0, str(_APP_ROOT))

from dotenv import load_dotenv
from fastapi import FastAPI
from loguru import logger

load_dotenv(_APP_ROOT / ".env", override=False)

from pipecat_bots.mobile_voice_ws import register_mobile_voice_ws

app = FastAPI(title="Hermes Voice Bridge", docs_url=None, redoc_url=None)


def _dir_size_bytes(path: Path) -> int:
    total = 0
    try:
        if not path.exists():
            return 0
        for p in path.rglob("*"):
            try:
                if p.is_file():
                    total += p.stat().st_size
            except OSError:
                continue
    except OSError:
        return 0
    return total


def _local_llama_model_size_bytes() -> int | None:
    for raw in (os.environ.get("LOCAL_LLAMA_MODEL_FILE"),):
        if not raw:
            continue
        p = Path(raw)
        try:
            if p.is_file() and p.stat().st_size > 0:
                return int(p.stat().st_size)
        except OSError:
            continue
    return None


def _xtts_model_size_bytes() -> int | None:
    seen: set[str] = set()
    total = 0
    for env_key in ("XTTS_TTS_DATA_DIR", "XTTS_HF_CACHE_DIR"):
        raw = (os.environ.get(env_key) or "").strip()
        if not raw:
            continue
        p = Path(raw)
        key = str(p)
        if key in seen:
            continue
        seen.add(key)
        total += _dir_size_bytes(p)
    return int(total) if total > 0 else None


def _nemotron_stt_model_size_bytes() -> int | None:
    model_id = (
        os.environ.get("NVIDIA_ASR_MODEL", "nvidia/nemotron-3.5-asr-streaming-0.6b") or ""
    ).strip()
    cache_dir = "models--" + model_id.replace("/", "--")
    candidates: list[Path] = []
    root_override = (os.environ.get("HF_CACHE_ROOT_OVERRIDE") or "").strip()
    if root_override:
        candidates.append(Path(root_override) / "hub" / cache_dir)
    candidates.append(Path.home() / ".cache" / "huggingface" / "hub" / cache_dir)
    hermes_cache = _APP_ROOT.parent / ".cache" / "huggingface" / "hub" / cache_dir
    candidates.append(hermes_cache)
    for p in candidates:
        size = _dir_size_bytes(p)
        if size > 0:
            return size
    return None


def _read_stack_mode() -> dict[str, str]:
    mode_path = Path(os.environ.get("HERMES_STACK_MODE_FILE", "/tmp/hermes_stack_mode.txt"))
    out: dict[str, str] = {}
    try:
        if mode_path.is_file():
            for ln in mode_path.read_text(encoding="utf-8", errors="ignore").splitlines():
                if "=" in ln:
                    k, v = ln.split("=", 1)
                    out[k.strip()] = v.strip()
    except OSError:
        pass
    return out


@app.get("/health")
async def health():
    return {"ok": True, "service": "hermes-voice-bridge"}


@app.get("/api/runtime-status")
async def runtime_status():
    from pipecat_bots.voice_session import voice_ws_active, webrtc_sessions_active

    stack_mode = _read_stack_mode()
    llm_provider = stack_mode.get("provider") or (
        "workspace-bridge" if os.environ.get("HERMES_VOICE_DIRECT_LLM", "0").strip().lower() in ("0", "false", "no") else "local-llama"
    )
    llm_model = stack_mode.get("model") or os.environ.get("NVIDIA_LLM_MODEL", "user-selected")
    llm_url = stack_mode.get("url") or os.environ.get("NVIDIA_LLM_URL", "")
    try:
        llm_context_tokens = int(os.environ.get("LLM_CONTEXT_SIZE") or os.environ.get("LOCAL_LLAMA_CTX_SIZE") or 49152)
    except (TypeError, ValueError):
        llm_context_tokens = 49152
    stt_model = os.environ.get("NVIDIA_ASR_MODEL", "nvidia/nemotron-3.5-asr-streaming-0.6b")
    return {
        "app": {"service": "hermes-voice-bridge"},
        "voice": {
            "webrtc_sessions_active": webrtc_sessions_active(),
            "voice_ws_active": voice_ws_active(),
        },
        "models": {
            "llm_model": llm_model,
            "llm_provider": llm_provider,
            "llm_url": llm_url,
            "llm_context_tokens": llm_context_tokens,
            "llm_model_size_bytes": _local_llama_model_size_bytes(),
            "stt_provider": os.environ.get("STT_PROVIDER", "nemotron-websocket"),
            "stt_model": stt_model,
            "stt_lang": os.environ.get("NVIDIA_ASR_LANG", "en-US"),
            "stt_model_size_bytes": _nemotron_stt_model_size_bytes(),
            "tts_provider": os.environ.get("TTS_PROVIDER", "xtts"),
            "tts_voice": os.environ.get("XTTS_VOICE_ID", "Andrew Chipper"),
            "tts_model_size_bytes": _xtts_model_size_bytes(),
        },
    }


register_mobile_voice_ws(app, log_prefix="[hermes-voice-bridge]")


def main() -> None:
    import uvicorn

    host = (os.environ.get("HERMES_VOICE_HOST") or "127.0.0.1").strip()
    port = int(os.environ.get("HERMES_VOICE_WS_PORT") or "7861")
    logger.info(f"[hermes-voice-bridge] listening on http://{host}:{port}")
    uvicorn.run(app, host=host, port=port, log_level="info")


if __name__ == "__main__":
    main()

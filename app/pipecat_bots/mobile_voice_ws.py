"""Shared /ws/mobile-voice WebSocket handler (Lisa full bot + Hermes Voice bridge)."""

from __future__ import annotations

import json
import os
from typing import TYPE_CHECKING

from fastapi import WebSocket
from loguru import logger

if TYPE_CHECKING:
    from fastapi import FastAPI

_WS_LOG_PREFIX = "[ws-mobile-voice]"


def ws_voice_params():
    from pipecat.audio.turn.smart_turn.base_smart_turn import SmartTurnParams
    from pipecat.audio.turn.smart_turn.local_smart_turn_v3 import LocalSmartTurnAnalyzerV3
    from pipecat.audio.vad.silero import SileroVADAnalyzer
    from pipecat.audio.vad.vad_analyzer import VADParams
    from pipecat.transports.websocket.fastapi import FastAPIWebsocketParams

    from pipecat_bots.raw_pcm_serializer import RawPCMFrameSerializer

    vad_stop = float(os.getenv("VOICE_VAD_STOP_SECS", "0.5"))

    return FastAPIWebsocketParams(
        audio_in_enabled=True,
        audio_out_enabled=True,
        audio_out_sample_rate=16000,
        add_wav_header=False,
        serializer=RawPCMFrameSerializer(),
        vad_analyzer=SileroVADAnalyzer(params=VADParams(stop_secs=vad_stop)),
        turn_analyzer=LocalSmartTurnAnalyzerV3(params=SmartTurnParams()),
    )


def select_ws_bot_module():
    from pipecat_bots import bot_vllm

    return bot_vllm


def build_mobile_voice_body(obj: dict) -> dict:
    """Map client-ready JSON to bot run_bot body."""
    messages = obj.get("messages")
    body: dict = {"client_ready_messages": messages}
    lp = obj.get("llm_params")
    if isinstance(lp, dict) and lp:
        body["llm_params"] = lp
    vsid = obj.get("vision_session_id")
    if isinstance(vsid, str) and vsid.strip():
        body["vision_session_id"] = vsid.strip()
    for flag in (
        "vision_enable",
        "vision_mode",
        "vision_augment_every_turn",
        "face_recognition",
        "tool_hermes",
        "tool_comfy",
    ):
        if flag in obj and isinstance(obj[flag], bool):
            body[flag] = obj[flag]
    fp = obj.get("face_profile")
    if isinstance(fp, str) and fp.strip():
        body["face_profile"] = fp.strip()
    atl = obj.get("asr_target_lang")
    if isinstance(atl, str) and atl.strip():
        body["asr_target_lang"] = atl.strip()
    if obj.get("workspace_bridge") is True:
        body["workspace_bridge"] = True
    for key in (
        "workspace_url",
        "workspace_session_key",
        "workspace_friendly_id",
        "workspace_model",
        "workspace_auth_cookie",
        "workspace_locale",
    ):
        val = obj.get(key)
        if isinstance(val, str) and val.strip():
            body[key] = val.strip()
    return body


async def ws_mobile_voice_endpoint(websocket: WebSocket) -> None:
    log_prefix = _WS_LOG_PREFIX
    from pipecat_bots.voice_session import claim_voice_websocket, release_voice_websocket

    await websocket.accept()
    await claim_voice_websocket(websocket)
    try:
        msg = await websocket.receive()
        if msg.get("type") != "websocket.receive":
            await websocket.close(code=4400)
            return
        if msg.get("bytes") is not None:
            raw = msg["bytes"]
        elif msg.get("text"):
            raw = msg["text"].encode("utf-8")
        else:
            await websocket.close(code=4400)
            return
        try:
            obj = json.loads(raw.decode("utf-8"))
        except (json.JSONDecodeError, UnicodeDecodeError):
            await websocket.close(code=4400)
            return
        if obj.get("type") != "client-ready":
            await websocket.close(code=4401)
            return
        messages = obj.get("messages")
        if not isinstance(messages, list) or len(messages) == 0:
            await websocket.close(code=4402)
            return

        from pipecat_bots.voice_asr import ensure_asr_ready

        try:
            await ensure_asr_ready()
        except Exception as exc:
            logger.error(f"{log_prefix} ASR unavailable: {exc}")
            await websocket.close(code=1011, reason=str(exc)[:120])
            return

        from pipecat.runner.types import RunnerArguments
        from pipecat.transports.websocket.fastapi import FastAPIWebsocketTransport

        bot_module = select_ws_bot_module()
        transport = FastAPIWebsocketTransport(
            websocket=websocket,
            params=ws_voice_params(),
        )
        body = build_mobile_voice_body(obj)
        runner_args = RunnerArguments(body=body)
        await bot_module.run_bot(transport, runner_args)
    except Exception as e:
        logger.exception(f"{log_prefix} Bot error: {e}")
        try:
            await websocket.close()
        except Exception:
            pass
    finally:
        await release_voice_websocket(websocket)


def register_mobile_voice_ws(app: FastAPI, *, log_prefix: str = "[ws-mobile-voice]") -> None:
    """Register WebSocket /ws/mobile-voice on a FastAPI app."""
    global _WS_LOG_PREFIX
    _WS_LOG_PREFIX = log_prefix
    if any(getattr(route, "path", None) == "/ws/mobile-voice" for route in app.routes):
        return
    app.add_api_websocket_route("/ws/mobile-voice", ws_mobile_voice_endpoint)
    logger.info(f"{log_prefix} registered /ws/mobile-voice")

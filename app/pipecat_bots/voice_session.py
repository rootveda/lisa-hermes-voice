"""Process-local voice session tracking."""

from __future__ import annotations

import asyncio
import threading
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from fastapi import WebSocket

_lock = threading.Lock()
_webrtc_sessions_active = 0

_voice_ws_lock = asyncio.Lock()
_active_voice_ws: WebSocket | None = None
_voice_ws_active_count = 0


def increment_webrtc_session() -> int:
    global _webrtc_sessions_active
    with _lock:
        _webrtc_sessions_active += 1
        return _webrtc_sessions_active


def decrement_webrtc_session() -> int:
    global _webrtc_sessions_active
    with _lock:
        _webrtc_sessions_active = max(0, _webrtc_sessions_active - 1)
        return _webrtc_sessions_active


def webrtc_sessions_active() -> int:
    with _lock:
        return _webrtc_sessions_active


async def claim_voice_websocket(websocket: WebSocket) -> None:
    """Close any prior voice socket so only one STT/LLM turn runs at a time."""
    global _active_voice_ws, _voice_ws_active_count
    async with _voice_ws_lock:
        prior = _active_voice_ws
        _active_voice_ws = websocket
        _voice_ws_active_count = 1
    if prior is None or prior is websocket:
        return
    try:
        await prior.close(code=4409, reason="superseded by new voice session")
    except Exception:
        pass


async def release_voice_websocket(websocket: WebSocket) -> None:
    global _active_voice_ws, _voice_ws_active_count
    async with _voice_ws_lock:
        if _active_voice_ws is websocket:
            _active_voice_ws = None
            _voice_ws_active_count = 0


def voice_ws_active() -> int:
    return _voice_ws_active_count

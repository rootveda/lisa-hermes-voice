"""Workspace voice bridge helpers."""

from __future__ import annotations

import json
from unittest.mock import AsyncMock, patch

import pytest

from pipecat_bots.workspace_bridge_llm import (
    WorkspaceBridgeConfig,
    _parse_claude_auth_from_set_cookie,
    iter_send_stream_text,
    mint_workspace_session_token,
    parse_send_stream_sse_line,
)


def test_parse_chunk_delta():
    acc, err = parse_send_stream_sse_line(
        "chunk",
        {"delta": "Hello"},
        accumulated="",
    )
    assert err is None
    assert acc == "Hello"


def test_parse_chunk_full_replace():
    acc, err = parse_send_stream_sse_line(
        "chunk",
        {"text": "Full reply", "fullReplace": True},
        accumulated="old",
    )
    assert err is None
    assert acc == "Full reply"


def test_parse_error_event():
    acc, err = parse_send_stream_sse_line(
        "error",
        {"message": "boom"},
        accumulated="",
    )
    assert err == "boom"


def test_config_from_body():
    cfg = WorkspaceBridgeConfig.from_body(
        {
            "workspace_bridge": True,
            "workspace_session_key": "main",
            "workspace_friendly_id": "main",
            "workspace_auth_cookie": "tok",
        }
    )
    assert cfg is not None
    assert cfg.session_key == "main"
    assert cfg.auth_cookie == "tok"


def test_parse_claude_auth_from_set_cookie():
    token = _parse_claude_auth_from_set_cookie(
        "claude-auth=abc123; HttpOnly; Path=/; Max-Age=3600"
    )
    assert token == "abc123"


@pytest.mark.asyncio
async def test_mint_workspace_session_token():
    class _Resp:
        status_code = 200
        text = '{"ok":true}'
        cookies = {"claude-auth": "sess-tok"}

        @property
        def headers(self):
            return {}

    class _Client:
        async def post(self, url, json=None):
            return _Resp()

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

    with patch("pipecat_bots.workspace_bridge_llm.httpx.AsyncClient", return_value=_Client()):
        tok = await mint_workspace_session_token("http://127.0.0.1:13000", "secret")
    assert tok == "sess-tok"


@pytest.mark.asyncio
async def test_iter_send_stream_strips_gemma_markup():
    sse = (
        'event: chunk\ndata: {"delta": "<|channel>thought\\n<channel|>Hi there."}\n\n'
        'event: done\ndata: {"state": "complete"}\n\n'
    )

    class _Resp:
        status_code = 200

        async def aread(self):
            return b""

        async def aiter_text(self):
            yield sse

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

    class _Client:
        def stream(self, *args, **kwargs):
            return _Resp()

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

    cfg = WorkspaceBridgeConfig(
        workspace_url="http://127.0.0.1:13000",
        session_key="main",
        friendly_id="main",
    )
    with patch("pipecat_bots.workspace_bridge_llm.httpx.AsyncClient", return_value=_Client()):
        text = await iter_send_stream_text(cfg, "hello")
    assert text == "Hi there."

#!/usr/bin/env python3
"""E2E smoke: Workspace text chat + Lisa voice bridge (workspace send-stream path)."""
from __future__ import annotations

import asyncio
import json
import os
import sys
import uuid

import httpx

WORKSPACE = os.environ.get("LISA_WORKSPACE_URL", "http://127.0.0.1:13000").rstrip("/")
VOICE_WS = os.environ.get("LISA_VOICE_WS", "ws://127.0.0.1:7861/ws/mobile-voice")
PASSWORD = os.environ.get("HERMES_PASSWORD", "").strip()
SESSION = os.environ.get("LISA_BOOTSTRAP_SESSION", "main").strip() or "main"
MODEL = os.environ.get(
    "LISA_TEST_MODEL",
    os.environ.get("LISA_CHAT_MODEL", "ollama/gemma4:e2b-gpu-32k"),
)
PROMPT = os.environ.get("LISA_TEST_PROMPT", "Reply with exactly the word PONG and nothing else.")


def _fail(msg: str) -> None:
    print(f"FAIL: {msg}", file=sys.stderr)
    sys.exit(1)


def _load_password() -> str:
    if PASSWORD:
        return PASSWORD
    ws = os.environ.get("HERMES_WORKSPACE_DIR", os.path.expanduser("~/hermes-workspace"))
    env_path = os.path.join(ws, ".env")
    if os.path.isfile(env_path):
        for line in open(env_path, encoding="utf-8"):
            if line.startswith("HERMES_PASSWORD="):
                return line.split("=", 1)[1].strip().strip('"').strip("'")
    _fail("HERMES_PASSWORD not set")
    return ""


async def login(client: httpx.AsyncClient) -> str:
    password = _load_password()
    r = await client.post(f"{WORKSPACE}/api/auth", json={"password": password})
    if r.status_code != 200:
        _fail(f"login {r.status_code}: {(r.text or '')[:200]}")
    token = r.cookies.get("claude-auth")
    if not token:
        for part in (r.headers.get("set-cookie") or "").split(","):
            chunk = part.strip()
            if chunk.startswith("claude-auth="):
                token = chunk.split("=", 1)[1].split(";", 1)[0]
                break
    if not token:
        _fail("login ok but no claude-auth cookie")
    return str(token)


async def parse_send_stream(r: httpx.Response) -> str:
    sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "app"))
    from pipecat_bots.workspace_bridge_llm import parse_send_stream_sse_line  # noqa: WPS433

    accumulated = ""
    current_event = ""
    buffer = ""
    async for chunk in r.aiter_text():
        buffer += chunk
        while "\n\n" in buffer:
            block, buffer = buffer.split("\n\n", 1)
            if not block.strip():
                continue
            current_data = ""
            for line in block.split("\n"):
                if line.startswith("event: "):
                    current_event = line[7:].strip()
                elif line.startswith("data: "):
                    current_data += line[6:]
                elif line.startswith("data:"):
                    current_data += line[5:]
            if not current_event or not current_data or current_data.strip() == "[DONE]":
                continue
            try:
                data = json.loads(current_data)
            except json.JSONDecodeError:
                continue
            if not isinstance(data, dict):
                continue
            accumulated, err = parse_send_stream_sse_line(current_event, data, accumulated=accumulated)
            if err:
                _fail(err)
    return accumulated.strip()


async def test_text_chat(cookie: str) -> str:
    headers = {"Content-Type": "application/json", "Cookie": f"claude-auth={cookie}"}
    session_key = SESSION
    body = {
        "sessionKey": session_key,
        "friendlyId": session_key,
        "message": PROMPT,
        "model": MODEL,
        "idempotencyKey": str(uuid.uuid4()),
    }
    async with httpx.AsyncClient(timeout=httpx.Timeout(300.0, connect=10.0)) as client:
        async with client.stream("POST", f"{WORKSPACE}/api/send-stream", headers=headers, json=body) as r:
            if r.status_code != 200:
                body_txt = (await r.aread())[:400].decode(errors="replace")
                _fail(f"send-stream {r.status_code}: {body_txt}")
            reply = await parse_send_stream(r)
    if not reply:
        _fail("text chat returned empty reply")
    print(f"OK   text chat session={session_key!r} model={MODEL!r} reply={reply[:120]!r}")
    return session_key


async def test_voice_bridge(cookie: str, session_key: str, password: str) -> None:
    try:
        import websockets
    except ImportError:
        _fail("websockets package missing (pip install websockets)")

    sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "app"))
    from pipecat_bots.workspace_bridge_llm import (  # noqa: WPS433
        WorkspaceBridgeConfig,
        iter_send_stream_text,
        mint_workspace_session_token,
    )

    auth = cookie
    if not auth:
        auth = await mint_workspace_session_token(WORKSPACE, password)

    cfg = WorkspaceBridgeConfig(
        workspace_url=WORKSPACE,
        session_key=session_key,
        friendly_id=session_key,
        model=MODEL,
        auth_cookie=auth,
    )
    reply = await iter_send_stream_text(
        cfg,
        PROMPT,
        auth_cookie=auth,
        model=MODEL,
    )
    if not reply.strip():
        _fail("voice LLM path (workspace bridge) returned empty reply")
    print(f"OK   voice LLM path reply={reply[:120]!r}")

    ready = {
        "type": "client-ready",
        "workspace_bridge": True,
        "workspace_session_key": session_key,
        "workspace_friendly_id": session_key,
        "model": MODEL,
        "messages": [{"role": "user", "content": PROMPT}],
        "asr_target_lang": "en-US",
    }
    try:
        async with websockets.connect(VOICE_WS, open_timeout=30, close_timeout=5) as ws:
            await ws.send(json.dumps(ready))
            await asyncio.sleep(12)
            await ws.close()
    except websockets.exceptions.ConnectionClosedError as exc:
        _fail(f"voice WS closed early: {exc}")
    print("OK   voice WS client-ready accepted (ASR + bridge pipeline started)")


async def test_new_session(cookie: str, password: str) -> str:
    headers = {"Content-Type": "application/json", "Cookie": f"claude-auth={cookie}"}
    async with httpx.AsyncClient(timeout=httpx.Timeout(300.0, connect=10.0)) as client:
        r = await client.post(f"{WORKSPACE}/api/sessions", headers=headers, json={})
        if r.status_code != 200:
            _fail(f"create session {r.status_code}: {(r.text or '')[:300]}")
        data = r.json()
        session_key = str(data.get("sessionKey") or "")
        if not session_key:
            _fail(f"create session invalid response: {data}")
        entry = data.get("entry") if isinstance(data.get("entry"), dict) else {}
        created_model = entry.get("model") if isinstance(entry, dict) else None
        if created_model == "hermes-agent":
            _fail(f"new session default model is hermes-agent (expected Ollama bootstrap model)")
        body = {
            "sessionKey": session_key,
            "friendlyId": session_key,
            "message": PROMPT,
            "idempotencyKey": str(uuid.uuid4()),
        }
        async with client.stream(
            "POST", f"{WORKSPACE}/api/send-stream", headers=headers, json=body
        ) as sr:
            if sr.status_code != 200:
                body_txt = (await sr.aread())[:400].decode(errors="replace")
                _fail(f"new-session send-stream {sr.status_code}: {body_txt}")
            reply = await parse_send_stream(sr)
    if not reply:
        _fail("new session text chat returned empty reply")
    print(
        f"OK   new session session={session_key!r} model={created_model!r} reply={reply[:80]!r}"
    )
    await test_voice_bridge(cookie, session_key, password)
    return session_key


async def main() -> None:
    password = _load_password()
    async with httpx.AsyncClient(timeout=httpx.Timeout(30.0, connect=5.0)) as client:
        cookie = await login(client)
    await test_text_chat(cookie)
    await test_new_session(cookie, password)
    print("PASS all stack e2e checks")


if __name__ == "__main__":
    asyncio.run(main())

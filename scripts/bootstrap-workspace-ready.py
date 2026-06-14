#!/usr/bin/env python3
"""Bootstrap Workspace session `main` with a Hi message so Lisa voice works immediately."""

from __future__ import annotations

import json
import os
import sys
import time
import uuid
from pathlib import Path

import httpx

ROOT = Path(__file__).resolve().parents[1]
WORKSPACE = os.environ.get("LISA_WORKSPACE_URL", "http://127.0.0.1:13000").rstrip("/")
SESSION = os.environ.get("LISA_BOOTSTRAP_SESSION", "main")
MODEL = os.environ.get("LISA_CHAT_MODEL", os.environ.get("LISA_TEST_MODEL", "")).strip()
BOOTSTRAP_JSON = ROOT / "nemoclaw" / ".lisa-bootstrap.json"


def _load_password() -> str:
    pw = (os.environ.get("HERMES_PASSWORD") or "").strip()
    if pw:
        return pw
    ws = os.environ.get("HERMES_WORKSPACE_DIR", str(Path.home() / "hermes-workspace"))
    env_file = Path(ws) / ".env"
    if env_file.is_file():
        for line in env_file.read_text(encoding="utf-8").splitlines():
            if line.startswith("HERMES_PASSWORD="):
                return line.split("=", 1)[1].strip().strip('"').strip("'")
    raise RuntimeError("HERMES_PASSWORD not set")


def _parse_sse(text: str) -> tuple[str, str | None]:
    sys.path.insert(0, str(ROOT / "app"))
    from pipecat_bots.workspace_bridge_llm import parse_send_stream_sse_line  # noqa: WPS433

    accumulated = ""
    current_event = ""
    stream_error: str | None = None
    buffer = text
    while "\n\n" in buffer:
        block, buffer = buffer.split("\n\n", 1)
        current_data = ""
        for line in block.split("\n"):
            if line.startswith("event: "):
                current_event = line[7:].strip()
            elif line.startswith("event:"):
                current_event = line[6:].strip()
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
        if isinstance(data, dict):
            accumulated, err = parse_send_stream_sse_line(current_event, data, accumulated=accumulated)
            if err:
                stream_error = err
    return accumulated.strip(), stream_error


def main() -> int:
    if not MODEL:
        print("ERROR: LISA_CHAT_MODEL not set (run setup-ollama-model.sh first)", file=sys.stderr)
        return 1
    if not MODEL.startswith("ollama/"):
        print(
            f"ERROR: Lisa only supports local Ollama models, got {MODEL!r}. "
            "Re-run: bash scripts/setup-ollama-model.sh --yes --non-interactive",
            file=sys.stderr,
        )
        return 1

    password = _load_password()
    with httpx.Client(timeout=httpx.Timeout(300.0, connect=10.0)) as client:
        r = client.post(f"{WORKSPACE}/api/auth", json={"password": password})
        if r.status_code != 200:
            print(f"ERROR: login failed {r.status_code}", file=sys.stderr)
            return 1
        token = r.cookies.get("claude-auth") or ""
        if not token:
            print("ERROR: no claude-auth cookie", file=sys.stderr)
            return 1

        headers = {"Content-Type": "application/json", "Cookie": f"claude-auth={token}"}
        body = {
            "sessionKey": SESSION,
            "friendlyId": SESSION,
            "message": "Hi",
            "model": MODEL,
            "idempotencyKey": str(uuid.uuid4()),
        }
        with client.stream("POST", f"{WORKSPACE}/api/send-stream", headers=headers, json=body) as sr:
            if sr.status_code != 200:
                print(f"ERROR: send-stream {sr.status_code}: {sr.read().decode()[:300]}", file=sys.stderr)
                return 1
            reply, stream_error = _parse_sse(sr.read().decode(errors="replace"))
        if stream_error:
            print(f"ERROR: bootstrap chat failed: {stream_error}", file=sys.stderr)
            return 1
        if not reply:
            print(
                "ERROR: bootstrap chat returned empty reply. "
                "Check Ollama (ollama ps) and gateway logs, then re-run: "
                "bash scripts/bootstrap-workspace-ready.sh",
                file=sys.stderr,
            )
            return 1

    payload = {
        "ready": True,
        "model": MODEL,
        "sessionKey": SESSION,
        "replyPreview": reply[:200],
        "ts": int(time.time()),
    }
    BOOTSTRAP_JSON.parent.mkdir(parents=True, exist_ok=True)
    BOOTSTRAP_JSON.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    print(f"OK   bootstrap session={SESSION!r} model={MODEL!r} reply={reply[:80]!r}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

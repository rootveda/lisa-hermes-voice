"""Lisa ↔ Hermes HTTP client (kanban dashboard API + agent gateway chat)."""

from __future__ import annotations

import json
import os
import re
import subprocess
from pathlib import Path
from typing import Any

import httpx
from loguru import logger

from pipecat_bots.hermes_runtime import hermes_hooked
from pipecat_bots.repo_root import resolve_repo_root

_THOUGHT_RE = re.compile(
    r"<\|channel>thought[\s\S]*?(?:<\|channel\|>|<channel\|>|</channel>)",
    re.IGNORECASE,
)
_SESSION_TOKEN_RE = re.compile(r'__HERMES_SESSION_TOKEN__="([^"]+)"')


def _dashboard_json_path() -> Path:
    override = (os.environ.get("HERMES_DASHBOARD_JSON") or "").strip()
    if override:
        return Path(override)
    return resolve_repo_root() / "app" / "rag_data" / "hermes_dashboard.json"


def _read_dashboard_json() -> dict:
    p = _dashboard_json_path()
    if not p.is_file():
        return {}
    try:
        data = json.loads(p.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


def _read_api_key_from_sandbox_env() -> str:
    sandbox = os.environ.get("NEMOCLAW_SANDBOX_NAME", "hermes-voice")
    try:
        proc = subprocess.run(
            ["docker", "ps", "--format", "{{.Names}}"],
            capture_output=True,
            text=True,
            timeout=10,
        )
        cid = ""
        for name in (proc.stdout or "").splitlines():
            if name.startswith(f"openshell-{sandbox}-"):
                cid = name
                break
        if not cid:
            return ""
        proc = subprocess.run(
            [
                "docker",
                "exec",
                cid,
                "bash",
                "-c",
                "grep -E '^API_SERVER_KEY=' /sandbox/.hermes/.env 2>/dev/null | head -1",
            ],
            capture_output=True,
            text=True,
            timeout=15,
        )
        line = (proc.stdout or "").strip()
        if line.startswith("API_SERVER_KEY="):
            return line.split("=", 1)[1].strip().strip('"').strip("'")
    except Exception as exc:
        logger.debug(f"[hermes_client] sandbox env read failed: {exc}")
    return ""


def get_hermes_config() -> dict[str, Any]:
    """Return dashboard/gateway ports and API key (may be empty)."""
    blob = _read_dashboard_json()
    dash_port = int(
        os.environ.get("HERMES_DASHBOARD_HOST_PORT")
        or blob.get("dashboard_port")
        or 9119
    )
    gw_port = int(
        os.environ.get("HERMES_GATEWAY_HOST_PORT")
        or blob.get("gateway_port")
        or 8642
    )
    api_key = (
        (os.environ.get("HERMES_DASHBOARD_API_KEY") or "").strip()
        or str(blob.get("api_key") or "").strip()
        or _read_api_key_from_sandbox_env()
    )
    model = (
        (os.environ.get("HERMES_OLLAMA_MODEL") or "").strip()
        or (os.environ.get("NEMOCLAW_MODEL") or "").strip()
        or "hermes-agent"
    )
    return {
        "dashboard_url": f"http://127.0.0.1:{dash_port}",
        "gateway_url": f"http://127.0.0.1:{gw_port}",
        "dashboard_port": dash_port,
        "gateway_port": gw_port,
        "api_key": api_key,
        "model": model,
    }


def _dashboard_healthy(cfg: dict[str, Any]) -> bool:
    try:
        r = httpx.get(
            f"{cfg['dashboard_url']}/api/status",
            timeout=httpx.Timeout(3.0, connect=2.0),
        )
        return r.status_code == 200
    except Exception:
        return False


def hermes_tools_available() -> bool:
    if not hermes_hooked():
        return False
    cfg = get_hermes_config()
    if not cfg.get("api_key"):
        return False
    return _dashboard_healthy(cfg)


def _auth_headers(cfg: dict[str, Any]) -> dict[str, str]:
    key = cfg.get("api_key") or ""
    if not key:
        return {}
    return {"Authorization": f"Bearer {key}"}


def _fetch_dashboard_session_token(cfg: dict[str, Any]) -> str:
    """Hermes dashboard APIs use an ephemeral session token embedded in the SPA HTML."""
    try:
        r = httpx.get(
            f"{cfg['dashboard_url']}/",
            timeout=httpx.Timeout(5.0, connect=2.0),
        )
        r.raise_for_status()
        m = _SESSION_TOKEN_RE.search(r.text or "")
        if m:
            return m.group(1)
    except Exception as exc:
        logger.debug(f"[hermes_client] dashboard session token fetch failed: {exc}")
    return ""


def _dashboard_headers(cfg: dict[str, Any]) -> dict[str, str]:
    token = _fetch_dashboard_session_token(cfg)
    if token:
        return {
            "X-Hermes-Session-Token": token,
            "Accept": "application/json",
        }
    return {**_auth_headers(cfg), "Accept": "application/json"}


def _http_get_json(cfg: dict[str, Any], path: str, *, timeout: float = 8.0) -> dict[str, Any]:
    url = f"{cfg['dashboard_url']}{path}"
    try:
        r = httpx.get(
            url,
            headers=_dashboard_headers(cfg),
            timeout=httpx.Timeout(timeout, connect=3.0),
        )
        if r.status_code == 401:
            return {"ok": False, "error": "Hermes dashboard unauthorized (stale session or Hermes down)"}
        r.raise_for_status()
        ctype = (r.headers.get("content-type") or "").lower()
        if "json" not in ctype:
            return {"ok": False, "error": f"Hermes dashboard returned non-JSON for {path}"}
        data = r.json()
        return {"ok": True, "data": data}
    except Exception as exc:
        logger.warning(f"[hermes_client] GET {path} failed: {exc}")
        return {"ok": False, "error": str(exc)}


def _normalize_tasks_payload(data: Any) -> list[dict[str, Any]]:
    if isinstance(data, list):
        return [t for t in data if isinstance(t, dict)]
    if isinstance(data, dict):
        columns = data.get("columns")
        if isinstance(columns, list):
            flat: list[dict[str, Any]] = []
            for col in columns:
                if not isinstance(col, dict):
                    continue
                col_name = str(col.get("name") or col.get("column") or "").strip()
                tasks = col.get("tasks")
                if not isinstance(tasks, list):
                    continue
                for task in tasks:
                    if not isinstance(task, dict):
                        continue
                    row = dict(task)
                    if col_name and not row.get("status") and not row.get("column"):
                        row["column"] = col_name
                    flat.append(row)
            if flat:
                return flat
        for key in ("tasks", "items", "results", "data"):
            val = data.get(key)
            if isinstance(val, list):
                return [t for t in val if isinstance(t, dict)]
    return []


def _task_title(task: dict[str, Any]) -> str:
    for key in ("title", "name", "summary", "text", "description"):
        val = task.get(key)
        if isinstance(val, str) and val.strip():
            return val.strip()
    tid = task.get("id") or task.get("task_id")
    return f"Task {tid}" if tid is not None else "Untitled task"


def _task_status(task: dict[str, Any]) -> str:
    for key in ("status", "state", "column", "lane"):
        val = task.get(key)
        if isinstance(val, str) and val.strip():
            return val.strip()
    return ""


def list_kanban_tasks(*, board: str | None = None) -> dict[str, Any]:
    if not hermes_tools_available():
        return {"ok": False, "error": "Hermes tools unavailable (hook Hermes in Tools Manager)"}
    cfg = get_hermes_config()
    board_name = (board or "").strip() or "default"
    path = "/api/plugins/kanban/board"
    if board:
        path = f"{path}?board={httpx.QueryParams({'board': board})['board']}"

    resp = _http_get_json(cfg, path)
    if not resp.get("ok"):
        return resp
    tasks = _normalize_tasks_payload(resp.get("data"))
    return {
        "ok": True,
        "board": board_name,
        "tasks": tasks,
        "count": len(tasks),
    }


def format_kanban_for_context(
    tasks: list[dict[str, Any]],
    board_name: str = "default",
    *,
    max_chars: int | None = None,
) -> str:
    cap = max_chars or int(os.environ.get("VOICE_HERMES_CONTEXT_CHARS", "1500"))
    if not tasks:
        return f"Board: {board_name}\nNo tasks on the kanban board."
    lines = [f"Board: {board_name}", f"Task count: {len(tasks)}"]
    for i, task in enumerate(tasks, 1):
        title = _task_title(task)
        status = _task_status(task)
        line = f"{i}. {title}"
        if status:
            line += f" ({status})"
        lines.append(line)
    text = "\n".join(lines)
    if len(text) > cap:
        text = text[: cap - 3] + "..."
    return text


def format_agent_reply_for_context(reply: str) -> str:
    text = (reply or "").strip()
    if not text:
        return ""
    text = _THOUGHT_RE.sub("", text)
    text = re.sub(r"<\|?\/?channel\|?>", "", text, flags=re.IGNORECASE)
    text = re.sub(r"^\s*thought(?=[A-Za-z])", "", text, flags=re.IGNORECASE)
    text = re.sub(r"^\s*thought\b[\s:,\-]*", "", text, flags=re.IGNORECASE)
    text = re.sub(r"\s+", " ", text).strip()
    return text


def ask_hermes_agent(message: str, *, max_tokens: int | None = None) -> dict[str, Any]:
    if not hermes_tools_available():
        return {"ok": False, "error": "Hermes tools unavailable (hook Hermes in Tools Manager)"}
    msg = (message or "").strip()
    if not msg:
        return {"ok": False, "error": "empty message"}
    cfg = get_hermes_config()
    tokens = max_tokens or int(os.environ.get("HERMES_AGENT_MAX_TOKENS", "256"))
    payload = {
        "model": cfg["model"],
        "messages": [{"role": "user", "content": msg}],
        "max_tokens": tokens,
    }
    try:
        r = httpx.post(
            f"{cfg['gateway_url']}/v1/chat/completions",
            headers={
                **_auth_headers(cfg),
                "Content-Type": "application/json",
            },
            json=payload,
            timeout=httpx.Timeout(90.0, connect=5.0),
        )
        if r.status_code == 401:
            return {"ok": False, "error": "Hermes gateway unauthorized"}
        r.raise_for_status()
        data = r.json()
        choices = data.get("choices") or []
        if not choices:
            return {"ok": False, "error": "empty agent response"}
        content = (choices[0].get("message") or {}).get("content") or ""
        cleaned = format_agent_reply_for_context(str(content))
        if not cleaned:
            return {"ok": False, "error": "agent returned empty content"}
        return {"ok": True, "reply": cleaned, "raw": content}
    except Exception as exc:
        logger.warning(f"[hermes_client] agent chat failed: {exc}")
        return {"ok": False, "error": str(exc)}

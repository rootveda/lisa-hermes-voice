"""Hermes Workspace send-stream bridge for Lisa voice (no local LLM)."""

from __future__ import annotations

import json
import os
import uuid
from dataclasses import dataclass
from typing import Any, Callable

import httpx
from loguru import logger

from pipecat.frames.frames import (
    Frame,
    LLMContextFrame,
    LLMFullResponseEndFrame,
    LLMFullResponseStartFrame,
    LLMTextFrame,
    LLMUpdateSettingsFrame,
)
from pipecat.processors.aggregators.llm_context import LLMContext
from pipecat.processors.frame_processor import FrameDirection
from pipecat.services.llm_service import LLMService

from pipecat_bots.hermes_client import format_agent_reply_for_context


def read_workspace_password() -> str:
    """Workspace UI password from environment (set from your Hermes install)."""
    return (
        (os.environ.get("HERMES_WORKSPACE_PASSWORD") or "").strip()
        or (os.environ.get("HERMES_PASSWORD") or "").strip()
    )


def _parse_claude_auth_from_set_cookie(set_cookie: str) -> str:
    for part in set_cookie.split(","):
        chunk = part.strip()
        if chunk.startswith("claude-auth="):
            token = chunk.split("=", 1)[1].split(";", 1)[0].strip()
            if token:
                return token
    return ""


async def mint_workspace_session_token(workspace_url: str, password: str) -> str:
    """Exchange HERMES_WORKSPACE_PASSWORD for a claude-auth session token (HttpOnly in browser)."""
    url = f"{workspace_url.rstrip('/')}/api/auth"
    async with httpx.AsyncClient(timeout=httpx.Timeout(20.0, connect=5.0)) as client:
        response = await client.post(url, json={"password": password})
        if response.status_code != 200:
            body = (response.text or "")[:300]
            raise RuntimeError(
                f"Workspace login failed ({response.status_code}): {body or response.reason_phrase}"
            )
        token = response.cookies.get("claude-auth")
        if token:
            return str(token)
        set_cookie = response.headers.get("set-cookie", "")
        token = _parse_claude_auth_from_set_cookie(set_cookie)
        if token:
            return token
    raise RuntimeError("Workspace login succeeded but no session token was returned")


@dataclass(frozen=True)
class WorkspaceBridgeConfig:
    workspace_url: str
    session_key: str
    friendly_id: str
    model: str = ""
    auth_cookie: str = ""
    locale: str = "en"

    @classmethod
    def from_body(cls, body: dict[str, Any] | None) -> WorkspaceBridgeConfig | None:
        if not isinstance(body, dict) or not body.get("workspace_bridge"):
            return None
        host = (os.environ.get("HERMES_WORKSPACE_HOST") or "127.0.0.1").strip()
        port = (os.environ.get("HERMES_WORKSPACE_HOST_PORT") or "13000").strip()
        override = (body.get("workspace_url") or os.environ.get("HERMES_WORKSPACE_HTTP_URL") or "").strip()
        if override:
            base = override.rstrip("/")
        elif host in ("0.0.0.0", "::", "[::]"):
            base = f"http://127.0.0.1:{port}"
        else:
            base = f"http://{host}:{port}"
        session_key = str(body.get("workspace_session_key") or "main").strip() or "main"
        friendly_id = str(body.get("workspace_friendly_id") or session_key).strip() or session_key
        model = str(body.get("workspace_model") or "").strip()
        auth = str(body.get("workspace_auth_cookie") or "").strip()
        locale = str(body.get("workspace_locale") or "en").strip() or "en"
        return cls(
            workspace_url=base,
            session_key=session_key,
            friendly_id=friendly_id,
            model=model,
            auth_cookie=auth,
            locale=locale,
        )


def _last_user_text(context: LLMContext) -> str:
    messages = context.get_messages()
    for msg in reversed(messages):
        if not isinstance(msg, dict):
            continue
        if msg.get("role") != "user":
            continue
        content = msg.get("content")
        if isinstance(content, str) and content.strip():
            return content.strip()
        if isinstance(content, list):
            parts: list[str] = []
            for part in content:
                if isinstance(part, dict) and part.get("type") == "text":
                    text = part.get("text")
                    if isinstance(text, str) and text.strip():
                        parts.append(text.strip())
            if parts:
                return " ".join(parts)
    return ""


def parse_send_stream_sse_line(
    event: str,
    data: dict[str, Any],
    *,
    accumulated: str,
) -> tuple[str, str | None]:
    """Return (new_accumulated, error_message)."""
    if event == "error":
        msg = data.get("message") or data.get("error") or "Workspace stream error"
        return accumulated, str(msg)

    if event == "assistant":
        text = data.get("text")
        if isinstance(text, str) and text.strip():
            return text if data.get("fullReplace") else accumulated + text, None
        return accumulated, None

    if event == "chunk":
        full_replace = data.get("fullReplace") is True
        delta = (
            data.get("delta")
            or data.get("text")
            or data.get("content")
            or data.get("chunk")
            or ""
        )
        if not isinstance(delta, str) or not delta:
            return accumulated, None
        if full_replace:
            return delta, None
        return accumulated + delta, None

    if event == "done":
        message = data.get("message")
        if isinstance(message, dict):
            content = message.get("content")
            if isinstance(content, list):
                text_parts: list[str] = []
                for block in content:
                    if isinstance(block, dict) and block.get("type") == "text":
                        t = block.get("text")
                        if isinstance(t, str) and t.strip():
                            text_parts.append(t.strip())
                if text_parts:
                    return "\n".join(text_parts), None
        return accumulated, None

    return accumulated, None


_PLACEHOLDER_MODELS = frozenset({"hermes-agent", "unknown", ""})


def _lisa_default_chat_model() -> str:
    raw = (os.environ.get("LISA_CHAT_MODEL") or os.environ.get("HERMES_OLLAMA_MODEL") or "").strip()
    if raw.startswith("ollama/"):
        return raw
    if raw:
        return f"ollama/{raw}" if "/" not in raw else raw
    return ""


async def resolve_workspace_model(
    config: WorkspaceBridgeConfig,
    *,
    auth_cookie: str = "",
) -> str:
    """Model for send-stream — client hint, session status, then catalog default."""
    if config.model.strip() and config.model.strip() not in _PLACEHOLDER_MODELS:
        return config.model.strip()

    lisa_default = _lisa_default_chat_model()
    from_env = (os.environ.get("HERMES_OLLAMA_MODEL") or "").strip()
    headers: dict[str, str] = {}
    cookie = (auth_cookie or config.auth_cookie or "").strip()
    if cookie:
        headers["Cookie"] = f"claude-auth={cookie}"

    base = config.workspace_url.rstrip("/")
    status_url = f"{base}/api/session-status?sessionKey={config.session_key}"
    try:
        async with httpx.AsyncClient(timeout=httpx.Timeout(10.0, connect=3.0)) as client:
            response = await client.get(status_url, headers=headers)
            if response.status_code == 200:
                data = response.json()
                payload = data.get("payload") if isinstance(data, dict) else None
                if isinstance(payload, dict):
                    model = payload.get("model")
                    if isinstance(model, str) and model.strip() and model.strip() not in _PLACEHOLDER_MODELS:
                        return model.strip()
            models_url = f"{base}/api/models"
            response = await client.get(models_url, headers=headers)
            if response.status_code == 200:
                data = response.json()
                models = data.get("models") if isinstance(data, dict) else None
                if isinstance(models, list) and models:
                    first = models[0]
                    if isinstance(first, dict):
                        mid = first.get("id") or first.get("name")
                        if isinstance(mid, str) and mid.strip():
                            return mid.strip()
    except Exception as exc:
        logger.warning(f"[workspace_bridge] model resolve failed: {exc}")

    if lisa_default:
        return lisa_default
    if from_env:
        return from_env
    return "hermes-agent"


async def iter_send_stream_text(
    config: WorkspaceBridgeConfig,
    message: str,
    *,
    auth_cookie: str = "",
    model: str = "",
    on_chunk: Callable[[str, str], Any] | None = None,
    timeout_sec: float = 600.0,
) -> str:
    """POST /api/send-stream and return final assistant text."""
    url = f"{config.workspace_url.rstrip('/')}/api/send-stream"
    headers = {"Content-Type": "application/json"}
    cookie = (auth_cookie or config.auth_cookie or "").strip()
    if cookie:
        headers["Cookie"] = f"claude-auth={cookie}"

    resolved_model = (model or config.model or "").strip()
    if not resolved_model:
        resolved_model = await resolve_workspace_model(config, auth_cookie=cookie)

    payload = {
        "sessionKey": config.session_key,
        "friendlyId": config.friendly_id,
        "message": message,
        "locale": config.locale,
        "idempotencyKey": str(uuid.uuid4()),
    }
    if resolved_model:
        payload["model"] = resolved_model

    logger.info(
        f"[workspace_bridge] send-stream session={config.session_key!r} "
        f"model={resolved_model!r} user_chars={len(message)}"
    )

    accumulated = ""
    async with httpx.AsyncClient(timeout=httpx.Timeout(timeout_sec, connect=10.0)) as client:
        async with client.stream("POST", url, headers=headers, json=payload) as response:
            if response.status_code == 401:
                raise RuntimeError("Workspace unauthorized (log in to Hermes Workspace)")
            if response.status_code >= 400:
                body = (await response.aread()).decode("utf-8", errors="replace")[:500]
                raise RuntimeError(f"Workspace send-stream failed ({response.status_code}): {body}")

            current_event = ""
            buffer = ""
            async for chunk in response.aiter_text():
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
                    if not current_event or not current_data:
                        continue
                    if current_data.strip() == "[DONE]":
                        continue
                    try:
                        data = json.loads(current_data)
                    except json.JSONDecodeError:
                        continue
                    if not isinstance(data, dict):
                        continue
                    accumulated, err = parse_send_stream_sse_line(
                        current_event, data, accumulated=accumulated
                    )
                    if err:
                        raise RuntimeError(err)
                    if on_chunk and accumulated:
                        result = on_chunk(accumulated, current_event)
                        if hasattr(result, "__await__"):
                            await result

    cleaned = format_agent_reply_for_context(accumulated)
    if not cleaned:
        raise RuntimeError("Workspace returned empty assistant reply")
    return cleaned


class WorkspaceBridgeLLMService(LLMService):
    """Routes voice turns to Hermes via Workspace send-stream (no local LLM)."""

    def __init__(self, config: WorkspaceBridgeConfig, **kwargs):
        super().__init__(**kwargs)
        self._config = config
        self._auth_cookie = (config.auth_cookie or "").strip()
        self._auth_resolved = bool(self._auth_cookie)

    async def _resolve_auth_cookie(self) -> str:
        if self._auth_resolved:
            return self._auth_cookie
        password = read_workspace_password()
        if password:
            try:
                self._auth_cookie = await mint_workspace_session_token(
                    self._config.workspace_url,
                    password,
                )
                logger.info("[workspace_bridge] minted Workspace session from server password")
            except Exception as exc:
                logger.warning(f"[workspace_bridge] server password login failed: {exc}")
        self._auth_resolved = True
        return self._auth_cookie

    async def process_frame(self, frame: Frame, direction: FrameDirection):
        await super().process_frame(frame, direction)

        context = None
        if isinstance(frame, LLMContextFrame):
            context = frame.context
        elif isinstance(frame, LLMUpdateSettingsFrame):
            await self._update_settings(frame.settings)
            return
        else:
            await self.push_frame(frame, direction)
            return

        if not context:
            return

        user_text = _last_user_text(context)
        if not user_text:
            logger.warning("[workspace_bridge] empty user text; skipping turn")
            return

        try:
            auth_cookie = await self._resolve_auth_cookie()
            if not auth_cookie and read_workspace_password():
                raise RuntimeError(
                    "Workspace voice bridge could not authenticate (check HERMES_WORKSPACE_PASSWORD)"
                )

            await self.push_frame(LLMFullResponseStartFrame())
            await self.start_processing_metrics()

            prev_len = 0

            async def _emit_chunk(acc: str, _event: str) -> None:
                nonlocal prev_len
                if len(acc) <= prev_len:
                    return
                delta = acc[prev_len:]
                prev_len = len(acc)
                if delta:
                    await self.push_frame(LLMTextFrame(text=delta))

            final_text = await iter_send_stream_text(
                self._config,
                user_text,
                auth_cookie=auth_cookie,
                on_chunk=_emit_chunk,
            )
            if len(final_text) > prev_len:
                await self.push_frame(LLMTextFrame(text=final_text[prev_len:]))
            elif prev_len == 0 and final_text:
                await self.push_frame(LLMTextFrame(text=final_text))

            logger.info(
                f"[workspace_bridge] session={self._config.session_key!r} "
                f"model={self._config.model.strip() or 'resolved'} "
                f"user_chars={len(user_text)} reply_chars={len(final_text)}"
            )
        except Exception as exc:
            logger.warning(f"[workspace_bridge] turn failed: {exc}")
            await self.push_frame(LLMTextFrame(text=f"Workspace error: {exc}"))
        finally:
            await self.stop_processing_metrics()
            await self.push_frame(LLMFullResponseEndFrame())

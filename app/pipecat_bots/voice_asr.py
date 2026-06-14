"""Ensure Nemotron ASR is running before voice pipeline starts."""

from __future__ import annotations

import asyncio
import os
import subprocess
from pathlib import Path

import httpx
from loguru import logger

ASR_HEALTH_URL = (os.environ.get("NVIDIA_ASR_HEALTH_URL") or "http://127.0.0.1:8080/health").strip()
ASR_START_TIMEOUT_SEC = float(os.environ.get("ASR_START_TIMEOUT_SEC", "180"))


async def ensure_asr_ready() -> None:
    """Start Nemotron ASR if idle-shutdown stopped it; wait until :8080 is healthy."""
    if await _asr_healthy():
        return

    from pipecat_bots.repo_root import resolve_repo_root

    app_dir = resolve_repo_root() / "app"
    nemotron_sh = app_dir / "scripts" / "nemotron.sh"
    if not nemotron_sh.is_file():
        raise RuntimeError(f"Missing Nemotron script: {nemotron_sh}")

    logger.info("[voice-asr] Nemotron ASR not ready; starting container...")
    proc = await asyncio.create_subprocess_exec(
        str(nemotron_sh),
        "start",
        "--no-llm",
        "--no-tts",
        cwd=str(app_dir),
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
    )
    stdout, _ = await proc.communicate()
    if proc.returncode != 0:
        tail = (stdout or b"").decode("utf-8", errors="replace")[-800:]
        raise RuntimeError(f"nemotron.sh start failed ({proc.returncode}): {tail}")

    deadline = asyncio.get_event_loop().time() + ASR_START_TIMEOUT_SEC
    while asyncio.get_event_loop().time() < deadline:
        if await _asr_healthy():
            logger.info("[voice-asr] Nemotron ASR ready")
            return
        await asyncio.sleep(1.0)

    raise RuntimeError(
        f"Nemotron ASR did not become healthy at {ASR_HEALTH_URL} within {ASR_START_TIMEOUT_SEC:.0f}s"
    )


async def _asr_healthy() -> bool:
    try:
        async with httpx.AsyncClient(timeout=httpx.Timeout(2.0, connect=1.0)) as client:
            response = await client.get(ASR_HEALTH_URL)
            return response.status_code == 200
    except Exception:
        return False

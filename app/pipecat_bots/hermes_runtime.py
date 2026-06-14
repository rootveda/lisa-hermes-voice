"""Persisted Hermes hook state (attach / detach NemoClaw sidecar)."""

from __future__ import annotations

import json
import os
from pathlib import Path

from pipecat_bots.repo_root import resolve_repo_root

_runtime_override: bool | None = None


def _runtime_json_path() -> Path:
    override = (os.environ.get("HERMES_RUNTIME_JSON") or "").strip()
    if override:
        return Path(override)
    return resolve_repo_root() / "app" / "rag_data" / "hermes_runtime.json"


def _load_runtime_blob() -> dict:
    p = _runtime_json_path()
    if not p.is_file():
        return {}
    try:
        data = json.loads(p.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


def _save_runtime_blob(blob: dict) -> None:
    p = _runtime_json_path()
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(json.dumps(blob, indent=2), encoding="utf-8")


def hermes_hooked() -> bool:
    """True when Hermes should be attached (default on for backward compatibility)."""
    global _runtime_override
    if _runtime_override is None:
        blob = _load_runtime_blob()
        if "hooked" in blob:
            _runtime_override = bool(blob.get("hooked"))
        else:
            env_default = (os.environ.get("HERMES_HOOKED_DEFAULT") or "1").strip().lower()
            _runtime_override = env_default not in ("0", "false", "no", "off")
    return bool(_runtime_override)


def set_hermes_hooked(hooked: bool) -> None:
    global _runtime_override
    _runtime_override = bool(hooked)
    blob = _load_runtime_blob()
    blob["hooked"] = _runtime_override
    _save_runtime_blob(blob)


def hermes_runtime_payload() -> dict:
    blob = _load_runtime_blob()
    return {
        "hooked": hermes_hooked(),
        "config_path": str(_runtime_json_path()),
        "updated_at": blob.get("updated_at"),
    }

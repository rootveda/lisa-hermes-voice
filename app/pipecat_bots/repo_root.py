"""Resolve Lisa — Hermes Voice project root."""

from __future__ import annotations

import os
from pathlib import Path


def _is_repo_root(p: Path) -> bool:
    return (p / "plugin.manifest.json").is_file() or (p / "scripts" / "voice_stack.sh").is_file()


def resolve_repo_root() -> Path:
    """Prefer WORKSPACE_ROOT / REPO_ROOT; walk parents for plugin.manifest.json."""
    for key in ("WORKSPACE_ROOT", "REPO_ROOT", "LISA_VOICE_ROOT"):
        raw = (os.environ.get(key) or "").strip()
        if raw:
            p = Path(raw).expanduser().resolve()
            if _is_repo_root(p):
                return p
    here = Path(__file__).resolve().parent
    for anc in (here, *here.parents):
        if _is_repo_root(anc):
            return anc
    return Path(__file__).resolve().parents[2]

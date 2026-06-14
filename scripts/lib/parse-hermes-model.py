#!/usr/bin/env python3
"""Read-only Hermes config.yaml model parsing (no writes)."""

from __future__ import annotations

import re
import sys
from pathlib import Path

try:
    import yaml
except ImportError:
    yaml = None  # type: ignore


def _load_config(path: Path) -> dict:
    text = path.read_text(encoding="utf-8", errors="replace")
    if yaml is not None:
        data = yaml.safe_load(text)
        return data if isinstance(data, dict) else {}
    # Minimal fallback without PyYAML
    out: dict = {}
    for line in text.splitlines():
        m = re.match(r"^model:\s*(.+)$", line.strip())
        if m:
            out["model"] = m.group(1).strip().strip('"').strip("'")
            break
    return out


def read_model(config_path: Path) -> str:
    cfg = _load_config(config_path)
    model = cfg.get("model")
    if isinstance(model, str) and model.strip():
        return model.strip()
    if isinstance(model, dict):
        default = model.get("default")
        provider = model.get("provider") or model.get("primary")
        if isinstance(default, str) and default.strip():
            default = default.strip()
            if isinstance(provider, str) and provider.strip() and "/" not in default:
                return f"{provider.strip()}/{default}"
            return default
    provider = cfg.get("provider")
    if isinstance(provider, str) and isinstance(model, str):
        return f"{provider.strip()}/{model.strip()}"
    return ""


def to_workspace_id(raw: str) -> str:
    raw = (raw or "").strip()
    if not raw:
        return ""
    if raw.startswith("ollama/"):
        return raw
    if "/" in raw:
        return raw
    # Bare Ollama tag
    return f"ollama/{raw}"


def is_cloud_id(workspace_id: str) -> bool:
    return workspace_id.startswith(
        ("anthropic/", "openai/", "openrouter/", "google/", "gemini/")
    )


def main() -> int:
    if len(sys.argv) < 3:
        print("usage: parse-hermes-model.py read|workspace-id CONFIG.yaml [RAW]", file=sys.stderr)
        return 2
    cmd = sys.argv[1]
    if cmd == "workspace-id" and len(sys.argv) == 3:
        raw = sys.argv[2]
    elif cmd == "workspace-id" and len(sys.argv) >= 4:
        raw = read_model(Path(sys.argv[2]))
    else:
        raw = read_model(Path(sys.argv[2]))
    if cmd == "read":
        if not raw:
            return 1
        print(raw)
        return 0
    if cmd == "workspace-id":
        wid = to_workspace_id(raw if len(sys.argv) == 3 and cmd == "workspace-id" else raw)
        if not wid:
            return 1
        print(wid)
        return 0
    return 2


if __name__ == "__main__":
    raise SystemExit(main())

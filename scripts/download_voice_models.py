#!/usr/bin/env python3
"""Download Lisa voice models (ASR + TTS) with CLI progress and per-model confirmation."""

from __future__ import annotations

import argparse
import json
import os
import shutil
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Callable

ASR_REPO = "nvidia/nemotron-3.5-asr-streaming-0.6b"
ASR_SLUG = "models--nvidia--nemotron-3.5-asr-streaming-0.6b"
XTTS_REPO = "coqui/XTTS-v2"
XTTS_REL = Path("tts_models--multilingual--multi-dataset--xtts_v2")
XTTS_FILES = ("model.pth", "config.json", "vocab.json", "speakers_xtts.pth")


@dataclass(frozen=True)
class VoiceModel:
    key: str
    name: str
    repo_id: str
    size_label: str
    role: str
    present: Callable[[Path], bool]
    download: Callable[[Path], None]


def _assets_root(arg: str | None) -> Path:
    if arg:
        return Path(arg).expanduser().resolve()
    env = (os.environ.get("HERMES_VOICE_ASSETS") or "").strip()
    if env:
        return Path(env).expanduser().resolve()
    return Path(__file__).resolve().parents[1] / "assets"


def _asr_hub(assets: Path) -> Path:
    return assets / "hf_cache" / "hub" / ASR_SLUG


def _asr_hub_legacy(assets: Path) -> Path:
    # Older downloads used cache_dir=hf_cache (missing hub/ segment).
    return assets / "hf_cache" / ASR_SLUG


def _migrate_asr_cache(assets: Path) -> None:
    legacy = _asr_hub_legacy(assets)
    target = _asr_hub(assets)
    if not legacy.is_dir() or target.is_dir():
        return
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.move(str(legacy), str(target))


def _xtts_dir(assets: Path) -> Path:
    return assets / "xtts_tts_data" / XTTS_REL


def asr_present(assets: Path) -> bool:
    _migrate_asr_cache(assets)
    hub = _asr_hub(assets)
    if not hub.is_dir():
        return False
    return any(hub.glob("snapshots/*/nemotron-3.5-asr-streaming-0.6b.nemo")) or any(
        hub.glob("snapshots/*/*.nemo")
    )


def xtts_present(assets: Path) -> bool:
    d = _xtts_dir(assets)
    return (d / "model.pth").is_file()


def _ensure_hf():
    try:
        from huggingface_hub import snapshot_download  # noqa: F401
    except ImportError:
        print("ERROR: huggingface_hub not installed. Run: ./scripts/setup_environment.sh", file=sys.stderr)
        sys.exit(1)


def download_asr(assets: Path) -> None:
    _ensure_hf()
    from huggingface_hub import snapshot_download

    cache_root = assets / "hf_cache"
    hub_cache = cache_root / "hub"
    hub_cache.mkdir(parents=True, exist_ok=True)
    os.environ.setdefault("HF_HOME", str(cache_root))
    print(f"  → Downloading {ASR_REPO} …")
    snapshot_download(
        repo_id=ASR_REPO,
        cache_dir=str(hub_cache),
    )
    _migrate_asr_cache(assets)
    if not asr_present(assets):
        raise RuntimeError(f"ASR download finished but cache not found under {_asr_hub(assets)}")


def download_xtts(assets: Path) -> None:
    _ensure_hf()
    from huggingface_hub import snapshot_download

    dest = _xtts_dir(assets)
    dest.mkdir(parents=True, exist_ok=True)
    print(f"  → Downloading {XTTS_REPO} …")
    tmp = assets / ".download_tmp" / "xtts_v2"
    if tmp.exists():
        shutil.rmtree(tmp)
    tmp.mkdir(parents=True, exist_ok=True)
    try:
        snapshot_download(
            repo_id=XTTS_REPO,
            local_dir=str(tmp),
            local_dir_use_symlinks=False,
        )
        for name in XTTS_FILES:
            src = tmp / name
            if not src.is_file():
                raise RuntimeError(f"Missing {name} in {XTTS_REPO} download")
            shutil.copy2(src, dest / name)
        optional = tmp / "hash.md5"
        if optional.is_file():
            shutil.copy2(optional, dest / "hash.md5")
    finally:
        shutil.rmtree(tmp.parent, ignore_errors=True)
    if not xtts_present(assets):
        raise RuntimeError(f"TTS download finished but model.pth missing in {dest}")


def catalog(assets: Path) -> list[VoiceModel]:
    return [
        VoiceModel(
            key="asr",
            name="Nemotron 3.5 ASR Streaming 0.6B",
            repo_id=ASR_REPO,
            size_label="~2.3 GB",
            role="Speech-to-text (GPU, Nemotron Docker)",
            present=asr_present,
            download=download_asr,
        ),
        VoiceModel(
            key="xtts",
            name="Coqui XTTS v2",
            repo_id=XTTS_REPO,
            size_label="~1.8 GB",
            role="Text-to-speech (GPU, Andrew Chipper voice)",
            present=xtts_present,
            download=download_xtts,
        ),
    ]


def print_catalog(assets: Path) -> list[VoiceModel]:
    models = catalog(assets)
    missing = [m for m in models if not m.present(assets)]
    print("")
    print("  Lisa voice models:")
    print("  ┌────┬──────────────────────────────────────────┬──────────┬─────────┐")
    print("  │ #  │ Model                                    │ Size     │ Status  │")
    print("  ├────┼──────────────────────────────────────────┼──────────┼─────────┤")
    for i, m in enumerate(models, 1):
        status = "OK" if m.present(assets) else "MISSING"
        name = m.name[:40].ljust(40)
        print(f"  │ {i}  │ {name} │ {m.size_label:8} │ {status:7} │")
    print("  └────┴──────────────────────────────────────────┴──────────┴─────────┘")
    for m in models:
        print(f"      • {m.repo_id} — {m.role}")
    print("")
    if missing:
        total = "~4 GB"
        print(f"  Missing: {len(missing)} model(s) (~{total} download).")
    return missing


def prompt_yes_no(question: str, default: bool = True) -> bool:
    hint = "Y/n" if default else "y/N"
    while True:
        try:
            reply = input(f"{question} [{hint}] ").strip().lower()
        except EOFError:
            return default
        if not reply:
            return default
        if reply in ("y", "yes"):
            return True
        if reply in ("n", "no"):
            return False
        print("  Please answer yes or no.")


def run_downloads(assets: Path, *, auto_yes: bool = False, non_interactive: bool = False) -> None:
    models = catalog(assets)
    missing = [m for m in models if not m.present(assets)]
    if not missing:
        print("  All voice models already present.")
        return

    print_catalog(assets)

    if not auto_yes:
        if not prompt_yes_no("Download all missing voice models now?"):
            print("")
            print("  Voice models are required for Lisa ASR/TTS.")
            print("  Re-run: ./scripts/install-voice-assets.sh")
            sys.exit(1)

    total = len(missing)
    for idx, m in enumerate(missing, 1):
        print("")
        print(f"  [{idx}/{total}] {m.name}")
        print(f"        Repo:  {m.repo_id}")
        print(f"        Size:  {m.size_label}")
        print(f"        Role:  {m.role}")
        if not auto_yes:
            if not prompt_yes_no("        Download this model?"):
                print("  Skipped — cannot continue without all models.")
                sys.exit(1)
        try:
            m.download(assets)
            print(f"  ✓ {m.name} ready")
        except Exception as exc:
            print(f"  ✗ Failed: {exc}", file=sys.stderr)
            if "401" in str(exc) or "403" in str(exc):
                print(
                    "  Hint: some models need Hugging Face access — run: huggingface-cli login",
                    file=sys.stderr,
                )
            sys.exit(1)

    print("")
    print("  All voice models downloaded.")


def validate_or_exit(assets: Path) -> None:
    missing = [m for m in catalog(assets) if not m.present(assets)]
    if missing:
        names = ", ".join(m.name for m in missing)
        print(f"ERROR: missing voice models: {names}", file=sys.stderr)
        sys.exit(1)


def write_manifest(assets: Path) -> None:
    import json

    manifest = {
        "root": str(assets),
        "models": {
            "asr": {
                "id": ASR_REPO,
                "path": str(_asr_hub(assets)),
                "required": True,
            },
            "tts": {
                "id": XTTS_REPO,
                "path": str(_xtts_dir(assets)),
                "required": True,
            },
        },
        "paths": {},
    }
    for name in ("hf_cache", "xtts_tts_data", "xtts_hf_cache"):
        p = assets / name
        total = sum(f.stat().st_size for f in p.rglob("*") if f.is_file()) if p.is_dir() else 0
        manifest["paths"][name] = {
            "path": str(p),
            "size_bytes": total,
            "required": name != "xtts_hf_cache",
        }
    (assets / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")


def main() -> None:
    parser = argparse.ArgumentParser(description="Download Lisa voice models (ASR + TTS)")
    parser.add_argument("--assets", help="Assets directory (default: ./assets)")
    parser.add_argument("--yes", action="store_true", help="Download all missing without prompts")
    parser.add_argument("--non-interactive", action="store_true", help="Fail if models missing")
    parser.add_argument("--list", action="store_true", help="List model status only")
    parser.add_argument("--validate-only", action="store_true", help="Exit 1 if any model missing")
    args = parser.parse_args()

    assets = _assets_root(args.assets)
    assets.mkdir(parents=True, exist_ok=True)
    (assets / "hf_cache" / "hub").mkdir(parents=True, exist_ok=True)
    (assets / "xtts_tts_data").mkdir(parents=True, exist_ok=True)

    if args.list:
        print_catalog(assets)
        return

    if args.validate_only:
        validate_or_exit(assets)
        write_manifest(assets)
        return

    missing = [m for m in catalog(assets) if not m.present(assets)]
    if missing:
        if args.non_interactive and not args.yes:
            print_catalog(assets)
            print("ERROR: models missing (use --yes to download in non-interactive mode)", file=sys.stderr)
            sys.exit(1)
        run_downloads(assets, auto_yes=args.yes, non_interactive=args.non_interactive)

    validate_or_exit(assets)
    write_manifest(assets)
    print("")
    manifest = json.loads((assets / "manifest.json").read_text())
    for name, meta in manifest["paths"].items():
        print(f"  ok   {name}: {meta['size_bytes'] / (1024**3):.2f} GiB")


if __name__ == "__main__":
    main()

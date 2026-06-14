#!/usr/bin/env python3
"""Direct HTTP downloader for Hugging Face model files (no huggingface_hub / Xet).

Large files on coqui/XTTS-v2 and nvidia/nemotron-3.5-asr-streaming-0.6b are served
through Xet/LFS. huggingface_hub + hf-xet hang after the progress bar reaches 100%
(silent reconstruction phase). This module streams files straight from the public
`resolve` endpoint with resume support and our own stderr progress, so the install
never depends on Xet.
"""

from __future__ import annotations

import os
import sys
import time
from pathlib import Path

import httpx

HF_ENDPOINT = os.environ.get("HF_ENDPOINT", "https://huggingface.co").rstrip("/")
_CHUNK = 8 * 1024 * 1024  # 8 MiB read chunks
_PROGRESS_EVERY = 50 * 1024 * 1024  # log roughly every 50 MiB
_CONNECT_TIMEOUT = 30.0
_READ_TIMEOUT = 120.0


def _auth_headers() -> dict[str, str]:
    token = (
        os.environ.get("HF_TOKEN")
        or os.environ.get("HUGGINGFACE_HUB_TOKEN")
        or os.environ.get("HUGGINGFACE_ACCESS_TOKEN")
        or ""
    ).strip()
    return {"Authorization": f"Bearer {token}"} if token else {}


def resolve_url(repo_id: str, filename: str, revision: str = "main") -> str:
    return f"{HF_ENDPOINT}/{repo_id}/resolve/{revision}/{filename}"


def fetch_repo_sha(repo_id: str, revision: str = "main") -> str:
    """Return the commit sha for a model revision (for the HF cache layout)."""
    url = f"{HF_ENDPOINT}/api/models/{repo_id}/revision/{revision}"
    with httpx.Client(timeout=_CONNECT_TIMEOUT, follow_redirects=True) as client:
        resp = client.get(url, headers=_auth_headers())
        resp.raise_for_status()
        sha = resp.json().get("sha")
    if not sha:
        raise RuntimeError(f"Could not resolve commit sha for {repo_id}@{revision}")
    return sha


def list_repo_files(repo_id: str, revision: str = "main") -> list[dict]:
    """Return file entries (name + size) for a repo tree, skipping directories."""
    url = f"{HF_ENDPOINT}/api/models/{repo_id}/tree/{revision}"
    with httpx.Client(timeout=_CONNECT_TIMEOUT, follow_redirects=True) as client:
        resp = client.get(url, headers=_auth_headers())
        resp.raise_for_status()
        tree = resp.json()
    files = []
    for entry in tree:
        if entry.get("type") != "file":
            continue
        size = entry.get("size")
        lfs = entry.get("lfs") or {}
        if lfs.get("size"):
            size = lfs["size"]
        files.append({"path": entry["path"], "size": size})
    return files


def _expected_size(repo_id: str, filename: str, revision: str) -> int | None:
    try:
        for entry in list_repo_files(repo_id, revision):
            if entry["path"] == filename:
                return entry["size"]
    except Exception:
        return None
    return None


def download_file(
    url: str,
    dest: Path,
    *,
    expected_size: int | None = None,
    label: str | None = None,
) -> Path:
    """Stream a URL to dest with resume, per-chunk timeout and stderr progress."""
    label = label or dest.name
    dest.parent.mkdir(parents=True, exist_ok=True)
    partial = dest.with_suffix(dest.suffix + ".partial")

    if dest.exists() and not dest.is_symlink():
        if expected_size is None or dest.stat().st_size == expected_size:
            mb = dest.stat().st_size / (1024 * 1024)
            print(f"    {label} ✓ ({mb:.0f} MB, already present)", file=sys.stderr, flush=True)
            return dest
        dest.unlink()
    elif dest.is_symlink():
        dest.unlink()

    resume_from = partial.stat().st_size if partial.exists() else 0
    headers = _auth_headers()
    if resume_from:
        headers["Range"] = f"bytes={resume_from}-"

    timeout = httpx.Timeout(_READ_TIMEOUT, connect=_CONNECT_TIMEOUT)
    mode = "ab" if resume_from else "wb"
    with httpx.Client(timeout=timeout, follow_redirects=True) as client:
        with client.stream("GET", url, headers=headers) as resp:
            if resume_from and resp.status_code == 200:
                # Server ignored Range; restart from scratch.
                resume_from = 0
                mode = "wb"
            elif resume_from and resp.status_code == 416:
                # Already have the whole file in .partial.
                resp.close()
                partial.replace(dest)
                resume_from = dest.stat().st_size
            resp.raise_for_status()

            total = expected_size
            clen = resp.headers.get("Content-Length")
            if total is None and clen is not None:
                total = int(clen) + resume_from

            downloaded = resume_from
            since_log = 0
            start = time.monotonic()
            if not dest.exists() or dest.stat().st_size != (expected_size or -1):
                with open(partial, mode) as fh:
                    for chunk in resp.iter_bytes(_CHUNK):
                        fh.write(chunk)
                        downloaded += len(chunk)
                        since_log += len(chunk)
                        if since_log >= _PROGRESS_EVERY:
                            since_log = 0
                            _log_progress(label, downloaded, total, start)

    if partial.exists():
        partial.replace(dest)

    actual = dest.stat().st_size
    if expected_size is not None and actual != expected_size:
        raise RuntimeError(
            f"{label}: size mismatch (got {actual} bytes, expected {expected_size})"
        )
    mb = actual / (1024 * 1024)
    print(f"    {label} ✓ ({mb:.0f} MB)", file=sys.stderr, flush=True)
    return dest


def _log_progress(label: str, downloaded: int, total: int | None, start: float) -> None:
    elapsed = max(time.monotonic() - start, 1e-6)
    speed = downloaded / elapsed / (1024 * 1024)
    done_mb = downloaded / (1024 * 1024)
    if total:
        pct = downloaded / total * 100
        total_mb = total / (1024 * 1024)
        print(
            f"      {label}: {done_mb:.0f}/{total_mb:.0f} MB ({pct:.0f}%, {speed:.1f} MB/s)",
            file=sys.stderr,
            flush=True,
        )
    else:
        print(
            f"      {label}: {done_mb:.0f} MB ({speed:.1f} MB/s)",
            file=sys.stderr,
            flush=True,
        )


def download_with_retries(
    repo_id: str,
    filename: str,
    dest: Path,
    *,
    revision: str = "main",
    expected_size: int | None = None,
    label: str | None = None,
    attempts: int = 4,
) -> Path:
    if expected_size is None:
        expected_size = _expected_size(repo_id, filename, revision)
    url = resolve_url(repo_id, filename, revision)
    last: Exception | None = None
    for attempt in range(1, attempts + 1):
        try:
            return download_file(url, dest, expected_size=expected_size, label=label)
        except (httpx.HTTPError, RuntimeError) as exc:
            msg = str(exc)
            if "401" in msg or "403" in msg:
                raise
            last = exc
            if attempt < attempts:
                print(
                    f"  … {label or filename} interrupted "
                    f"({msg.splitlines()[0][:80]}); resuming, retry {attempt + 1}/{attempts}…",
                    file=sys.stderr,
                    flush=True,
                )
                time.sleep(min(2 * attempt, 8))
    raise RuntimeError(f"Failed to download {filename} after {attempts} attempts: {last}")


def write_hf_snapshot(
    repo_id: str,
    hub_dir: Path,
    filenames: list[str],
    *,
    revision: str = "main",
    expected_sizes: dict[str, int] | None = None,
) -> Path:
    """Download files into the standard HF cache layout under hub_dir.

    Produces: hub_dir/refs/<revision> and hub_dir/snapshots/<sha>/<file>, with blobs
    stored under hub_dir/blobs and hard-linked into the snapshot so NeMo's
    from_pretrained() resolves the model from cache.
    """
    sha = fetch_repo_sha(repo_id, revision)
    snapshot = hub_dir / "snapshots" / sha
    blobs = hub_dir / "blobs"
    refs = hub_dir / "refs"
    snapshot.mkdir(parents=True, exist_ok=True)
    blobs.mkdir(parents=True, exist_ok=True)
    refs.mkdir(parents=True, exist_ok=True)
    (refs / revision).write_text(sha)

    expected_sizes = expected_sizes or {}
    for name in filenames:
        target = snapshot / name
        if target.exists() and not target.is_symlink():
            exp = expected_sizes.get(name)
            if exp is None or target.stat().st_size == exp:
                mb = target.stat().st_size / (1024 * 1024)
                print(f"    {name} ✓ ({mb:.0f} MB, already present)", file=sys.stderr, flush=True)
                continue
        blob = blobs / name.replace("/", "_")
        download_with_retries(
            repo_id,
            name,
            blob,
            revision=revision,
            expected_size=expected_sizes.get(name),
            label=name,
        )
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.exists() or target.is_symlink():
            target.unlink()
        try:
            os.link(blob, target)
        except OSError:
            import shutil

            shutil.copy2(blob, target)
    return snapshot

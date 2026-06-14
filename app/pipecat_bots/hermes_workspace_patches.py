"""Hermes Voice patches applied to the optional Hermes Workspace checkout."""

from __future__ import annotations

import subprocess
from pathlib import Path

_BUNDLE_ROOT = Path(__file__).resolve().parents[2]
_BUNDLE_PATCHES = _BUNDLE_ROOT / "scripts" / "patches"
_SANITIZE_FILE = "gemma-display-sanitize.ts"
_SANITIZE_MARKER = "sanitizeGemmaDisplayText"
_HERMES_VOICE_HOOK = "use-hermes-voice-bridge.ts"
_LISA_VOICE_HOOK = "use-lisa-voice-bridge.ts"  # legacy alias file
_LISA_BOOTSTRAP_HOOK = "use-lisa-bootstrap-model.ts"
_LISA_BOOTSTRAP_API = "lisa-bootstrap-api.ts"
_LISA_BOOTSTRAP_MARKER = "useLisaBootstrapModel"
_VOICE_INSTALL = _BUNDLE_ROOT / "scripts" / "integrate-workspace-voice.sh"


def _workspace_root() -> Path:
    return Path(__file__).resolve().parents[2]


def _copy_patch_file(workspace_dir: Path, filename: str, dest_rel: str) -> bool:
    src = _BUNDLE_PATCHES / filename
    dest = workspace_dir / dest_rel
    if not src.is_file():
        raise RuntimeError(f"Missing Hermes patch file: {src}")
    dest.parent.mkdir(parents=True, exist_ok=True)
    payload = src.read_text(encoding="utf-8")
    if dest.is_file() and dest.read_text(encoding="utf-8") == payload:
        return False
    dest.write_text(payload, encoding="utf-8")
    return True


def _copy_sanitize_lib(workspace_dir: Path) -> bool:
    return _copy_patch_file(workspace_dir, _SANITIZE_FILE, f"src/lib/{_SANITIZE_FILE}")


def _copy_hermes_voice_hook(workspace_dir: Path) -> bool:
    changed = _copy_patch_file(
        workspace_dir,
        _HERMES_VOICE_HOOK,
        f"src/hooks/{_HERMES_VOICE_HOOK}",
    )
    # Keep legacy filename as thin re-export for one release
    legacy = _BUNDLE_PATCHES / _LISA_VOICE_HOOK
    if legacy.is_file():
        legacy_payload = (
            "// Legacy re-export — use use-hermes-voice-bridge.ts\n"
            "export * from './use-hermes-voice-bridge'\n"
        )
        dest_legacy = workspace_dir / f"src/hooks/{_LISA_VOICE_HOOK}"
        if not dest_legacy.is_file() or dest_legacy.read_text(encoding="utf-8") != legacy_payload:
            dest_legacy.write_text(legacy_payload, encoding="utf-8")
            changed = True
    return changed


def _copy_lisa_voice_hook(workspace_dir: Path) -> bool:
    return _copy_hermes_voice_hook(workspace_dir)


def _patch_utils_text_from_message(utils_path: Path) -> bool:
    if not utils_path.is_file():
        return False
    text = utils_path.read_text(encoding="utf-8")
    if _SANITIZE_MARKER in text:
        return False
    import_line = f"import {{ {_SANITIZE_MARKER} }} from '../../lib/{_SANITIZE_FILE.replace('.ts', '')}'\n"
    anchor = "import { stripWorkspaceDirective } from '../../lib/workspace-message-scope'\n"
    if anchor not in text:
        raise RuntimeError(f"hermes-workspace utils.ts layout changed; update Hermes patch: {utils_path}")
    text = text.replace(anchor, import_line + anchor, 1)
    old = """  // Clean assistant messages (strip reply tags and channel prefixes)
  const cleaned = raw.replace(/\\[\\[reply_to(?:_current|:\\d+)\\]\\]/g, '').trim()
  return stripChannelPrefix(cleaned)
"""
    new = """  // Clean assistant messages (strip reply tags, channel prefixes, Gemma thought blocks)
  const cleaned = raw.replace(/\\[\\[reply_to(?:_current|:\\d+)\\]\\]/g, '').trim()
  return sanitizeGemmaDisplayText(stripChannelPrefix(cleaned))
"""
    if old not in text:
        raise RuntimeError(f"hermes-workspace utils.ts assistant cleanup changed: {utils_path}")
    utils_path.write_text(text.replace(old, new, 1), encoding="utf-8")
    return True


def _patch_chat_store(chat_store_path: Path) -> bool:
    if not chat_store_path.is_file():
        return False
    text = chat_store_path.read_text(encoding="utf-8")
    if _SANITIZE_MARKER in text:
        return False
    type_anchor = "} from '../screens/chat/types'\n"
    if type_anchor not in text:
        raise RuntimeError(f"hermes-workspace chat-store.ts layout changed: {chat_store_path}")
    text = text.replace(
        type_anchor,
        "} from '../screens/chat/types'\n"
        f"import {{ {_SANITIZE_MARKER} }} from '../lib/{_SANITIZE_FILE.replace('.ts', '')}'\n",
        1,
    )
    old = """function stripInternalTags(text: string): string {
  // Split on code blocks to avoid stripping inside them
  const parts = text.split(/(```[\\s\\S]*?```)/g)
  return parts
    .map((part, i) => {
      if (i % 2 === 1) return part // inside code block — leave untouched
      return part
        .replace(/<thinking>[\\s\\S]*?<\\/thinking>/gi, '')
        .replace(/<antThinking>[\\s\\S]*?<\\/antThinking>/gi, '')
        .replace(/<thought>[\\s\\S]*?<\\/thought>/gi, '')
        .replace(/<parameter name="newText">[\\s\\S]*?<\\/antml:parameter>/gi, '')
        .replace(/<relevant_memories>[\\s\\S]*?<\\/relevant_memories>/gi, '')
        .trim()
    })
    .join('')
}
"""
    new = """function stripInternalTags(text: string): string {
  return sanitizeGemmaDisplayText(text)
    .replace(/<thinking>[\\s\\S]*?<\\/thinking>/gi, '')
    .replace(/<antThinking>[\\s\\S]*?<\\/antThinking>/gi, '')
    .replace(/<thought>[\\s\\S]*?<\\/thought>/gi, '')
    .replace(/<parameter name="newText">[\\s\\S]*?<\\/antml:parameter>/gi, '')
    .replace(/<relevant_memories>[\\s\\S]*?<\\/relevant_memories>/gi, '')
}
"""
    if old not in text:
        # Legacy Lisa patch (inline regex in stripInternalTags) — upgrade path
        legacy_marker = "/<\\|channel>thought[\\s\\S]*?(?:<\\|channel\\|>|<channel\\|>|<\\/channel>)/gi"
        if legacy_marker in text and f"import {{ {_SANITIZE_MARKER} }}" not in text:
            raise RuntimeError(
                f"hermes-workspace chat-store.ts has legacy patch; manual merge needed: {chat_store_path}"
            )
        raise RuntimeError(f"hermes-workspace chat-store.ts layout changed: {chat_store_path}")
    chat_store_path.write_text(text.replace(old, new, 1), encoding="utf-8")
    return True


def apply_gemma_channel_patch(chat_store_path: Path) -> bool:
    """Backward-compatible alias for chat-store patch only."""
    return _patch_chat_store(chat_store_path)


def _patch_sessions_default_model(sessions_path: Path) -> bool:
    if not sessions_path.is_file():
        return False
    text = sessions_path.read_text(encoding="utf-8")
    marker = "LISA_BOOTSTRAP_MODEL"
    if marker in text:
        return False
    old = "          const model = requestedModel || undefined\n"
    new = (
        "          const model =\n"
        "            requestedModel ||\n"
        "            (process.env.LISA_BOOTSTRAP_MODEL?.trim() || undefined)\n"
    )
    if old not in text:
        raise RuntimeError(f"hermes-workspace sessions.ts layout changed: {sessions_path}")
    sessions_path.write_text(text.replace(old, new, 1), encoding="utf-8")
    return True


def _copy_bootstrap_patches(workspace_dir: Path) -> list[str]:
    actions: list[str] = []
    if _copy_patch_file(workspace_dir, _LISA_BOOTSTRAP_HOOK, f"src/hooks/{_LISA_BOOTSTRAP_HOOK}"):
        actions.append(f"installed src/hooks/{_LISA_BOOTSTRAP_HOOK}")
    if _copy_patch_file(
        workspace_dir,
        _LISA_BOOTSTRAP_API,
        "src/routes/api/lisa-bootstrap.ts",
    ):
        actions.append("installed src/routes/api/lisa-bootstrap.ts")
    return actions


def _patch_index_redirect_main(index_path: Path) -> bool:
    if not index_path.is_file():
        return False
    text = index_path.read_text(encoding="utf-8")
    if "to: '/chat/main'" in text:
        return False
    old = "      to: '/chat' as string,"
    new = "      to: '/chat/main' as string,"
    if old not in text:
        raise RuntimeError(f"hermes-workspace index route layout changed: {index_path}")
    index_path.write_text(text.replace(old, new, 1), encoding="utf-8")
    return True


def _patch_chat_screen_bootstrap(chat_screen_path: Path) -> bool:
    if not chat_screen_path.is_file():
        return False
    text = chat_screen_path.read_text(encoding="utf-8")
    if _LISA_BOOTSTRAP_MARKER in text:
        return False
    import_anchor = "import { useNavigate } from '@tanstack/react-router'\n"
    hook_import = (
        "import { useNavigate } from '@tanstack/react-router'\n"
        f"import {{ {_LISA_BOOTSTRAP_MARKER} }} from '@/hooks/{_LISA_BOOTSTRAP_HOOK.replace('.ts', '')}'\n"
    )
    if import_anchor not in text:
        raise RuntimeError(f"hermes-workspace chat-screen imports changed: {chat_screen_path}")
    text = text.replace(import_anchor, hook_import, 1)
    hook_call = f"  {_LISA_BOOTSTRAP_MARKER}(resolvedSessionKey)\n"
    anchor = "  sessionKeyForWaiting.current = resolvedSessionKey\n"
    if anchor not in text:
        raise RuntimeError(f"hermes-workspace chat-screen session key hook changed: {chat_screen_path}")
    chat_screen_path.write_text(text.replace(anchor, anchor + hook_call, 1), encoding="utf-8")
    return True


def _install_voice_workspace_hook(workspace_dir: Path) -> list[str]:
    """Copy-based voice hook install (packages/hermes-voice-workspace)."""
    if not _VOICE_INSTALL.is_file():
        raise RuntimeError(f"Missing voice install script: {_VOICE_INSTALL}")
    result = subprocess.run(
        ["bash", str(_VOICE_INSTALL), str(workspace_dir)],
        capture_output=True,
        text=True,
        check=False,
    )
    combined = (result.stdout or "") + (result.stderr or "")
    if result.returncode != 0:
        raise RuntimeError(f"install-workspace-voice.sh failed: {combined.strip()}")
    actions: list[str] = []
    for line in combined.splitlines():
        line = line.strip()
        if line.startswith("+ "):
            actions.append(line[2:])
    if not actions and "already installed" in combined.lower():
        return []
    if not actions:
        actions.append("verified Hermes Voice workspace hook")
    return actions


def apply_hermes_workspace_patches(
    workspace_dir: Path,
    *,
    include_voice_hook: bool = True,
) -> list[str]:
    """Apply Lisa-for-Hermes voice hook + Gemma display patches. Returns human-readable actions."""
    root = Path(workspace_dir)
    actions: list[str] = []
    if _copy_sanitize_lib(root):
        actions.append(f"installed src/lib/{_SANITIZE_FILE}")
    if _patch_utils_text_from_message(root / "src" / "screens" / "chat" / "utils.ts"):
        actions.append("patched src/screens/chat/utils.ts (textFromMessage display path)")
    chat_store = root / "src" / "stores" / "chat-store.ts"
    if _patch_chat_store(chat_store):
        actions.append("patched src/stores/chat-store.ts (streaming strip path)")
    actions.extend(_copy_bootstrap_patches(root))
    if _patch_sessions_default_model(root / "src" / "routes" / "api" / "sessions.ts"):
        actions.append("patched src/routes/api/sessions.ts (Lisa default model on create)")
    if _patch_index_redirect_main(root / "src" / "routes" / "index.tsx"):
        actions.append("patched src/routes/index.tsx (redirect to /chat/main)")
    if _patch_chat_screen_bootstrap(root / "src" / "screens" / "chat" / "chat-screen.tsx"):
        actions.append("patched src/screens/chat/chat-screen.tsx (Lisa bootstrap model)")
    if include_voice_hook:
        actions.extend(_install_voice_workspace_hook(root))
    return actions


def apply_lisa_workspace_patches(workspace_dir: Path) -> list[str]:
    """Deprecated alias."""
    return apply_hermes_workspace_patches(workspace_dir)

"""Hermes Workspace Lisa patches."""

from __future__ import annotations

import pytest

from pipecat_bots.hermes_workspace_patches import apply_hermes_workspace_patches


def test_apply_lisa_workspace_patches_fresh_tree(tmp_path):
    root = tmp_path / "hermes-workspace"
    (root / "src" / "routes").mkdir(parents=True)
    (root / "package.json").write_text('{"name":"hermes-workspace"}', encoding="utf-8")
    (root / "src" / "screens" / "chat" / "components").mkdir(parents=True)
    (root / "src" / "screens" / "chat" / "components" / "chat-composer.tsx").write_text(
        "// stub\n",
        encoding="utf-8",
    )
    (root / "src" / "routes" / "index.tsx").write_text(
        """import { createFileRoute, redirect } from '@tanstack/react-router'
export const Route = createFileRoute('/')({
  beforeLoad: () => {
    throw redirect({
      to: '/chat' as string,
      replace: true,
    })
  },
})
""",
        encoding="utf-8",
    )
    (root / "src" / "screens" / "chat" / "chat-screen.tsx").write_text(
        """import { useNavigate } from '@tanstack/react-router'
export function ChatScreen() {
  const resolvedSessionKey = 'main'
  sessionKeyForWaiting.current = resolvedSessionKey
  return null
}
""",
        encoding="utf-8",
    )
    (root / "src" / "screens" / "chat" / "utils.ts").write_text(
        """import { stripWorkspaceDirective } from '../../lib/workspace-message-scope'

export function textFromMessage(msg: { role: string }) {
  const raw = 'hello'
  if (msg.role === 'user') {
    return raw
  }
  // Clean assistant messages (strip reply tags and channel prefixes)
  const cleaned = raw.replace(/\\[\\[reply_to(?:_current|:\\d+)\\]\\]/g, '').trim()
  return stripChannelPrefix(cleaned)
}
""",
        encoding="utf-8",
    )
    (root / "src" / "stores").mkdir(parents=True)
    (root / "src" / "stores" / "chat-store.ts").write_text(
        """import type { ChatMessage } from '../screens/chat/types'

function stripInternalTags(text: string): string {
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
""",
        encoding="utf-8",
    )
    actions = apply_hermes_workspace_patches(root, include_voice_hook=False)
    assert len(actions) >= 3
    assert (root / "src" / "hooks" / "use-lisa-bootstrap-model.ts").is_file()
    assert "sanitizeGemmaDisplayText" in (root / "src" / "screens" / "chat" / "utils.ts").read_text(
        encoding="utf-8"
    )
    assert apply_hermes_workspace_patches(root, include_voice_hook=False) == []


def test_apply_lisa_workspace_patches_missing_layout(tmp_path):
    root = tmp_path / "hermes-workspace"
    (root / "src" / "screens" / "chat").mkdir(parents=True)
    (root / "src" / "screens" / "chat" / "utils.ts").write_text("// changed\n", encoding="utf-8")
    with pytest.raises(RuntimeError):
        apply_hermes_workspace_patches(root, include_voice_hook=False)

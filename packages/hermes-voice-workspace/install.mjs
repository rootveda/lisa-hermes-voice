#!/usr/bin/env node
/**
 * Idempotent Lisa-for-Hermes Workspace installer (copy-based, no patch(1)).
 *
 * Usage: node install.mjs <workspace-root>
 */
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const PKG_ROOT = path.resolve(__dirname)

const BANNER = `
    ██╗     ██╗███████╗ █████╗     ███████╗ ██████╗ ██████╗     ██╗  ██╗███████╗██████╗ ███╗   ███╗███████╗███████╗
    ██║     ██║██╔════╝██╔══██╗    ██╔════╝██╔═══██╗██╔══██╗    ██║  ██║██╔════╝██╔══██╗████╗ ████║██╔════╝██╔════╝
    ██║     ██║███████╗███████║    █████╗  ██║   ██║██████╔╝    ███████║█████╗  ██████╔╝██╔████╔██║█████╗  ███████╗
    ██║     ██║╚════██║██╔══██║    ██╔══╝  ██║   ██║██╔══██╗    ██╔══██║██╔══╝  ██╔══██╗██║╚██╔╝██║██╔══╝  ╚════██║
    ███████╗██║███████║██║  ██║    ██║     ╚██████╔╝██║  ██║    ██║  ██║███████╗██║  ██║██║ ╚═╝ ██║███████╗███████║
    ╚══════╝╚═╝╚══════╝╚═╝  ╚═╝    ╚═╝      ╚═════╝ ╚═╝  ╚═╝    ╚═╝  ╚═╝╚══════╝╚═╝  ╚═╝╚═╝     ╚═╝╚══════╝╚══════╝

              Lisa for Hermes  ·  GPU voice hook  ·  ABHAY
`

const LEGACY_REEXPORT = `// Legacy re-export — use use-hermes-voice-bridge.ts
export * from './use-hermes-voice-bridge'
`

function read(file) {
  return fs.readFileSync(file, 'utf8')
}

function writeIfChanged(file, content) {
  const dir = path.dirname(file)
  fs.mkdirSync(dir, { recursive: true })
  if (fs.existsSync(file) && read(file) === content) return false
  fs.writeFileSync(file, content, 'utf8')
  return true
}

function insertOnce(content, marker, insertion) {
  if (content.includes(marker)) return content
  throw new Error(`install anchor missing: ${marker.slice(0, 80)}`)
}

function ensureAfterLine(content, anchorLine, newLine) {
  if (content.includes(newLine.trim())) return content
  const idx = content.indexOf(anchorLine)
  if (idx === -1) throw new Error(`anchor not found: ${anchorLine}`)
  const at = idx + anchorLine.length
  return content.slice(0, at) + '\n' + newLine + content.slice(at)
}

function ensureBlockAfter(content, anchor, block) {
  const trimmed = block.trim()
  if (content.includes(trimmed.split('\n')[0])) return content
  const idx = content.indexOf(anchor)
  if (idx === -1) throw new Error(`block anchor not found: ${anchor.slice(0, 60)}`)
  const at = idx + anchor.length
  return content.slice(0, at) + '\n' + block + content.slice(at)
}

function patchComposer(content) {
  const hasMobileLisa = content.includes('Hermes Voice (full duplex via voice bridge)')
  const hasDesktopLisa =
    /<ContextBar compact sessionId=\{sessionKey\}[\s\S]{0,500}handleVoiceToggle/.test(
      content,
    )
  if (content.includes('useHermesVoiceBridge') && hasMobileLisa && hasDesktopLisa) {
    return upgradeComposer(content)
  }

  let next = content
  next = ensureAfterLine(
    next,
    "import { cn } from '@/lib/utils'",
    "import { useHermesVoiceBridge } from '@/hooks/use-hermes-voice-bridge'",
  )

  const propsBlock = `  friendlyId?: string
  onHermesVoiceUserTranscript?: (text: string) => void
  /** Create a server session before voice on /chat/new (returns keys for the bridge). */
  onPrepareHermesVoice?: () => Promise<{
    sessionKey: string
    friendlyId: string
  } | null>
  /** @deprecated use onHermesVoiceUserTranscript */
  onLisaVoiceUserTranscript?: (text: string) => void
  /** @deprecated use onPrepareHermesVoice */
  onPrepareLisaVoice?: () => Promise<{
    sessionKey: string
    friendlyId: string
  } | null>`

  if (!next.includes('onHermesVoiceUserTranscript')) {
    next = ensureAfterLine(next, '  sessionKey?: string', propsBlock)
  }

  const destructureBlock = `  friendlyId,
  onHermesVoiceUserTranscript,
  onPrepareHermesVoice,
  onLisaVoiceUserTranscript,
  onPrepareLisaVoice,`

  if (!next.includes('onPrepareHermesVoice,')) {
    next = ensureAfterLine(next, '  sessionKey,', destructureBlock)
  }

  const voiceBlock = `
  const onVoiceUserTranscript =
    onHermesVoiceUserTranscript ?? onLisaVoiceUserTranscript
  const onPrepareVoice = onPrepareHermesVoice ?? onPrepareLisaVoice

  const [voiceEnabled, setVoiceEnabled] = useState(false)
  const voiceToggleBusyRef = useRef(false)
  const hermesVoice = useHermesVoiceBridge({
    sessionKey: sessionKey?.trim() || 'main',
    friendlyId: friendlyId?.trim() || sessionKey?.trim() || 'main',
    model: voiceModel || undefined,
    enabled: voiceEnabled,
    onUserTranscriptFinal: onVoiceUserTranscript,
    onError: useCallback(
      (message: string) => {
        toast(message || 'Voice failed', { type: 'error' })
        setVoiceEnabled(false)
      },
      [],
    ),
  })

  const handleVoiceToggle = useCallback(() => {
    if (voiceEnabled || hermesVoice.isActive) {
      setVoiceEnabled(false)
      voiceToggleBusyRef.current = false
      hermesVoice.stop()
      return
    }
    if (voiceToggleBusyRef.current) return
    voiceToggleBusyRef.current = true
    void (async () => {
      try {
        if (!onPrepareVoice) {
          toast('Voice is not available in this view', { type: 'error' })
          return
        }
        const prepared = await onPrepareVoice()
        if (!prepared?.sessionKey?.trim()) {
          toast('Send a message first, then start Lisa voice in this chat', {
            type: 'info',
          })
          return
        }
        const override = {
          sessionKey: prepared.sessionKey.trim(),
          friendlyId: (prepared.friendlyId || prepared.sessionKey).trim(),
          model: voiceModel || undefined,
        }
        setVoiceEnabled(true)
        hermesVoice.start(override)
      } finally {
        voiceToggleBusyRef.current = false
      }
    })()
  }, [hermesVoice, voiceEnabled, onPrepareVoice, voiceModel])

  const voiceSessionKeyRef = useRef<string | undefined>(sessionKey)
  useEffect(() => {
    const prev = voiceSessionKeyRef.current
    voiceSessionKeyRef.current = sessionKey
    if (prev === undefined || prev === sessionKey) return
    if (!voiceEnabled && !hermesVoice.isActive) return
    setVoiceEnabled(false)
    voiceToggleBusyRef.current = false
    hermesVoice.stop()
  }, [sessionKey, voiceEnabled, hermesVoice])
`

  next = ensureBlockAfter(next, '  // Voice recorder (long-press = voice note)', voiceBlock)

  if (!next.includes('const voiceModel = (')) {
    next = ensureBlockAfter(
      next,
      "    persistedSessionModel || currentModel || configuredModel || '⚕ Hermes Agent'",
      `
  const voiceModel = (
    persistedSessionModel ||
    currentModel ||
    configuredModel ||
    ''
  ).trim()`,
    )
  }

  const mobileButton = `
              {/* Hermes Voice (full duplex via voice bridge) */}
              <button
                type="button"
                onClick={handleVoiceToggle}
                disabled={!onPrepareVoice}
                title={
                  hermesVoice.error
                    ? hermesVoice.error
                    : voiceEnabled
                      ? \`Lisa: \${hermesVoice.state}\`
                      : 'Lisa (ASR + Hermes + TTS)'
                }
                aria-pressed={voiceEnabled}
                aria-label={voiceEnabled ? 'Stop Lisa' : 'Start Lisa'}
                className={cn(
                  'shrink-0 h-8 px-2.5 rounded-full text-xs font-semibold transition-all duration-150',
                  voiceEnabled
                    ? 'bg-emerald-600 text-white animate-pulse'
                    : 'bg-neutral-100 text-neutral-700 dark:bg-white/10 dark:text-neutral-200',
                  !onPrepareVoice && 'opacity-40 cursor-not-allowed',
                )}
              >
                Lisa
              </button>
`

  if (!next.includes('Hermes Voice (full duplex')) {
    next = ensureBlockAfter(
      next,
      '                className="min-h-[36px] max-h-[120px] flex-1 text-base leading-snug"\n              />',
      mobileButton,
    )
    next = next.replace(
      ') : voiceInput.isSupported || voiceRecorder.isSupported ? (',
      ') : !voiceEnabled &&\n                  (voiceInput.isSupported || voiceRecorder.isSupported) ? (',
    )
  }

  const desktopButton = mobileButton.replace(
    'bg-neutral-100 text-neutral-700 dark:bg-white/10 dark:text-neutral-200',
    'bg-primary-100/70 text-primary-600 dark:bg-white/10 dark:text-neutral-200',
  ).replace(
    '{/* Hermes Voice (full duplex via voice bridge) */}',
    '{/* Hermes Voice (full duplex via voice bridge) — desktop */}',
  )

  if (!hasDesktopLisa && !/<ContextBar compact sessionId=\{sessionKey\}[\s\S]{0,500}handleVoiceToggle/.test(next)) {
    next = ensureBlockAfter(
      next,
      '                <ContextBar compact sessionId={sessionKey} />',
      desktopButton,
    )
    if (next.includes('                {voiceInput.isSupported || voiceRecorder.isSupported ? (')) {
      next = next.replace(
        '                {voiceInput.isSupported || voiceRecorder.isSupported ? (',
        '                {!voiceEnabled &&\n                (voiceInput.isSupported || voiceRecorder.isSupported) ? (',
      )
    }
  }

  return { content: next, changed: true }
}

/** Idempotent fixes for composer installs that predate desktop Lisa / disabled-state fix. */
function upgradeComposer(content) {
  let next = content
  let changed = false

  next = next.replaceAll(
    'disabled={disabled || !onPrepareVoice}',
    'disabled={!onPrepareVoice}',
  )
  next = next.replaceAll(
    '(disabled || !onPrepareVoice) && \'opacity-40 cursor-not-allowed\'',
    '!onPrepareVoice && \'opacity-40 cursor-not-allowed\'',
  )
  if (next !== content) changed = true

  return { content: next, changed }
}

const SESSION_KEY_BLOCK = `              sessionKey={
                forcedSessionKey ||
                (activeFriendlyId !== 'new' && activeFriendlyId !== 'main'
                  ? activeFriendlyId
                  : undefined) ||
                lastCreatedThreadRef.current?.sessionKey ||
                activeSessionKey ||
                (resolvedSessionKey !== 'main' ? resolvedSessionKey : undefined) ||
                activeCanonicalKey
              }`

function upgradeChatScreen(content) {
  let next = content
  let changed = false

  // prepareHermesVoiceSession references lastCreatedThreadRef — only skip when useRef is declared.
  if (!next.includes('const lastCreatedThreadRef = useRef')) {
    const anchor = `  } | null>(null)
  const [fileExplorerCollapsed`
    const insert = `  } | null>(null)
  const lastCreatedThreadRef = useRef<{
    sessionKey: string
    friendlyId: string
  } | null>(null)
  const [fileExplorerCollapsed`
    if (next.includes(anchor)) {
      next = next.replace(anchor, insert)
      changed = true
    }
  }

  if (
    !next.includes('lastCreatedThreadRef.current = { sessionKey: threadId') &&
    next.includes('const threadId = isPortableMode ? \'main\' : crypto.randomUUID()')
  ) {
    next = next.replace(
      "const threadId = isPortableMode ? 'main' : crypto.randomUUID()\n        const { optimisticMessage }",
      "const threadId = isPortableMode ? 'main' : crypto.randomUUID()\n        lastCreatedThreadRef.current = { sessionKey: threadId, friendlyId: threadId }\n        const { optimisticMessage }",
    )
    changed = true
  }

  const legacySessionKey = `              sessionKey={
                isNewChat
                  ? undefined
                  : forcedSessionKey ||
                    resolvedSessionKey ||
                    activeCanonicalKey ||
                    activeSessionKey
              }`
  if (next.includes(legacySessionKey)) {
    next = next.replace(legacySessionKey, SESSION_KEY_BLOCK)
    changed = true
  }

  return { content: next, changed }
}

function patchChatScreen(content) {
  let next = content
  let changed = false

  if (!content.includes('prepareHermesVoiceSession')) {
  const handler = `
  const handleHermesVoiceUserTranscript = useCallback(
    (_text: string) => {
      // Lisa voice posts turns via /api/send-stream; chat-events owns user lines.
      setWaitingForResponse(true)
    },
    [],
  )
`

    next = ensureBlockAfter(
      next,
      '  }, [activeFriendlyId, isNewChat, streamStop])',
      handler,
    )

    const prepareFn = `
  const prepareHermesVoiceSession = useCallback(async (): Promise<{
    sessionKey: string
    friendlyId: string
  } | null> => {
    const resolveKeys = (
      sessionKey: string | undefined,
    ): { sessionKey: string; friendlyId: string } | null => {
      const sk = sessionKey?.trim()
      if (!sk || sk === 'new') return null
      return {
        sessionKey: sk,
        friendlyId: isPortableMode ? 'main' : activeFriendlyId || sk,
      }
    }

    const routeFriendly =
      activeFriendlyId && activeFriendlyId !== 'new' && activeFriendlyId !== 'main'
        ? activeFriendlyId
        : undefined

    const candidates = [
      forcedSessionKey,
      routeFriendly,
      lastCreatedThreadRef.current?.sessionKey,
      activeSessionKey,
      resolvedSessionKey !== 'main' ? resolvedSessionKey : undefined,
      activeCanonicalKey !== 'main' ? activeCanonicalKey : undefined,
      isPortableMode ? 'main' : undefined,
    ]
    for (const key of candidates) {
      const resolved = resolveKeys(key)
      if (resolved) return resolved
    }

    return null
  }, [
    activeCanonicalKey,
    activeFriendlyId,
    activeSessionKey,
    forcedSessionKey,
    isPortableMode,
    resolvedSessionKey,
  ])
`

    next = ensureBlockAfter(
      next,
      '    [queryClient],\n  )',
      prepareFn,
    )

    if (!next.includes('onPrepareHermesVoice={prepareHermesVoiceSession}')) {
      const anchor = '              wrapperRef={composerRef}'
      const insert = `              friendlyId={activeFriendlyId}
              onHermesVoiceUserTranscript={handleHermesVoiceUserTranscript}
              onPrepareHermesVoice={prepareHermesVoiceSession}
`
      const idx = next.indexOf(anchor)
      if (idx === -1) throw new Error('wrapperRef anchor not found in chat-screen.tsx')
      next = next.slice(0, idx) + insert + next.slice(idx)
    }
    changed = true
  }

  const upgraded = upgradeChatScreen(next)
  next = upgraded.content
  if (upgraded.changed) changed = true

  return { content: next, changed }
}

function main() {
  const workspaceRoot = process.argv[2]
  if (!workspaceRoot) {
    console.error('Usage: node install.mjs <workspace-root>')
    process.exit(1)
  }
  console.log(BANNER)
  const ws = path.resolve(workspaceRoot)
  const actions = []

  const hookSrc = path.join(PKG_ROOT, 'src', 'use-hermes-voice-bridge.ts')
  const hookDest = path.join(ws, 'src/hooks/use-hermes-voice-bridge.ts')
  if (writeIfChanged(hookDest, read(hookSrc))) {
    actions.push('installed src/hooks/use-hermes-voice-bridge.ts')
  }

  const legacyDest = path.join(ws, 'src/hooks/use-lisa-voice-bridge.ts')
  if (writeIfChanged(legacyDest, LEGACY_REEXPORT)) {
    actions.push('installed src/hooks/use-lisa-voice-bridge.ts (legacy re-export)')
  }

  const composerPath = path.join(ws, 'src/screens/chat/components/chat-composer.tsx')
  if (fs.existsSync(composerPath)) {
    let composer = read(composerPath)
    let composerChanged = false
    const patched = patchComposer(composer)
    composer = patched.content
    if (patched.changed) composerChanged = true
    const upgraded = upgradeComposer(composer)
    composer = upgraded.content
    if (upgraded.changed) composerChanged = true
    if (composerChanged) {
      fs.writeFileSync(composerPath, composer, 'utf8')
      actions.push('patched chat-composer.tsx (Hermes Voice toggle)')
    }
  }

  const screenPath = path.join(ws, 'src/screens/chat/chat-screen.tsx')
  if (fs.existsSync(screenPath)) {
    const { content, changed } = patchChatScreen(read(screenPath))
    if (changed) {
      fs.writeFileSync(screenPath, content, 'utf8')
      actions.push('patched chat-screen.tsx (Hermes Voice session prep)')
    }
  }

  if (actions.length === 0) {
    console.log('Hermes Voice workspace hook already installed')
  } else {
    for (const a of actions) console.log(`  + ${a}`)
  }
}

main()

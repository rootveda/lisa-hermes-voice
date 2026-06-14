'use client'

import { useCallback, useEffect, useRef, useState } from 'react'

export type HermesVoiceBridgeState =
  | 'off'
  | 'connecting'
  | 'listening'
  | 'processing'
  | 'speaking'
  | 'error'

export type UseHermesVoiceBridgeOptions = {
  sessionKey: string
  friendlyId?: string
  /** Workspace model id (same as text chat send-stream). Required on new sessions. */
  model?: string
  enabled: boolean
  wsUrl?: string
  locale?: string
  onUserTranscriptFinal?: (text: string) => void
  onError?: (message: string) => void
}

export type HermesVoiceSessionOverride = {
  sessionKey: string
  friendlyId?: string
  model?: string
}

export type UseHermesVoiceBridgeReturn = {
  state: HermesVoiceBridgeState
  isActive: boolean
  error: string | null
  start: (override?: HermesVoiceSessionOverride) => void
  stop: () => void
  toggle: () => void
}

/**
 * Hermes Voice WebSocket URL.
 * - HTTP Workspace (loopback :13000): ws://127.0.0.1:7861/ws/mobile-voice
 * - HTTPS Workspace (nginx :13080): wss://<host>:8088/ws/mobile-voice
 */
export function resolveHermesVoiceWsUrl(options?: {
  explicit?: string
  viteEnv?: string
  legacyViteEnv?: string
  location?: { protocol: string; hostname: string; port: string }
  botNginxPort?: string
  voicePort?: string
}): string {
  const explicit = options?.explicit?.trim()
  if (explicit) return explicit
  const fromEnv = options?.viteEnv?.trim() || options?.legacyViteEnv?.trim()
  if (fromEnv) return fromEnv
  const loc = options?.location
  const voicePort = options?.voicePort?.trim() || '7861'
  if (!loc) return `ws://127.0.0.1:${voicePort}/ws/mobile-voice`
  if (loc.protocol === 'http:') {
    if (loc.hostname === 'localhost' || loc.hostname === '127.0.0.1') {
      return `ws://127.0.0.1:${voicePort}/ws/mobile-voice`
    }
    return `ws://${loc.hostname}:${voicePort}/ws/mobile-voice`
  }
  const botPort = options?.botNginxPort?.trim() || '8088'
  return `wss://${loc.hostname}:${botPort}/ws/mobile-voice`
}

function defaultHermesVoiceWsUrl(): string {
  const env =
    typeof import.meta !== 'undefined'
      ? (import.meta as { env?: Record<string, string> }).env
      : undefined
  return resolveHermesVoiceWsUrl({
    viteEnv: env?.VITE_HERMES_VOICE_WS_URL,
    legacyViteEnv: env?.VITE_LISA_VOICE_WS_URL,
    botNginxPort: env?.VITE_HERMES_VOICE_BOT_NGINX_PORT || env?.VITE_LISA_BOT_NGINX_PORT,
    location:
      typeof window !== 'undefined'
        ? {
            protocol: window.location.protocol,
            hostname: window.location.hostname,
            port: window.location.port,
          }
        : undefined,
  })
}

/** Best-effort; Workspace sets claude-auth as HttpOnly — voice bridge mints its own session. */
function readClaudeAuthCookie(): string {
  if (typeof document === 'undefined') return ''
  const match = document.cookie.match(/(?:^|;\s*)claude-auth=([^;]+)/)
  return match?.[1] ? decodeURIComponent(match[1]) : ''
}

function f32ToInt16(samples: Float32Array): Int16Array {
  const out = new Int16Array(samples.length)
  for (let i = 0; i < samples.length; i++) {
    const s = Math.max(-1, Math.min(1, samples[i] ?? 0))
    out[i] = s < 0 ? s * 0x8000 : s * 0x7fff
  }
  return out
}

function resampleTo16k(input: Float32Array, sampleRate: number): Float32Array {
  if (sampleRate === 16000) return input
  const outLen = Math.max(1, Math.round((input.length * 16000) / sampleRate))
  const out = new Float32Array(outLen)
  const ratio = sampleRate / 16000
  for (let i = 0; i < outLen; i++) {
    const x = i * ratio
    const j = Math.floor(x)
    const j2 = Math.min(j + 1, input.length - 1)
    const t = x - j
    out[i] = (input[j] ?? 0) * (1 - t) + (input[j2] ?? 0) * t
  }
  return out
}

export function useHermesVoiceBridge(
  options: UseHermesVoiceBridgeOptions,
): UseHermesVoiceBridgeReturn {
  const {
    sessionKey,
    friendlyId,
    model,
    enabled,
    wsUrl = defaultHermesVoiceWsUrl(),
    locale = 'en',
    onUserTranscriptFinal,
    onError,
  } = options

  const [state, setState] = useState<HermesVoiceBridgeState>('off')
  const [error, setError] = useState<string | null>(null)

  const wsRef = useRef<WebSocket | null>(null)
  const streamRef = useRef<MediaStream | null>(null)
  const audioCtxRef = useRef<AudioContext | null>(null)
  const processorRef = useRef<ScriptProcessorNode | null>(null)
  const sourceRef = useRef<MediaStreamAudioSourceNode | null>(null)
  const playCtxRef = useRef<AudioContext | null>(null)
  const playAtRef = useRef(0)
  const activeRef = useRef(false)
  const startingRef = useRef(false)
  const enabledRef = useRef(enabled)
  const lastTranscriptRef = useRef({ text: '', at: 0 })
  const callbacksRef = useRef({ onUserTranscriptFinal, onError })
  enabledRef.current = enabled
  callbacksRef.current = { onUserTranscriptFinal, onError }

  const cleanupAudio = useCallback(() => {
    processorRef.current?.disconnect()
    sourceRef.current?.disconnect()
    processorRef.current = null
    sourceRef.current = null
    if (audioCtxRef.current) {
      void audioCtxRef.current.close().catch(() => {})
      audioCtxRef.current = null
    }
    streamRef.current?.getTracks().forEach((t) => t.stop())
    streamRef.current = null
  }, [])

  const stop = useCallback(() => {
    activeRef.current = false
    startingRef.current = false
    lastTranscriptRef.current = { text: '', at: 0 }
    cleanupAudio()
    const ws = wsRef.current
    wsRef.current = null
    if (ws && ws.readyState === WebSocket.OPEN) {
      try {
        ws.close()
      } catch {
        // ignore
      }
    }
    if (playCtxRef.current) {
      void playCtxRef.current.close().catch(() => {})
      playCtxRef.current = null
    }
    playAtRef.current = 0
    setState('off')
    setError(null)
  }, [cleanupAudio])

  const playPcm = useCallback((u8: Uint8Array) => {
    if (!playCtxRef.current) {
      playCtxRef.current = new AudioContext({ sampleRate: 16000 })
      playAtRef.current = playCtxRef.current.currentTime
    }
    const ctx = playCtxRef.current
    const i16 = new Int16Array(u8.buffer, u8.byteOffset, Math.floor(u8.byteLength / 2))
    const f32 = new Float32Array(i16.length)
    for (let i = 0; i < i16.length; i++) {
      f32[i] = (i16[i] ?? 0) / 32768
    }
    const buf = ctx.createBuffer(1, f32.length, 16000)
    buf.copyToChannel(f32, 0)
    const src = ctx.createBufferSource()
    src.buffer = buf
    src.connect(ctx.destination)
    playAtRef.current = Math.max(playAtRef.current, ctx.currentTime)
    src.start(playAtRef.current)
    playAtRef.current += buf.duration
    setState('speaking')
  }, [])

  const start = useCallback(async (override?: HermesVoiceSessionOverride) => {
    if (activeRef.current || startingRef.current) return
    const sk = (override?.sessionKey ?? sessionKey).trim()
    const fid = (override?.friendlyId ?? friendlyId ?? sk).trim() || sk
    const voiceModel = (override?.model ?? model ?? '').trim()
    if (!sk) {
      const msg = 'No active chat session for voice'
      setError(msg)
      setState('error')
      callbacksRef.current.onError?.(msg)
      return
    }
    if (typeof navigator === 'undefined' || !navigator.mediaDevices?.getUserMedia) {
      const msg = 'Microphone unavailable in this browser'
      setError(msg)
      setState('error')
      callbacksRef.current.onError?.(msg)
      return
    }

    startingRef.current = true
    activeRef.current = true
    enabledRef.current = true
    setError(null)
    setState('connecting')

    try {
      const ws = new WebSocket(wsUrl)
      ws.binaryType = 'arraybuffer'
      wsRef.current = ws

      ws.onerror = () => {
        if (!activeRef.current) return
        const msg = 'Voice WebSocket error'
        setError(msg)
        setState('error')
        callbacksRef.current.onError?.(msg)
      }

      ws.onclose = () => {
        activeRef.current = false
        startingRef.current = false
        cleanupAudio()
        setState('off')
        setError(null)
      }

      const handleRtviPayload = (raw: string) => {
        try {
          const obj = JSON.parse(raw) as {
            type?: string
            data?: { text?: string; final?: boolean; error?: string }
          }
          const t = obj.type || ''
          const d = obj.data || {}
          if (t === 'user-transcription' && d.text && d.final === true) {
            const text = d.text.trim()
            if (text) {
              const now = Date.now()
              const last = lastTranscriptRef.current
              if (text !== last.text || now - last.at > 4000) {
                lastTranscriptRef.current = { text, at: now }
                callbacksRef.current.onUserTranscriptFinal?.(text)
              }
              setState('processing')
            }
          }
          if (t === 'bot-tts-text' && d.text) {
            setState('speaking')
          }
          if (
            t === 'bot-stopped-speaking' ||
            t === 'bot-llm-stopped' ||
            t === 'bot-llm-completed'
          ) {
            if (activeRef.current) setState('listening')
          }
          if (t === 'error') {
            const msg = d.error || 'Voice error'
            setError(msg)
            setState('error')
            callbacksRef.current.onError?.(msg)
          }
        } catch {
          // ignore malformed JSON
        }
      }

      ws.onmessage = (event) => {
        if (typeof event.data === 'string') {
          if (event.data.trim().startsWith('{')) handleRtviPayload(event.data)
          return
        }
        const u8 = new Uint8Array(event.data as ArrayBuffer)
        if (u8.length > 0 && u8[0] === 123) {
          handleRtviPayload(new TextDecoder().decode(u8))
          return
        }
        playPcm(u8)
      }

      await new Promise<void>((resolve, reject) => {
        const timer = window.setTimeout(
          () => reject(new Error('Voice connection timeout')),
          15000,
        )
        ws.onopen = () => {
          window.clearTimeout(timer)
          resolve()
        }
        ws.onerror = () => {
          window.clearTimeout(timer)
          reject(new Error(`Voice connection failed (${wsUrl})`))
        }
      })

      const ready = {
        type: 'client-ready',
        workspace_bridge: true,
        workspace_session_key: sk,
        workspace_friendly_id: fid,
        workspace_model: voiceModel || undefined,
        workspace_auth_cookie: readClaudeAuthCookie(),
        workspace_locale: locale,
        messages: [
          {
            role: 'system',
            content: 'Hermes Workspace voice bridge (ASR/TTS + Hermes chat).',
          },
        ],
        llm_params: { max_tokens_floor: 64 },
      }
      ws.send(new TextEncoder().encode(JSON.stringify(ready)))

      const stream = await navigator.mediaDevices.getUserMedia({
        audio: true,
        video: false,
      })
      streamRef.current = stream
      const ctx = new AudioContext({ sampleRate: 16000 })
      audioCtxRef.current = ctx
      if (ctx.state === 'suspended') {
        await ctx.resume()
      }
      const src = ctx.createMediaStreamSource(stream)
      sourceRef.current = src
      const proc = ctx.createScriptProcessor(2048, 1, 1)
      processorRef.current = proc
      src.connect(proc)
      // ScriptProcessor must connect to the graph; zero gain avoids speaker echo into the mic.
      const silent = ctx.createGain()
      silent.gain.value = 0
      proc.connect(silent)
      silent.connect(ctx.destination)
      proc.onaudioprocess = (e) => {
        if (!activeRef.current || ws.readyState !== WebSocket.OPEN) return
        const mono = e.inputBuffer.getChannelData(0)
        const pcm = f32ToInt16(resampleTo16k(mono, ctx.sampleRate))
        ws.send(pcm.buffer)
      }
      if (!activeRef.current) {
        stop()
        return
      }
      setState('listening')
    } catch (err) {
      activeRef.current = false
      cleanupAudio()
      const msg = err instanceof Error ? err.message : String(err)
      setError(msg)
      setState('error')
      callbacksRef.current.onError?.(msg)
      stop()
    } finally {
      startingRef.current = false
    }
  }, [
    cleanupAudio,
    friendlyId,
    locale,
    model,
    playPcm,
    sessionKey,
    stop,
    wsUrl,
  ])

  const toggle = useCallback(() => {
    if (activeRef.current) stop()
    else void start()
  }, [start, stop])

  useEffect(() => {
    if (!enabled && (activeRef.current || startingRef.current)) {
      stop()
    }
  }, [enabled, stop])

  useEffect(() => {
    return () => {
      stop()
    }
  }, [stop])

  return {
    state,
    isActive: state !== 'off' && state !== 'error',
    error,
    start: (override?: HermesVoiceSessionOverride) => {
      void start(override)
    },
    stop,
    toggle,
  }
}

/** @deprecated use resolveHermesVoiceWsUrl */
export const resolveLisaVoiceWsUrl = resolveHermesVoiceWsUrl
/** @deprecated use useHermesVoiceBridge */
export const useLisaVoiceBridge = useHermesVoiceBridge

import { useEffect, useRef } from 'react'
import { useSessionModelStore } from '@/stores/session-model-store'

type BootstrapPayload = {
  ready?: boolean
  model?: string
  sessionKey?: string
}

async function fetchBootstrap(): Promise<BootstrapPayload | null> {
  for (const path of ['/api/lisa-bootstrap', '/api/lisa-bootstrap-api']) {
    try {
      const res = await fetch(path)
      if (!res.ok) continue
      const payload = (await res.json()) as BootstrapPayload
      if (payload?.ready && payload.model) return payload
    } catch {
      // try next path
    }
  }
  return null
}

/** Pre-select Lisa installer bootstrap model when a session has no local override. */
export function useLisaBootstrapModel(sessionKey: string | null | undefined) {
  const setModel = useSessionModelStore((s) => s.setModel)
  const appliedForRef = useRef<string | null>(null)

  useEffect(() => {
    const key = typeof sessionKey === 'string' ? sessionKey.trim() : ''
    if (!key || key === 'new') return
    if (appliedForRef.current === key) return

    const existing = useSessionModelStore.getState().getModel(key)
    if (existing && existing !== 'hermes-agent') {
      appliedForRef.current = key
      return
    }

    let cancelled = false
    void (async () => {
      const payload = await fetchBootstrap()
      if (!payload || cancelled) return
      setModel(key, payload.model!)
      appliedForRef.current = key
    })()

    return () => {
      cancelled = true
    }
  }, [sessionKey, setModel])
}

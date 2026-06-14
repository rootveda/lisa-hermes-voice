import { createFileRoute } from '@tanstack/react-router'

type LisaBootstrapResponse = {
  ready: boolean
  model?: string
  sessionKey?: string
}

export const Route = createFileRoute('/api/lisa-bootstrap')({
  server: {
    handlers: {
      GET: async () => {
        const ready = process.env.LISA_BOOTSTRAP_READY === '1'
        const model = process.env.LISA_BOOTSTRAP_MODEL?.trim() || undefined
        const sessionKey = process.env.LISA_BOOTSTRAP_SESSION?.trim() || 'main'
        return Response.json({
          ready: ready && Boolean(model),
          model,
          sessionKey,
        } satisfies LisaBootstrapResponse)
      },
    },
  },
})

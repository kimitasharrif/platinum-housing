import { createHmac } from 'node:crypto'
import { isIP, SocketAddress } from 'node:net'

const unavailable = () => fail(503, 'DEPENDENCY_UNAVAILABLE', 'Online screening is temporarily unavailable. Please try again shortly.')
const bodyLimit = 16_384

function fail(status: number, code: string, message: string, headers?: Record<string, string>) {
  return Response.json({ error: { code, message } }, { status, headers: { 'Cache-Control': 'no-store', ...headers } })
}

function normalizedIp(value: string) {
  if (!isIP(value) || value.includes('%')) return null
  const parsed = SocketAddress.parse(value.includes(':') ? '[' + value + ']:0' : value + ':0')
  if (!parsed || parsed.address === '0.0.0.0' || parsed.address === '::' || parsed.address === '::ffff:0.0.0.0') return null
  return parsed.address.replace(/^::ffff:(?=\d+\.)/, '')
}

export default {
  async fetch(request: Request): Promise<Response> {
    if (request.method !== 'POST') return fail(405, 'METHOD_NOT_ALLOWED', 'Use POST to submit a request.', { Allow: 'POST' })
    const origin = request.headers.get('Origin')
    if (origin !== new URL(request.url).origin) return fail(403, 'FORBIDDEN', 'This origin is not allowed.')
    const secret = process.env.PHS_SCREENING_RELAY_KEY ?? ''
    const upstream = process.env.VITE_SUPABASE_URL?.trim() ?? ''
    if (!/^[a-f0-9]{64}$/.test(secret) || !/^https:\/\/[a-z0-9]{20}\.supabase\.co\/?$/.test(upstream)) return unavailable()

    const source = normalizedIp(request.headers.get('x-vercel-forwarded-for') ?? '')
    if (!source) return unavailable()
    const key = request.headers.get('Idempotency-Key') ?? ''
    if (!/^[a-f\d]{8}-[a-f\d]{4}-4[a-f\d]{3}-[89ab][a-f\d]{3}-[a-f\d]{12}$/i.test(key) ||
      !/^application\/json(?:\s*;|$)/i.test(request.headers.get('Content-Type') ?? '') || !request.body) {
      return fail(400, 'BAD_REQUEST', 'The inquiry could not be read.')
    }
    if (Number(request.headers.get('Content-Length')) > bodyLimit) return fail(413, 'BODY_TOO_LARGE', 'The inquiry is too large.')

    let body = ''
    let size = 0
    const reader = request.body.getReader()
    const decoder = new TextDecoder('utf-8', { fatal: true })
    try {
      for (;;) {
        const { done, value } = await reader.read()
        if (done) break
        size += value.byteLength
        if (size > bodyLimit) {
          void reader.cancel().catch(() => undefined)
          return fail(413, 'BODY_TOO_LARGE', 'The inquiry is too large.')
        }
        body += decoder.decode(value, { stream: true })
      }
      body += decoder.decode()
    } catch {
      return fail(400, 'BAD_REQUEST', 'The inquiry could not be read.')
    } finally {
      reader.releaseLock()
    }

    const fingerprint = createHmac('sha256', secret).update('screening-ip:' + source).digest('hex')
    const timestamp = String(Math.floor(Date.now() / 1000))
    const signature = createHmac('sha256', secret)
      .update(JSON.stringify(['screening-relay-v1', timestamp, fingerprint, origin, key, body])).digest('hex')
    try {
      const response = await fetch(new URL('/functions/v1/submit-screening', upstream), {
        method: 'POST', body, redirect: 'error', signal: AbortSignal.timeout(10_000),
        headers: { Origin: origin, 'Content-Type': 'application/json', 'Idempotency-Key': key,
          'X-PHS-Relay-Source': fingerprint, 'X-PHS-Relay-Time': timestamp, 'X-PHS-Relay-Signature': signature },
      })
      if (!response.headers.get('content-type')?.startsWith('application/json') || (response.status >= 500 && response.status !== 503)) return unavailable()
      const headers = new Headers({ 'Cache-Control': 'no-store', 'Content-Type': 'application/json; charset=utf-8' })
      const retry = response.headers.get('Retry-After')
      if (retry && /^\d+$/.test(retry)) headers.set('Retry-After', retry)
      return new Response(response.body, { status: response.status, headers })
    } catch {
      return unavailable()
    }
  },
}

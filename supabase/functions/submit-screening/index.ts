import { createClient } from 'npm:@supabase/supabase-js@2.120.0'
import { createHandler, IdempotencyConflict } from './handler.ts'
import { createRelayVerifier } from './relay.ts'

const config = (key: string) => Deno.env.get(key)?.trim() ?? ''
const url = config('SUPABASE_URL')
const secretKeys = config('SUPABASE_SECRET_KEYS')
let serverKey = config('SUPABASE_SERVICE_ROLE_KEY')
if (secretKeys) {
  try {
    const keys = JSON.parse(secretKeys) as Record<string, unknown> | null
    if (typeof keys?.default === 'string') serverKey = keys.default
  } catch {
    // Invalid managed configuration leaves intake disabled without logging a key.
    serverKey = ''
  }
}
const allowedOrigins = new Set(config('PHS_ALLOWED_ORIGINS').split(',').map((value) => value.trim()).filter(Boolean))
const hostnames = new Set(config('PHS_CAPTCHA_HOSTNAMES').split(',').map((value) => value.trim().toLowerCase()).filter(Boolean))
const sourceHeader = config('PHS_CLIENT_IP_HEADER')
const hmacKey = config('PHS_RATE_HMAC_KEY')
const noticeVersion = config('PHS_PRIVACY_NOTICE_VERSION')
const captchaSecret = config('PHS_CAPTCHA_SECRET')
const relayKey = config('PHS_SCREENING_RELAY_KEY')
const verifyRelay = /^[a-f0-9]{64}$/.test(relayKey) ? createRelayVerifier(relayKey) : undefined
const localGateway = /^http:\/\/(?:kong|localhost|127\.0\.0\.1|\[::1\])(?::\d+)?\/?$/.test(url)
const directLocal = localGateway && /^[a-z0-9-]{3,40}$/.test(sourceHeader)
const accepting = config('PHS_SCREENING_ACCEPTING') === 'true' && Boolean(verifyRelay || directLocal)

const ready = url && serverKey && captchaSecret && hostnames.size > 0 && hmacKey.length >= 32 && allowedOrigins.size > 0
  && /^[A-Za-z0-9._-]{1,64}$/.test(noticeVersion)
const client = ready ? createClient(url, serverKey, { auth: { persistSession: false, autoRefreshToken: false } }) : null

const dependencies = client ? {
  origins: allowedOrigins, noticeVersion, sourceHeader: directLocal ? sourceHeader : undefined, verifyRelay, hmacKey, accepting,
  async consumeRate(source, contact) {
    const { data, error } = await client.rpc('screening_rate_limit', { p_source: source, p_destination: contact })
    if (error || typeof data !== 'boolean') throw new Error('Rate check failed')
    return data
  },
  async verifyCaptcha(token) {
    const response = await fetch('https://challenges.cloudflare.com/turnstile/v0/siteverify', {
      method: 'POST', body: new URLSearchParams({ secret: captchaSecret, response: token }),
      signal: AbortSignal.timeout(5000),
    })
    if (!response.ok) throw new Error('Verification service unavailable')
    const data = await response.json()
    if (Array.isArray(data['error-codes']) && data['error-codes'].some((code: string) =>
      ['missing-input-secret', 'invalid-input-secret', 'sitekey-secret-mismatch', 'internal-error'].includes(code))) {
      throw new Error('Verification service unavailable')
    }
    return data.success === true && data.action === 'screening' && typeof data.hostname === 'string' && hostnames.has(data.hostname.toLowerCase())
  },
  async persist(payload, keyHash, digest, requestId) {
    const { data, error } = await client.rpc('submit_screening', {
      p_payload: payload, p_key_hash: keyHash, p_digest: digest, p_request_id: requestId,
    })
    if (error?.message === 'IDEMPOTENCY_CONFLICT') throw new IdempotencyConflict()
    if (error || !data || typeof data.reference !== 'string' || data.status !== 'submitted') throw new Error('Submission not confirmed')
    return { reference: data.reference, status: 'submitted' }
  },
} satisfies Parameters<typeof createHandler>[0] : null
const handler = dependencies ? createHandler(dependencies) : null

Deno.serve((request) => {
  if (handler) return handler(request)
  const headers = new Headers({ 'Cache-Control': 'no-store', 'Content-Type': 'application/json', Vary: 'Origin' })
  const origin = request.headers.get('Origin')
  if (origin && allowedOrigins.has(origin)) headers.set('Access-Control-Allow-Origin', origin)
  return new Response(JSON.stringify({ error: { code: 'DEPENDENCY_UNAVAILABLE', message: 'Online screening is temporarily unavailable. Please try again shortly.' }, requestId: crypto.randomUUID() }), { status: 503, headers })
})

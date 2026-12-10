import { keyPattern, parseScreening } from './validation.ts'
import { readClientIp } from './client-ip.ts'

type Receipt = { reference: string; status: 'submitted' }
type Dependencies = {
  origins: ReadonlySet<string>
  noticeVersion: string
  sourceHeader?: string
  verifyRelay?: (headers: Headers, body: string, origin: string, key: string) => Promise<string | null>
  accepting?: boolean
  hmacKey: string
  consumeRate: (source: string, contact: string) => Promise<boolean>
  verifyCaptcha: (token: string) => Promise<boolean>
  persist: (payload: object, keyHash: string, digest: string, requestId: string) => Promise<Receipt>
}

class TooLarge extends Error {}
export class IdempotencyConflict extends Error {}

async function readBody(request: Request) {
  const limit = 16_384
  if (Number(request.headers.get('Content-Length')) > limit) throw new TooLarge()
  if (!request.body) throw new SyntaxError()
  const reader = request.body.getReader()
  const decoder = new TextDecoder('utf-8', { fatal: true })
  let size = 0
  let body = ''
  try {
    for (;;) {
      const { value, done } = await reader.read()
      if (done) return body + decoder.decode()
      size += value.byteLength
      if (size > limit) {
        void reader.cancel().catch(() => undefined)
        throw new TooLarge()
      }
      body += decoder.decode(value, { stream: true })
    }
  } finally {
    reader.releaseLock()
  }
}

export function createHandler(deps: Dependencies) {
  const encoder = new TextEncoder()
  const secret = crypto.subtle.importKey('raw', encoder.encode(deps.hmacKey), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign'])
  async function hash(namespace: string, input: string) {
    const bytes = await crypto.subtle.sign('HMAC', await secret, encoder.encode(namespace + ':' + input))
    return Array.from(new Uint8Array(bytes), (byte) => byte.toString(16).padStart(2, '0')).join('')
  }

  return async (request: Request): Promise<Response> => {
    const origin = request.headers.get('Origin') ?? ''
    const headers = new Headers({ 'Cache-Control': 'no-store', Vary: 'Origin' })
    const requestId = crypto.randomUUID()
    const json = (status: number, value: object) => {
      headers.set('Content-Type', 'application/json; charset=utf-8')
      return new Response(JSON.stringify({ ...value, requestId }), { status, headers })
    }
    const fail = (status: number, code: string, message: string, fieldErrors?: Record<string, string>) =>
      json(status, { error: { code, message, fieldErrors } })
    if (!deps.origins.has(origin)) return fail(403, 'FORBIDDEN', 'This origin is not allowed.')
    headers.set('Access-Control-Allow-Origin', origin)
    headers.set('Access-Control-Expose-Headers', 'Retry-After')
    if (request.method === 'OPTIONS') {
      headers.set('Access-Control-Allow-Methods', 'POST, OPTIONS')
      headers.set('Access-Control-Allow-Headers', 'content-type, apikey, authorization, x-client-info, idempotency-key')
      headers.set('Access-Control-Max-Age', '600')
      return new Response(null, { status: 204, headers })
    }
    if (request.method !== 'POST') {
      headers.set('Allow', 'POST, OPTIONS')
      return fail(405, 'METHOD_NOT_ALLOWED', 'Use POST to submit a request.')
    }
    const unavailable = () => fail(503, 'DEPENDENCY_UNAVAILABLE', 'Online screening is temporarily unavailable. Please try again shortly.')
    if (deps.accepting === false && !deps.verifyRelay) return unavailable()
    const key = request.headers.get('Idempotency-Key') ?? ''
    if (!keyPattern.test(key) || !/^application\/json(?:\s*;|$)/i.test(request.headers.get('Content-Type') ?? '')) {
      return fail(400, 'BAD_REQUEST', 'The inquiry could not be read.')
    }
    let body: string
    try {
      body = await readBody(request)
    } catch (error) {
      if (error instanceof TooLarge) return fail(413, 'BODY_TOO_LARGE', 'The inquiry is too large.')
      return fail(400, 'BAD_REQUEST', 'The inquiry could not be read.')
    }
    let source: string | null
    try {
      source = deps.verifyRelay ? await deps.verifyRelay(request.headers, body, origin, key)
        : deps.sourceHeader ? readClientIp(request.headers, deps.sourceHeader) : 'unattributed'
    } catch {
      return unavailable()
    }
    if (!source && deps.verifyRelay) return fail(403, 'FORBIDDEN', 'The screening request could not be authenticated.')
    if (!source || deps.accepting === false) return unavailable()

    let input: unknown
    try { input = JSON.parse(body) } catch { return fail(400, 'BAD_REQUEST', 'The inquiry could not be read.') }
    const parsed = parseScreening(input, deps.noticeVersion, new Date().toISOString().slice(0, 10))
    if (!parsed.payload) return fail(422, 'VALIDATION_FAILED', 'Check the highlighted fields.', parsed.errors)

    try {
      const [sourceHash, contactHash] = await Promise.all([hash('source', source), hash('destination', parsed.destination)])
      if (!await deps.consumeRate(sourceHash, contactHash)) {
        headers.set('Retry-After', '3600')
        return fail(429, 'RATE_LIMITED', 'Too many attempts. Please try again later.')
      }
      if (!await deps.verifyCaptcha(parsed.captcha)) return fail(422, 'VERIFICATION_REQUIRED', 'Complete a new security check and try again.')
      const [keyHash, digest] = await Promise.all([hash('key', key.toLowerCase()), hash('payload', JSON.stringify(parsed.payload))])
      const receipt = await deps.persist(parsed.payload, keyHash, digest, requestId)
      return json(201, { data: receipt })
    } catch (error) {
      if (error instanceof IdempotencyConflict) return fail(409, 'IDEMPOTENCY_CONFLICT', 'Your answers changed after a previous attempt. Start a new submission.')
      return fail(503, 'DEPENDENCY_UNAVAILABLE', 'We could not confirm your request. Please retry using the same answers.')
    }
  }
}

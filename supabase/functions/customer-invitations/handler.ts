const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i
type RequestInput = { customer: string; request: string; caseId?: string; confirmed: true; reuseIdentity?: true; replacePending?: true }
type Dependencies<T extends { request: string }> = {
  origin: string
  reserve: (token: string, input: T) => Promise<{ state: string; actor?: string }>
  validateSession: (token: string) => Promise<boolean>
  dispatch: (request: string, actor: string) => Promise<void>
  failed: (request: string, actor: string) => Promise<void>
}

export class InvitationError extends Error {
  status: number
  readonly state: string
  readonly preserve: boolean
  constructor(status: number, state = 'unavailable', preserve = false) {
    super('Invitation request rejected')
    this.status = status
    this.state = state
    this.preserve = preserve
  }
}

export function createInvitationHandler(deps: Dependencies<RequestInput>) {
  return createProtectedInvitationHandler(deps, (input) => {
    const data = input as RequestInput
    return data && typeof data.customer==='string' && uuid.test(data.customer) && typeof data.request==='string' &&
      uuid.test(data.request) && data.confirmed===true && (data.caseId===undefined || (typeof data.caseId==='string' && uuid.test(data.caseId))) &&
      (data.reuseIdentity===undefined || data.reuseIdentity===true) &&
      (data.replacePending===undefined || data.replacePending===true) &&
      Object.keys(data).every(key => ['customer','request','caseId','confirmed','reuseIdentity','replacePending'].includes(key)) ? data : null
  })
}

export function createProtectedInvitationHandler<T extends { request: string }>(
  deps: Dependencies<T>, parse: (input: unknown) => T | null,
) {
  return async (request: Request) => {
    const origin = request.headers.get('Origin')
    const headers = new Headers({ 'Cache-Control': 'no-store', Vary: 'Origin' })
    const respond = (status: number, state: string) => Response.json({ state }, { status, headers })
    if (origin !== deps.origin) return respond(403, 'forbidden')
    headers.set('Access-Control-Allow-Origin', origin)
    if (request.method === 'OPTIONS') {
      headers.set('Access-Control-Allow-Methods', 'POST, OPTIONS')
      headers.set('Access-Control-Allow-Headers', 'apikey, authorization, content-type, x-client-info')
      return new Response(null, { status: 204, headers })
    }
    if (request.method !== 'POST') return respond(405, 'method_not_allowed')
    const token = request.headers.get('Authorization')?.match(/^Bearer ([^\s]{1,8192})$/)?.[1]
    if (!token) return respond(401, 'unauthorized')
    let data: T | null
    try {
      if (!request.headers.get('Content-Type')?.startsWith('application/json') || !request.body) return respond(400, 'invalid')
      const reader = request.body.getReader()
      const decoder = new TextDecoder('utf-8', { fatal: true })
      let size = 0, input = ''
      try {
        for (;;) {
          const { value, done } = await reader.read()
          if (done) break
          size += value.byteLength
          if (size>2048) { void reader.cancel().catch(() => undefined); return respond(413, 'invalid') }
          input += decoder.decode(value, { stream: true })
        }
        data = parse(JSON.parse(input + decoder.decode()))
      } finally { reader.releaseLock() }
      if (!data) return respond(400, 'invalid')
    } catch { return respond(400, 'invalid') }

    try {
      if (!await deps.validateSession(token)) return respond(401, 'unauthorized')
      const reservation = await deps.reserve(token,data)
      if (reservation.state !== 'reserved' || !reservation.actor) {
        const status = reservation.state==='provider_accepted' ? 200 : reservation.state==='sending' ? 202 : 409
        return respond(status,reservation.state)
      }
      try {
        await deps.dispatch(data.request,reservation.actor)
        return respond(200,'provider_accepted')
      } catch (error) {
        if (!(error instanceof InvitationError && error.preserve)) {
          await deps.failed(data.request,reservation.actor).catch(() => undefined)
        }
        return error instanceof InvitationError ? respond(error.status,error.state) : respond(502,'delivery_failed')
      }
    } catch (error) {
      return error instanceof InvitationError ? respond(error.status,error.state) : respond(503,'unavailable')
    }
  }
}

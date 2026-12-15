import type { StripeRuntime } from '../_shared/stripe-runtime.ts'
import { checkoutParameters, checkoutUrl, readBoundedBody, uuid } from '../_shared/stripe.ts'

export function createStripeCheckout(runtime: StripeRuntime | null) { return async (request: Request) => {
  const headers = new Headers({ 'Cache-Control': 'no-store', Vary: 'Origin' })
  const respond = (status: number, data: unknown) => Response.json(data, { status, headers })
  if (!runtime || !runtime.checkoutEnabled) return respond(503, { state: 'disabled' })
  if (request.headers.get('Origin') !== runtime.origin) return respond(403, { state: 'unavailable' })
  headers.set('Access-Control-Allow-Origin', runtime.origin)
  headers.set('Access-Control-Allow-Headers', 'apikey, authorization, content-type, x-client-info')
  headers.set('Access-Control-Allow-Methods', 'POST, OPTIONS')
  if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers })
  if (request.method !== 'POST') return respond(405, { state: 'unavailable' })
  const token = request.headers.get('Authorization')?.match(/^Bearer (\S+)$/i)?.[1]
  if (!token) return respond(401, { state: 'sign_in' })
  try {
    const { data: auth, error: authError } = await runtime.db.auth.getUser(token)
    if (authError || !auth.user?.email_confirmed_at) return respond(401, { state: 'sign_in' })
    const body = await readBoundedBody(request, 1024)
    if (!body) return respond(400, { state: 'invalid_request' })
    let input
    try { input = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(body)) } catch {
      return respond(400, { state: 'invalid_request' })
    }
    if (!input || typeof input !== 'object' || Object.keys(input).length !== 2 ||
      typeof input.invoice !== 'string' || !uuid.test(input.invoice) || !['deposit','balance'].includes(input.kind))
      return respond(400, { state: 'invalid_request' })
    const { data: reserved, error } = await runtime.db.rpc(runtime.rpcPrefix+'checkout_reserve', {
      p_invoice: input.invoice, p_actor: auth.user.id, p_kind: input.kind, p_account: runtime.account,
    })
    if (error || !reserved) return respond(error?.code === 'P0002' ? 404 : 409, { state: 'unavailable' })
    await runtime.verifyAccount(true)
    const session = reserved.session
      ? await runtime.stripe('checkout/sessions/' + reserved.session)
      : await runtime.stripe('checkout/sessions', checkoutParameters(reserved, runtime.origin), 'checkout-' + reserved.id)
    const redirect = checkoutUrl(session?.url)
    if (!redirect || !runtime.sessionPattern.test(session.id) || (reserved.session && session.id !== reserved.session) ||
      session.livemode !== runtime.livemode || session.mode !== 'payment' || session.currency !== 'usd' ||
      session.amount_total !== reserved.amount || session.status !== 'open' || session.payment_status !== 'unpaid' ||
      session.metadata?.reservation !== reserved.id || session.metadata?.invoice !== reserved.invoice)
      return respond(409, { state: 'unavailable' })
    const bound = await runtime.db.rpc(runtime.rpcPrefix+'checkout_bind', { p_checkout: reserved.id, p_session: session.id })
    if (bound.error || bound.data !== true) return respond(409, { state: 'unavailable' })
    return respond(200, { url: redirect })
  } catch { return respond(503, { state: 'unavailable' }) }
} }

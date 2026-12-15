const encoder = new TextEncoder()
export const stripeVersion = '2026-11-18.endive'
export const stripeAccount = /^acct_[A-Za-z0-9]{4,80}$/
export const stripeSession = /^cs_test_[A-Za-z0-9]{4,120}$/
export const stripePaymentIntent = /^pi_[A-Za-z0-9]{4,100}$/
export const stripeEvent = /^evt_[A-Za-z0-9]{4,100}$/
export const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i

export async function verifyStripeSignature(body: Uint8Array, header: string, secret: string, now = Date.now()) {
  const parts = header.split(',')
  if (header.length > 2048 || parts.length > 12) return false
  const timestamps = parts.filter(part => /^t=\d{1,12}$/.test(part))
  const signatures = parts.filter(part => /^v1=[0-9a-f]{64}$/.test(part))
  if (timestamps.length !== 1 || !signatures.length || !secret) return false
  const timestamp = timestamps[0].slice(2)
  if (Math.abs(Math.floor(now / 1000) - Number(timestamp)) > 300) return false
  const prefix = encoder.encode(timestamp + '.')
  const message = new Uint8Array(prefix.length + body.length)
  message.set(prefix)
  message.set(body, prefix.length)
  const key = await crypto.subtle.importKey('raw', encoder.encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['verify'])
  const results = await Promise.all(signatures.map(part => {
    const signature = Uint8Array.from(part.slice(3).match(/../g)!, hex => parseInt(hex, 16))
    return crypto.subtle.verify('HMAC', key, signature, message)
  }))
  return results.includes(true)
}

export async function readBoundedBody(request: Request, limit: number) {
  if (!request.body || Number(request.headers.get('content-length')) > limit) return null
  const reader = request.body.getReader()
  const body = new Uint8Array(limit)
  let offset = 0
  while (true) {
    const { done, value } = await reader.read()
    if (done) return body.subarray(0, offset)
    if (offset + value.length > limit) { await reader.cancel(); return null }
    body.set(value, offset)
    offset += value.length
  }
}

type Reservation = { id: string; invoice: string; amount: number; expires: number }
export function checkoutParameters(reservation: Reservation, origin: string) {
  if (!uuid.test(reservation.id) || !uuid.test(reservation.invoice) ||
    !Number.isSafeInteger(reservation.amount) || reservation.amount < 50 || reservation.amount > 99999999 ||
    !Number.isSafeInteger(reservation.expires)) throw new Error('Invalid checkout reservation')
  const invoice = new URL('/portal/invoices/' + reservation.invoice, origin).href
  return new URLSearchParams({
    mode: 'payment',
    success_url: invoice + '?checkout=returned',
    cancel_url: invoice + '?checkout=cancelled',
    expires_at: String(reservation.expires),
    'metadata[reservation]': reservation.id,
    'metadata[invoice]': reservation.invoice,
    'payment_intent_data[metadata][reservation]': reservation.id,
    'payment_intent_data[metadata][invoice]': reservation.invoice,
    'payment_method_types[0]': 'card',
    'line_items[0][quantity]': '1',
    'line_items[0][price_data][currency]': 'usd',
    'line_items[0][price_data][unit_amount]': String(reservation.amount),
    'line_items[0][price_data][product_data][name]': 'Platinum Housing Solutions service fee',
  })
}

export function checkoutUrl(value: unknown): string | null {
  if (typeof value !== 'string') return null
  try {
    const url = new URL(value)
    return url.origin === 'https://checkout.stripe.com' && !url.username && !url.password &&
      url.pathname.startsWith('/c/pay/') ? url.href : null
  } catch { return null }
}

export function stripeClient(secret: string, fetcher = fetch) {
  if (!/^(sk|rk)_test_[A-Za-z0-9_]+$/.test(secret)) throw new Error('Stripe sandbox credential required')
  return createStripeClient(secret,fetcher)
}

export function stripeLiveClient(secret: string, fetcher = fetch) {
  if (!/^(sk|rk)_live_[A-Za-z0-9_]+$/.test(secret)) throw new Error('Stripe live credential required')
  return createStripeClient(secret,fetcher)
}

function createStripeClient(secret: string, fetcher: typeof fetch) {
  return async (path: string, body?: URLSearchParams, idempotency?: string) => {
    const headers = new Headers({ Authorization: 'Bearer ' + secret, 'Stripe-Version': stripeVersion })
    if (idempotency) headers.set('Idempotency-Key', idempotency)
    const response = await fetcher('https://api.stripe.com/v1/' + path, {
      headers, body, method: body ? 'POST' : 'GET', redirect: 'error', signal: AbortSignal.timeout(8000),
    })
    if (!response.ok) throw new Error('Stripe request failed')
    return await response.json()
  }
}

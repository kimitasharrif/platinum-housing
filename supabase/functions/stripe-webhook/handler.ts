import type { StripeRuntime } from '../_shared/stripe-runtime.ts'
import { readBoundedBody, stripeEvent, stripePaymentIntent, uuid, verifyStripeSignature } from '../_shared/stripe.ts'
import { adjustmentEvents, adjustmentResource, normalizeAdjustment } from './adjustments.ts'

const eventKinds: Record<string, string> = {
  'checkout.session.completed': 'pending',
  'checkout.session.async_payment_succeeded': 'paid',
  'checkout.session.expired': 'expired',
  'checkout.session.async_payment_failed': 'failed_session',
  'payment_intent.payment_failed': 'payment_failed',
  'charge.refunded': 'refund',
  'charge.dispute.created': 'dispute',
  'charge.dispute.closed': 'dispute',
}

export function createStripeWebhook(runtime: StripeRuntime | null) { return async (request: Request) => {
  if (!runtime) return new Response(null, { status: 503 })
  if (request.method !== 'POST') return new Response(null, { status: 405 })
  try {
    const raw = await readBoundedBody(request, 1024 * 1024)
    if (!raw || !await verifyStripeSignature(raw, request.headers.get('Stripe-Signature') ?? '', runtime.signingSecret))
      return new Response(null, { status: 400 })
    let delivery
    try { delivery = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(raw)) } catch {
      return new Response(null, { status: 400 })
    }
    if (!delivery || !stripeEvent.test(delivery.id) || delivery.livemode !== runtime.livemode ||
      (delivery.account && delivery.account !== runtime.account)) return new Response(null, { status: 400 })
    if (!Object.hasOwn(eventKinds, delivery.type) && !adjustmentEvents.has(delivery.type)) return new Response(null, { status: 204 })
    await runtime.verifyAccount()
    const event = await runtime.stripe('events/' + delivery.id)
    const object = event?.data?.object
    if (event?.id !== delivery.id || event.type !== delivery.type || event.livemode !== runtime.livemode ||
      (event.account && event.account !== runtime.account) ||
      (object?.livemode !== runtime.livemode && !(event.type.startsWith('refund.') && object?.livemode === undefined)) ||
      !/^[A-Za-z0-9_]{5,140}$/.test(object?.id ?? '')) return new Response(null, { status: 400 })
    if (adjustmentEvents.has(event.type)) {
      const path = adjustmentResource(event.type,object.id)
      if (!path || !Number.isSafeInteger(event.created) || event.created<1 || event.created*1000>Date.now()+300000)
        return new Response(null, { status: 400 })
      const latest = await runtime.stripe(path)
      const adjustment = latest && normalizeAdjustment(latest,event.type,object.id,runtime.livemode)
      if (!adjustment) return new Response(null, { status: 400 })
      const intent = await runtime.stripe('payment_intents/' + adjustment.intent)
      if (intent?.id!==adjustment.intent || intent.livemode!==runtime.livemode || intent.currency!=='usd' ||
        intent.status!=='succeeded' || !Number.isSafeInteger(intent.amount_received) || intent.amount_received<adjustment.amount)
        return new Response(null,{status:400})
      if (!uuid.test(intent.metadata?.invoice ?? '') || !uuid.test(intent.metadata?.reservation ?? ''))
        return new Response(null,{status:204})
      const { data,error } = await runtime.db.rpc(runtime.rpcPrefix+'record_adjustment', {
        p_event:event.id,p_account:runtime.account,p_intent:adjustment.intent,p_object:object.id,
        p_state:adjustment.state,p_amount:adjustment.amount,p_created:new Date(event.created*1000).toISOString(),
      })
      return new Response(null, { status: error || data==='awaiting_payment' ? 503 : 204 })
    }
    let kind = eventKinds[event.type]
    const isSession = event.type.startsWith('checkout.session.')
    if (isSession && (!runtime.sessionPattern.test(object.id) || object.object !== 'checkout.session' || object.mode !== 'payment'))
      return new Response(null, { status: 400 })
    if (kind === 'pending' && object.payment_status === 'paid') kind = 'paid'
    if (kind === 'paid') {
      if (object.status !== 'complete' || object.payment_status !== 'paid' ||
        typeof object.payment_intent !== 'string' || !stripePaymentIntent.test(object.payment_intent))
        return new Response(null, { status: 400 })
      const intent = await runtime.stripe('payment_intents/' + object.payment_intent)
      if (intent?.id !== object.payment_intent || intent.livemode !== runtime.livemode || intent.status !== 'succeeded' ||
        intent.amount_received !== object.amount_total || intent.currency !== object.currency ||
        intent.metadata?.invoice !== object.metadata?.invoice || intent.metadata?.reservation !== object.metadata?.reservation)
        return new Response(null, { status: 400 })
    }
    const metadata = object.metadata
    const amount = isSession ? object.amount_total : (object.amount_refunded ?? object.amount)
    const { error } = await runtime.db.rpc(runtime.rpcPrefix+'record_event', {
      p_event: event.id, p_account: runtime.account, p_kind: kind, p_object: object.id,
      p_checkout: uuid.test(metadata?.reservation ?? '') ? metadata.reservation : null,
      p_invoice: uuid.test(metadata?.invoice ?? '') ? metadata.invoice : null,
      p_intent: stripePaymentIntent.test(object.payment_intent ?? '') ? object.payment_intent : null,
      p_amount: Number.isSafeInteger(amount) && amount >= 0 ? amount : null,
      p_currency: typeof object.currency === 'string' ? object.currency : null,
    })
    return new Response(null, { status: error ? 503 : 204 })
  } catch { return new Response(null, { status: 503 }) }
} }

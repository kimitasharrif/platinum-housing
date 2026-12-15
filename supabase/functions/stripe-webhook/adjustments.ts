import { stripePaymentIntent } from '../_shared/stripe.ts'

export const adjustmentEvents = new Set([
  'refund.created','refund.updated','refund.failed',
  'charge.dispute.created','charge.dispute.updated','charge.dispute.closed',
  'charge.dispute.funds_withdrawn','charge.dispute.funds_reinstated',
])

const states = {
  refund: new Set(['pending','requires_action','succeeded','failed','canceled']),
  dispute: new Set(['warning_needs_response','warning_under_review','warning_closed','needs_response','under_review',
    'appeal_needs_response','appeal_under_review','won','lost','prevented']),
}

export function adjustmentResource(eventType: string, id: string) {
  if (eventType.startsWith('refund.') && /^re_[A-Za-z0-9]{4,100}$/.test(id)) return 'refunds/' + id
  if (eventType.startsWith('charge.dispute.') && /^(du|dp)_[A-Za-z0-9]{4,100}$/.test(id)) return 'disputes/' + id
  return null
}

export function normalizeAdjustment(value: Record<string, unknown>, eventType: string, id: string, livemode = false) {
  const kind = eventType.startsWith('refund.') ? 'refund' : 'dispute'
  if (!adjustmentResource(eventType,id) || value.object!==kind || value.id!==id ||
    (kind==='dispute' ? value.livemode!==livemode : value.livemode!==undefined && value.livemode!==livemode) ||
    value.currency!=='usd' || typeof value.status!=='string' || !states[kind].has(value.status) ||
    typeof value.payment_intent!=='string' || !stripePaymentIntent.test(value.payment_intent) ||
    typeof value.amount!=='number' || !Number.isSafeInteger(value.amount) || value.amount<1 || value.amount>99999999) return null
  return { intent:value.payment_intent,state:value.status,amount:value.amount }
}

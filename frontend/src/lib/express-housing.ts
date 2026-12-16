export const expressStages: Record<string,string> = {
  pending_review:'Pending review', awaiting_availability:'Awaiting availability confirmation', available:'Available',
  unavailable:'Unavailable', prepared:'Quotation prepared', quotation_published:'Quotation published', approved:'Approved', awaiting_payment:'Awaiting payment',
  partially_paid:'Partially paid', paid:'Paid', cancelled:'Cancelled', expired:'Expired',
}

export const serviceOfferSettingsPath = '/admin/settings#service-offer-policy'

export function offerApprovalReasons(blockers: string[] | undefined) {
  const messages: Record<string, string> = {
    offer_policy_disabled: 'Service offer approval is switched off.',
    billing_policy_missing: 'There is no approved billing policy with service terms.',
    online_payment_not_ready: 'Online payments must be enabled for the approved terms version, or an authorized manual payment method must be configured.',
    terms_version_mismatch: 'The offer policy and billing policy use different terms versions.',
    refund_terms_missing: 'The billing policy needs approved refund conditions.',
  }
  return blockers?.length ? blockers.map(code => messages[code] ?? 'The service offer policy needs review.') :
    ['The service offer policy is unavailable or needs review.']
}

export type ExpressProgress = {
  screening_id: string; reference: string; screening_status: string; case_id: string | null; quote_id: string | null
  invoice_id: string | null; availability: string; stage: string; invitation: string; payment_open: boolean
  expires_at: string | null; total_cents: number | null; verified_cents: number; checkout_state: string | null
}

export const housingTypeLabels: Record<string,string> = {
  studio:'Studio / one-bedroom', larger:'Two-bedroom or larger', house:'Single-family home', other:'Other',
}

export const paymentStates: Record<string,string> = {
  pending:'Pending', pending_configuration:'Payment Pending Configuration', unpaid:'Unpaid', partially_paid:'Partially Paid', paid:'Paid', cancelled:'Cancelled', expired:'Expired',
}

export function reviewPaymentLabel(stage?: string) {
  if (stage==='prepared' || stage==='quotation_published') return paymentStates.pending_configuration
  if (stage==='approved' || stage==='awaiting_payment') return paymentStates.unpaid
  return paymentStates[stage??'pending']??paymentStates.pending
}

export type ExpressPrice = {
  original_cents?: number; discount_cents?: number; approved_housing_type?: string; payment_status?: string
}

export type ExpressCustomerReview = ExpressProgress & ExpressPrice & {
  customer_id: string; screening_version: number; housing_type: string | null; bedrooms: number; budget_cents: number
  city_or_area: string; region: string | null; move_timeframe: string; desired_move_on: string | null
  prior_evictions: boolean; verifiable_income: boolean; funds_status: string; notes: string | null; base_code: string | null
  quote_version: number | null; quote_status: string | null; property_id: string | null
  offer_kind: 'catalog' | 'property_linked' | null; service_override_reason: string | null
  availability_confirmed_at: string | null; availability_checked_by: string | null
  discount_kind: 'none' | 'fixed' | 'percent' | null; discount_value: number | null; discount_reason: string | null
  discount_entered_by: string | null; discount_published_at: string | null
  services: {id: string; label: string; kind: 'base' | 'addon'; cents: number}[]
}

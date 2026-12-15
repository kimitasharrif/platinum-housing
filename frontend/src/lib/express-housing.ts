export const expressStages: Record<string,string> = {
  pending_review:'Pending review', awaiting_availability:'Awaiting availability confirmation', available:'Housing available',
  unavailable:'Housing unavailable', approved:'Approved', awaiting_payment:'Awaiting payment',
  partially_paid:'Partially paid', paid:'Paid', cancelled:'Cancelled', expired:'Expired',
}

export type ExpressProgress = {
  screening_id: string; reference: string; screening_status: string; case_id: string | null; quote_id: string | null
  invoice_id: string | null; availability: string; stage: string; invitation: string; payment_open: boolean
  expires_at: string | null; total_cents: number | null; verified_cents: number; checkout_state: string | null
}

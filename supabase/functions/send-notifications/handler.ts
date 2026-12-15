import { createHash, timingSafeEqual } from 'node:crypto'
import type { Mail } from './providers.ts'

const subjects = {
  screening_received: 'New screening request',
  screening_reviewed: 'Screening update',
  housing_opportunity: 'Housing opportunity update',
  quote_published: 'New service quotation',
  quote_accepted: 'Service quotation update',
  invoice_issued: 'New service invoice',
  payment_recorded: 'Service payment received for review',
  payment_verified: 'Service payment verified',
  payment_adjusted: 'Service payment status changed',
  invoice_paid: 'Service payment update',
  application_available: 'Rental application available',
  application_information_requested: 'Action requested for your rental application',
  application_status_updated: 'Rental application update',
  application_landlord_decision: 'Rental application decision available',
  delivery_test: 'Email delivery test',
  service_offer_reminder: 'Service offer payment reminder',
  service_booking_confirmed: 'Housing assistance booking confirmed',
  service_offer_expired: 'Housing assistance offer expired',
  service_refund_confirmed: 'Service fee refund confirmed',
} as const

type Kind = keyof typeof subjects
type Item = { id: string; email: string; kind: Kind; lease_token: string }
type Outcome = { status: 'sent' | 'retry' | 'failed'; providerId?: string }
type Dependencies = {
  workerSecret: string
  siteOrigin: string
  claim: () => Promise<Item[]>
  send: (input: Mail) => Promise<Outcome>
  finish: (item: Item, outcome: Outcome) => Promise<boolean>
  checkReminder?: (item: Item) => Promise<'current' | 'cancelled' | 'retry'>
  checkConfirmation?: (item: Item) => Promise<{state:'current';email:string} | {state:'cancelled'|'retry'}>
}

const confirmations = {
  service_booking_confirmed: 'Your housing assistance service booking is confirmed. Sign in to see your booking and payment details. The landlord makes the rental decision.',
  service_offer_expired: 'Your housing assistance offer has expired. Sign in for the latest update and contact the housing team if you need assistance.',
  service_refund_confirmed: 'A refund on your housing assistance service fee has been confirmed. Sign in to review your invoice and payment activity.',
}
const digest = (value: string) => createHash('sha256').update(value).digest()
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i
const email = /^[^\s@]+@[^\s@]+\.[^\s@]+$/
const escape = (value: string) => value.replaceAll('&','&amp;').replaceAll('<','&lt;')
  .replaceAll('>','&gt;').replaceAll('"','&quot;').replaceAll("'",'&#39;')

export function createEmailWorker(dependencies: Dependencies) {
  const expected = digest('Bearer ' + dependencies.workerSecret)
  const respond = (status: number, body: object) => Response.json(body, { status, headers: { 'Cache-Control': 'no-store' } })
  return async (request: Request) => {
    if (request.method !== 'POST') return respond(405, { error: 'Method unavailable' })
    const credentials = request.headers.get('Authorization') ?? ''
    if (!timingSafeEqual(expected, digest(credentials))) return respond(403, { error: 'Access denied' })
    try {
      const items = await dependencies.claim()
      const outcomes = await Promise.all(items.map(async item => {
        if (!uuid.test(item.id) || !uuid.test(item.lease_token) || !Object.hasOwn(subjects, item.kind) ||
          !email.test(item.email) || item.email.length>254) return false
        if (item.kind === 'service_offer_reminder') {
          const readiness = await dependencies.checkReminder?.(item) ?? 'retry'
          if (readiness === 'cancelled') return true
          if (readiness === 'retry') return dependencies.finish(item, { status: 'retry' })
        }
        let recipient = item.email
        const confirmation = Object.hasOwn(confirmations,item.kind) ? confirmations[item.kind as keyof typeof confirmations] : undefined
        if (confirmation) {
          const readiness = await dependencies.checkConfirmation?.(item) ?? {state:'retry'}
          if (readiness.state==='cancelled') return true
          if (readiness.state!=='current' || readiness.email.length>254 || !email.test(readiness.email))
            return dependencies.finish(item,{status:'retry'})
          recipient = readiness.email
        }
        const subject = subjects[item.kind]
        const route = item.kind === 'screening_received' ? '/admin/login' : '/portal/login'
        const url=dependencies.siteOrigin+route
        const message=confirmation ?? 'There is an update from Platinum Housing Solutions. Sign in to view it securely.'
        const outcome = await dependencies.send({
          to: recipient, subject: 'Platinum Housing Solutions: ' + subject,
          text: message+'\n\n'+url,
          html: '<div style="font-family:Arial,sans-serif;color:#0B1F3B"><div style="padding:16px;background:#0B1F3B;color:#fff;border-bottom:4px solid #D4AF6B">Platinum Housing Solutions</div>'
            + '<h1>'+escape(subject)+'</h1><p>'+escape(message)+'</p><p><a href="'+escape(url)+'">Sign in to view the update</a></p></div>',
          idempotencyKey: 'phs-notification-' + item.id,
        }).catch(() => ({ status: 'retry' as const }))
        return dependencies.finish(item, outcome)
      }))
      return respond(200, { claimed: items.length, finalized: outcomes.filter(Boolean).length })
    } catch {
      return respond(503, { error: 'Delivery unavailable' })
    }
  }
}

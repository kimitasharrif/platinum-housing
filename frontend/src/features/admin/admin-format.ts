import { parseMoney } from '../screening/screening.validation.ts'

const labels: Record<string, string> = {
  submitted: 'Pending', in_review: 'Under review', needs_clarification: 'Clarification required', reviewed: 'Case ready',
  withdrawn: 'Withdrawn', closed: 'Closed', open: 'Open', searching: 'Searching', matched: 'Matched',
  assisting: 'Assisting', completed: 'Completed', provisional: 'Provisional', active: 'Active', inactive: 'Inactive',
  case_ready: 'Case ready', close: 'Closed after review', note: 'Internal note',
  'screening.begin': 'Review started', 'screening.review': 'Review recorded', 'screening.assign': 'Screening assigned',
  'screening.note': 'Screening note added', 'screening.withdraw': 'Screening withdrawn', 'case.create': 'Case opened',
  'case.note': 'Case note added', 'case.next_step': 'Next step updated', 'case.assign': 'Case assigned',
  'case.transition': 'Case status changed', 'customer.update': 'Contact information updated', 'customer.note': 'Customer note added',
  'settings.update': 'Setting updated', 'catalog.update': 'Catalog updated', 'screening.submitted': 'Screening received',
  'staff.role_changed': 'Staff role changed',
  'landlord.save': 'Landlord saved', 'landlord.verify': 'Landlord verified',
  'property.save': 'Property saved', 'property.verify': 'Availability verified', 'property.withdraw': 'Property withdrawn',
  'match.create': 'Match proposed', 'match.changed': 'Match status changed',
  'quote.draft': 'Quotation drafted', 'quote.publish': 'Quotation published', 'quote.accepted': 'Quotation accepted',
  'payment.record': 'Payment recorded', 'payment.review': 'Payment reviewed',
  'customer.invite_prepared': 'Portal invitation prepared',
  quotation_published: 'Published quotation', quotation_withdrawn: 'Quotation withdrawn',
  quote_published: 'Quotation available', quote_superseded: 'Quotation withdrawn', invoice_issued: 'Invoice available',
  invoice_paid: 'Payment verified', invoice_reopened: 'Invoice balance reopened', part_paid: 'Partially paid',
}
export const statusLabel = (value: string) => labels[value] ?? value.replaceAll('_', ' ')
const currencyFormat = new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD' })
const dateTimeFormat = new Intl.DateTimeFormat('en-US', { dateStyle: 'medium', timeStyle: 'short' })
export const dollars = (minor: number) => currencyFormat.format(minor / 100)
export const dateTime = (value: string) => dateTimeFormat.format(new Date(value))
export function formText(form: FormData, name: string) { return String(form.get(name) ?? '').trim() }

export function usdCents(value: string) {
  const cents = parseMoney(value)
  if (!Number.isSafeInteger(cents)) throw new Error('Enter a valid USD amount')
  return cents
}

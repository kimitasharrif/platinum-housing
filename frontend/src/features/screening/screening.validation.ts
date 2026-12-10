import type { ScreeningPayload } from './screening.types'

export const stateLabels: Record<string, string> = {
  AL: 'Alabama', AK: 'Alaska', AZ: 'Arizona', AR: 'Arkansas', CA: 'California', CO: 'Colorado', CT: 'Connecticut',
  DE: 'Delaware', DC: 'District of Columbia', FL: 'Florida', GA: 'Georgia', HI: 'Hawaii', ID: 'Idaho',
  IL: 'Illinois', IN: 'Indiana', IA: 'Iowa', KS: 'Kansas', KY: 'Kentucky', LA: 'Louisiana', ME: 'Maine',
  MD: 'Maryland', MA: 'Massachusetts', MI: 'Michigan', MN: 'Minnesota', MS: 'Mississippi', MO: 'Missouri',
  MT: 'Montana', NE: 'Nebraska', NV: 'Nevada', NH: 'New Hampshire', NJ: 'New Jersey', NM: 'New Mexico',
  NY: 'New York', NC: 'North Carolina', ND: 'North Dakota', OH: 'Ohio', OK: 'Oklahoma', OR: 'Oregon',
  PA: 'Pennsylvania', RI: 'Rhode Island', SC: 'South Carolina', SD: 'South Dakota', TN: 'Tennessee',
  TX: 'Texas', UT: 'Utah', VT: 'Vermont', VA: 'Virginia', WA: 'Washington', WV: 'West Virginia', WI: 'Wisconsin', WY: 'Wyoming',
}

export const moveTimes = { asap: 'As soon as possible', '30_days': 'Within 30 days', '60_days': 'Within 60 days', '90_plus': '90 days or more', flexible: 'Flexible' }
export type ScreeningErrors = Record<string, string>
export const todayUtc = () => new Date().toISOString().slice(0, 10)

export function normalizePhone(input: string) {
  const trimmed = input.trim()
  const digits = trimmed.replace(/\D/g, '')
  if (!trimmed || !/^\+?[\d().\s-]+$/.test(trimmed)) return ''
  if (!trimmed.startsWith('+') && digits.length === 10) return '+1' + digits
  return '+' + digits
}

export function parseMoney(input: string) {
  if (!/^\d{1,7}(?:\.\d{1,2})?$/.test(input.trim())) return NaN
  const [whole, fraction = ''] = input.trim().split('.')
  return Number(whole) * 100 + Number(fraction.padEnd(2, '0'))
}

export function readScreening(form: FormData, noticeVersion: string, live: boolean, today = todayUtc()) {
  const get = (name: string) => String(form.get(name) ?? '').trim()
  const errors: ScreeningErrors = {}
  const phoneInput = get('phone')
  const phone = normalizePhone(phoneInput)
  const budgetCents = parseMoney(get('budgetCents'))
  const bedroomsInput = get('bedrooms')
  const bedrooms = Number(bedroomsInput)
  const eviction = get('priorEvictions')
  const income = get('verifiableIncome')
  const preference = get('preference')
  const email = get('email').toLowerCase()
  const state = get('state')
  const housingType = get('housingType')
  const desiredMoveOn = get('desiredMoveOn')
  const firstName = get('firstName')
  const lastName = get('lastName')
  const cityOrArea = get('cityOrArea')
  const moveTimeframe = get('moveTimeframe')
  const fundsStatus = get('fundsStatus')
  const notes = get('notes')
  const privacyAcknowledged = form.has('privacyAcknowledged')
  if (!firstName || firstName.length > 80) errors.firstName = 'Enter your first name.'
  if (!lastName || lastName.length > 80) errors.lastName = 'Enter your last name.'
  if ((email || preference === 'email') && (email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email))) errors.email = 'Enter an email address.'
  if ((phoneInput || preference === 'phone' || preference === 'sms') && !/^\+[1-9]\d{9,14}$/.test(phone)) errors.phone = 'Enter a valid phone number.'
  if (!['email', 'phone', 'sms'].includes(preference)) errors.preference = 'Choose your preferred contact method.'
  if (!['yes', 'no'].includes(eviction)) errors.priorEvictions = 'Choose yes or no.'
  if (!['yes', 'no'].includes(income)) errors.verifiableIncome = 'Choose yes or no.'
  if (!Number.isInteger(budgetCents) || budgetCents < 1 || budgetCents > 100_000_000) errors.budgetCents = 'Enter a valid monthly rental budget.'
  if (!/^\d{1,2}$/.test(bedroomsInput) || bedrooms > 20) errors.bedrooms = 'Choose a bedroom count from zero to twenty.'
  if (!cityOrArea || cityOrArea.length > 100) errors.cityOrArea = 'Enter your preferred city or area.'
  if (state && !Object.hasOwn(stateLabels, state)) errors.state = 'Choose a valid state.'
  if (housingType && !['studio', 'larger', 'house', 'other'].includes(housingType)) errors.housingType = 'Choose a valid housing type.'
  if (!Object.hasOwn(moveTimes, moveTimeframe)) errors.moveTimeframe = 'Choose a timeframe.'
  if (desiredMoveOn) {
    const date = new Date(desiredMoveOn)
    if (!/^\d{4}-\d{2}-\d{2}$/.test(desiredMoveOn) || !Number.isFinite(date.getTime())
      || date.toISOString().slice(0, 10) !== desiredMoveOn || desiredMoveOn < today) errors.desiredMoveOn = 'Choose today or a future date.'
  }
  if (!['yes', 'no', 'partial'].includes(fundsStatus)) errors.fundsStatus = 'Choose yes, no, or partially.'
  if (notes.length > 800 || /\b\d{3}-\d{2}-\d{4}\b/.test(notes)) errors.notes = 'Keep notes brief and remove any identity numbers.'
  if (live && !privacyAcknowledged) errors.privacyAcknowledged = 'Acknowledge the privacy notice to continue.'

  const payload: ScreeningPayload = {
    firstName, lastName, email: email || undefined, phone: phone || undefined, preference,
    priorEvictions: eviction === 'yes', verifiableIncome: income === 'yes', budgetCents, bedrooms,
    cityOrArea, state: state || undefined, housingType: housingType || undefined, moveTimeframe,
    desiredMoveOn: desiredMoveOn || undefined, fundsStatus, notes: notes || undefined, noticeVersion, privacyAcknowledged,
  }
  return { errors, payload }
}

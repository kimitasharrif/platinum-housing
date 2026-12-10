const states = new Set('AL AK AZ AR CA CO CT DE DC FL GA HI ID IL IN IA KS KY LA ME MD MA MI MN MS MO MT NE NV NH NJ NM NY NC ND OH OK OR PA RI SC SD TN TX UT VT VA WA WV WI WY'.split(' '))
const moveTimes = new Set(['asap', '30_days', '60_days', '90_plus', 'flexible'])
const allowed = new Set(['firstName', 'lastName', 'email', 'phone', 'preference', 'priorEvictions', 'verifiableIncome',
  'budgetCents', 'bedrooms', 'cityOrArea', 'moveTimeframe', 'fundsStatus', 'state', 'housingType', 'desiredMoveOn',
  'notes', 'noticeVersion', 'privacyAcknowledged', 'captchaToken'])

export const keyPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i
export function parseScreening(body: unknown, notice: string, day: string) {
  const errors: Record<string, string> = Object.create(null)
  if (!body || typeof body !== 'object' || Array.isArray(body) || Object.keys(body).some((key) => !allowed.has(key))) {
    return { errors: { form: 'The inquiry contains an unsupported field.' } }
  }
  const data = body as Record<string, unknown>
  function string(key: string, max: number, required = false) {
    const value = data[key]
    const normalized = typeof value === 'string' ? value.trim() : ''
    if ((value != null && typeof value !== 'string') || normalized.length > max || (required && !normalized)
      || /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/.test(normalized)) errors[key] = 'Enter a valid value.'
    return normalized || null
  }

  const firstName = string('firstName', 80, true)
  const lastName = string('lastName', 80, true)
  const email = string('email', 254)?.toLowerCase() ?? null
  const phone = string('phone', 16)
  const preference = string('preference', 10, true)
  const cityOrArea = string('cityOrArea', 100, true)
  const state = string('state', 2)
  const housingType = string('housingType', 15)
  const moveTimeframe = string('moveTimeframe', 15, true)
  const desiredMoveOn = string('desiredMoveOn', 10)
  const fundsStatus = string('fundsStatus', 10, true)
  const notes = string('notes', 800)
  const captcha = string('captchaToken', 2048, true)
  if ((email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) || (!email && preference === 'email')) errors.email = 'Enter a valid email address.'
  if ((phone && !/^\+[1-9]\d{9,14}$/.test(phone)) || (!phone && (preference === 'phone' || preference === 'sms'))) errors.phone = 'Enter a valid phone number.'
  if (!preference || !['email', 'phone', 'sms'].includes(preference)) errors.preference = 'Choose a contact method.'
  if (typeof data.priorEvictions !== 'boolean') errors.priorEvictions = 'Choose yes or no.'
  if (typeof data.verifiableIncome !== 'boolean') errors.verifiableIncome = 'Choose yes or no.'
  if (!Number.isInteger(data.budgetCents) || Number(data.budgetCents) < 1 || Number(data.budgetCents) > 100_000_000) {
    errors.budgetCents = 'Enter a monthly budget between $0.01 and $1,000,000.'
  }
  if (!Number.isInteger(data.bedrooms) || Number(data.bedrooms) < 0 || Number(data.bedrooms) > 20) errors.bedrooms = 'Choose a bedroom count from zero to twenty.'
  if (state && !states.has(state)) errors.state = 'Choose a valid state.'
  if (housingType && !['studio', 'larger', 'house', 'other'].includes(housingType)) errors.housingType = 'Choose a valid housing type.'
  if (!moveTimeframe || !moveTimes.has(moveTimeframe)) errors.moveTimeframe = 'Choose a move-in timeframe.'
  if (desiredMoveOn) {
    const date = new Date(desiredMoveOn)
    if (!/^\d{4}-\d{2}-\d{2}$/.test(desiredMoveOn) || !Number.isFinite(date.getTime())
      || date.toISOString().slice(0, 10) !== desiredMoveOn || desiredMoveOn < day) errors.desiredMoveOn = 'Choose today or a future date.'
  }
  if (!fundsStatus || !['yes', 'no', 'partial'].includes(fundsStatus)) errors.fundsStatus = 'Choose yes, no, or partially.'
  if (notes && /\b\d{3}-\d{2}-\d{4}\b/.test(notes)) errors.notes = 'Remove identity numbers from the notes.'
  if (data.noticeVersion !== notice || data.privacyAcknowledged !== true) errors.privacyAcknowledged = 'Review and acknowledge the current privacy notice.'
  if (Object.keys(errors).length || !captcha) return { errors }
  return {
    captcha, destination: preference === 'email' ? email! : phone!,
    payload: { firstName, lastName, email, phone, preference, priorEvictions: data.priorEvictions,
      verifiableIncome: data.verifiableIncome, budgetCents: data.budgetCents, bedrooms: data.bedrooms,
      cityOrArea, state, housingType, moveTimeframe, desiredMoveOn, fundsStatus, notes, noticeVersion: notice, privacyAcknowledged: true },
  }
}

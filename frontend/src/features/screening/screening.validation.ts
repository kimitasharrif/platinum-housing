import { housing } from '../../data/housing'
import { situations } from '../../data/services'
import type { Inquiry, InquiryErrors } from './screening.types'

const keys = ['fullName', 'email', 'phone', 'city', 'state', 'housingType', 'budget', 'moveIn', 'challenge', 'notes'] as const

export const stateLabels: Record<string, string> = {
  AL: 'Alabama', AK: 'Alaska', AZ: 'Arizona', AR: 'Arkansas', CA: 'California', CO: 'Colorado', CT: 'Connecticut',
  DE: 'Delaware', DC: 'District of Columbia', FL: 'Florida', GA: 'Georgia', HI: 'Hawaii', ID: 'Idaho',
  IL: 'Illinois', IN: 'Indiana', IA: 'Iowa', KS: 'Kansas', KY: 'Kentucky', LA: 'Louisiana', ME: 'Maine',
  MD: 'Maryland', MA: 'Massachusetts', MI: 'Michigan', MN: 'Minnesota', MS: 'Mississippi', MO: 'Missouri',
  MT: 'Montana', NE: 'Nebraska', NV: 'Nevada', NH: 'New Hampshire', NJ: 'New Jersey', NM: 'New Mexico',
  NY: 'New York', NC: 'North Carolina', ND: 'North Dakota', OH: 'Ohio', OK: 'Oklahoma', OR: 'Oregon',
  PA: 'Pennsylvania', RI: 'Rhode Island', SC: 'South Carolina', SD: 'South Dakota', TN: 'Tennessee',
  TX: 'Texas', UT: 'Utah', VT: 'Vermont', VA: 'Virginia', WA: 'Washington', WV: 'West Virginia', WI: 'Wisconsin',
  WY: 'Wyoming',
}
export const states = Object.keys(stateLabels)

export function readInquiry(data: FormData): Inquiry {
  return Object.fromEntries(keys.map((key) => [key, String(data.get(key) ?? '').trim()])) as Inquiry
}

export function validateInquiry(inquiry: Inquiry, today: string): InquiryErrors {
  const errors: InquiryErrors = {}
  const phoneDigits = inquiry.phone.replace(/\D/g, '')
  if (!inquiry.fullName) errors.fullName = 'Enter your full name.'
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(inquiry.email)) errors.email = 'Enter a valid email address.'
  if (!/^[+\d().\s-]+$/.test(inquiry.phone) || phoneDigits.length < 10 || phoneDigits.length > 15) {
    errors.phone = 'Enter a phone number with 10 to 15 digits.'
  }
  if (!inquiry.city) errors.city = 'Enter your preferred city.'
  if (!states.includes(inquiry.state)) errors.state = 'Select your preferred state.'
  if (!housing.some(({ id }) => id === inquiry.housingType)) errors.housingType = 'Select a housing type.'
  if (!Number.isFinite(Number(inquiry.budget)) || Number(inquiry.budget) <= 0) errors.budget = 'Enter a monthly rental budget greater than $0.'
  if (!/^\d{4}-\d{2}-\d{2}$/.test(inquiry.moveIn) || inquiry.moveIn < today) errors.moveIn = 'Choose today or a future move-in date.'
  if (!situations.some(({ id }) => id === inquiry.challenge)) errors.challenge = 'Select your primary housing challenge.'
  return errors
}

export function getLocalDate() {
  const now = new Date()
  const month = String(now.getMonth() + 1).padStart(2, '0')
  const day = String(now.getDate()).padStart(2, '0')
  return now.getFullYear() + '-' + month + '-' + day
}

import type { HousingType } from '../../data/housing'

export type OpenScreening = (trigger: HTMLElement, housingType?: HousingType) => void

export type ScreeningPayload = {
  firstName: string
  lastName: string
  email?: string
  phone?: string
  preference: string
  priorEvictions: boolean
  verifiableIncome: boolean
  budgetCents: number
  bedrooms: number
  cityOrArea: string
  state?: string
  housingType?: string
  moveTimeframe: string
  desiredMoveOn?: string
  fundsStatus: string
  notes?: string
  noticeVersion: string
  privacyAcknowledged: boolean
}

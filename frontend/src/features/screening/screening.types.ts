import type { HousingType } from '../../data/housing'

export type OpenScreening = (trigger: HTMLElement, housingType?: HousingType) => void

export type Inquiry = {
  fullName: string
  email: string
  phone: string
  city: string
  state: string
  housingType: string
  budget: string
  moveIn: string
  challenge: string
  notes: string
}

export type InquiryErrors = Partial<Record<keyof Inquiry, string>>

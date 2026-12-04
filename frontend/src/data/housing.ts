import { Building2, House, LayoutGrid } from 'lucide-react'

export const housing = [
  {
    id: 'studio', name: 'Studio & One-Bedroom Apartments', feeLabel: 'Studio / One-Bedroom', fee: 225, icon: Building2,
    image: '/images/studio.webp', alt: 'Sunlit studio apartment with a compact sofa and breakfast table',
    description: 'Explore practical and comfortable housing options for individuals and smaller households.',
  },
  {
    id: 'larger', name: 'Two-Bedroom & Larger Apartments', feeLabel: 'Two-Bedroom or Larger', fee: 300, icon: LayoutGrid,
    image: '/images/larger-apartment.webp', alt: 'Spacious apartment living and dining area with wide windows',
    description: 'Find more space for your household, family or changing lifestyle.',
  },
  {
    id: 'house', name: 'Single-Family Homes', feeLabel: 'Single-Family Homes', fee: 450, icon: House,
    image: '/images/single-family.webp', alt: 'Single-family home with white siding, a covered porch and a planted garden',
    description: "Explore independent residential homes that meet your household's needs.",
  },
] as const

export type HousingType = (typeof housing)[number]['id']

export const additionalFees = [
  { label: 'Previous Evictions', fee: 75 },
  { label: 'Income Verification Assistance', fee: 75 },
] as const

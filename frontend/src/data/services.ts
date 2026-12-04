import { BadgeDollarSign, ClipboardCheck, ClipboardList, CreditCard, FileCheck2, FileX2, HandHeart, House, KeyRound, MapPin, ScanSearch, ShieldCheck, WalletCards } from 'lucide-react'

export const heroTrust = ['No upfront service payment', 'Personalized housing assistance', 'Transparent service pricing']

export const benefits = [
  { label: 'Personalized Screening', icon: ClipboardCheck },
  { label: 'Private Landlord Search', icon: KeyRound },
  { label: 'Reduced Application Guesswork', icon: ScanSearch },
  { label: 'Transparent Service Fees', icon: BadgeDollarSign },
]

export const situations = [
  { id: 'eviction', label: 'Previous Evictions', icon: House },
  { id: 'credit', label: 'Poor Credit History', icon: CreditCard },
  { id: 'denial', label: 'Rental Application Denials', icon: FileX2 },
  { id: 'income', label: 'Income Verification Challenges', icon: WalletCards },
  { id: 'relocation', label: 'Urgent Relocation', icon: MapPin },
  { id: 'general', label: 'General Housing Assistance', icon: HandHeart },
] as const

export const steps = [
  { title: 'Tell Us About Your Situation', description: 'Complete an initial inquiry and share basic information about your housing needs.', icon: ClipboardList },
  { title: 'Personalized Pre-Screening', description: 'We review your rental circumstances, preferences and potential challenges.', icon: ShieldCheck },
  { title: 'Find Suitable Opportunities', description: 'We search for potential rental opportunities and private landlords that may align with your circumstances.', icon: ScanSearch },
  { title: 'Application Guidance', description: 'Once a suitable opportunity is identified and the service terms are agreed upon, we guide you through the next steps.', icon: FileCheck2 },
]

export const differentiators = [
  'Individualized rental situation review',
  'Preliminary screening before pursuing opportunities',
  'Assistance identifying flexible rental options',
  'Transparent service pricing',
  'Respectful and confidential communication',
  'Guidance throughout the housing search',
]

export const commitments = [
  'No upfront service payment',
  'Individualized screening',
  'Honest communication',
  'Respect for your privacy',
  'No CPNs accepted',
]

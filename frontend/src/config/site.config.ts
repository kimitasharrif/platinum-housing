type SiteConfig = {
  name: string
  slogan: string
  contact: {
    email?: string
    phone?: { display: string; href: string }
    serviceArea?: string
    social: readonly { label: string; href: string }[]
  }
  policies: readonly { label: string; href: string }[]
  privacyEmail: string
}

export const siteConfig: SiteConfig = {
  name: 'Platinum Housing Solutions',
  slogan: 'Your Next Home. Your Fresh Start.',
  contact: { social: [] },
  privacyEmail: 'kimitasharrif@gmail.com',
  policies: [{ label: 'Privacy policy', href: '/privacy-policy' }],
}

export const navigation = [
  { label: 'Home', href: '#home' },
  { label: 'About Us', href: '#about' },
  { label: 'How It Works', href: '#how-it-works' },
  { label: 'Housing Solutions', href: '#housing-solutions' },
  { label: 'Pricing', href: '#pricing' },
  { label: 'FAQ', href: '#faq' },
  { label: 'Contact', href: '#contact' },
] as const

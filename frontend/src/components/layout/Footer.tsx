import { Mail, MapPin, Phone } from 'lucide-react'
import { navigation, siteConfig } from '../../config/site.config'
import type { OpenScreening } from '../../features/screening/screening.types'

const copyrightYear = new Date().getFullYear()

export function Footer({ onScreen }: { onScreen: OpenScreening }) {
  const { name, slogan, contact, policies } = siteConfig
  const hasContact = Boolean(contact.email || contact.phone || contact.serviceArea || contact.social.length)

  return (
    <footer id="contact" tabIndex={-1} className="bg-deep-navy text-white">
      <div className="shell">
        <div className="grid grid-cols-2 gap-x-5 gap-y-8 py-12 sm:gap-x-10 md:py-16 lg:grid-cols-[1.7fr_0.85fr_1.05fr_1.05fr]">
          <div className="col-span-2 max-w-sm lg:col-span-1">
            <a href="#home" className="brand-link"><img src="/brand/logo-light.svg" alt={name} width="236" height="52" /></a>
            <p className="mt-4 text-sm leading-relaxed text-light-muted">Personalized rental search and application assistance for renters navigating a challenging housing history.</p>
            <p className="mt-5 text-sm font-semibold text-gold-soft">{slogan}</p>
          </div>
          <nav aria-label="Explore" className="footer-links">
            <h2>Explore</h2>
            {navigation.slice(0, 4).map(({ label, href }) => <a key={href} href={href}>{label}</a>)}
          </nav>
          <nav aria-label="Support" className="footer-links">
            <h2>Support</h2>
            <a href="#pricing">Pricing</a>
            <a href="#faq">Frequently Asked Questions</a>
            <button type="button" onClick={(event) => onScreen(event.currentTarget)}>Get Pre-Screened</button>
            <a href="#contact-details">Contact</a>
          </nav>
          <div id="contact-details" tabIndex={-1} className="footer-links col-span-2 lg:col-span-1">
            <h2>Connect</h2>
            {contact.email && <a href={'mailto:' + contact.email}><Mail size={16} aria-hidden="true" />{contact.email}</a>}
            {contact.phone && <a href={'tel:' + contact.phone.href}><Phone size={16} aria-hidden="true" />{contact.phone.display}</a>}
            {contact.serviceArea && <p><MapPin size={16} aria-hidden="true" />{contact.serviceArea}</p>}
            {contact.social.map(({ label, href }) => <a href={href} key={href}>{label}</a>)}
            {!hasContact && <p className="max-w-xs text-sm leading-relaxed">Direct contact details will be posted here once confirmed.</p>}
          </div>
        </div>
        <div className="border-t border-white/15 py-6 text-xs leading-relaxed text-light-muted">
          <div className="flex flex-wrap justify-between gap-x-6 gap-y-3">
            <p>© {copyrightYear} {name}.</p>
            {policies.length > 0 && <nav aria-label="Site policies" className="flex flex-wrap gap-4">
              {policies.map(({ label, href }) => <a key={href} href={href} className="underline-offset-4 hover:underline">{label}</a>)}
            </nav>}
          </div>
          <p className="mt-2">Platinum Housing Solutions provides housing search and application assistance. Rental approval is subject to landlord requirements and availability.</p>
        </div>
      </div>
    </footer>
  )
}

import { Check, CircleHelp, ShieldCheck } from 'lucide-react'
import { Accordion } from '../../components/ui/Accordion'
import { Button } from '../../components/ui/Button'
import { Reveal } from '../../components/ui/Reveal'
import { SectionHeading } from '../../components/ui/SectionHeading'
import { faqs } from '../../data/faq'
import { commitments } from '../../data/services'
import type { OpenScreening } from '../screening/screening.types'

export function CommitmentSection() {
  return (
    <section aria-labelledby="commitment-title" className="architecture-panel section-pad relative isolate bg-deep-navy text-white">
      <div className="shell relative">
        <Reveal className="grid items-center gap-7 lg:grid-cols-[1.25fr_0.75fr] lg:gap-24">
          <SectionHeading id="commitment-title" eyebrow="Our Commitment"
            description="We recognize that rental challenges can make finding a home stressful. Our goal is to provide a more personalized and transparent way to explore your housing options.">
            A Fresh Start Begins With Being Understood.
          </SectionHeading>
          <ul className="grid gap-y-2 border-t border-white/20 pt-4 sm:grid-cols-2 lg:grid-cols-1 lg:border-t-0 lg:border-l lg:pl-9 lg:pt-0">
            {commitments.map((item) => (
              <li className="flex items-center gap-3 py-1 text-sm text-white/90" key={item}>
                <span className="flex size-6 shrink-0 items-center justify-center rounded-full border border-gold/60"><Check size={13} className="text-gold-soft" aria-hidden="true" /></span>
                {item}
              </li>
            ))}
          </ul>
        </Reveal>
      </div>
    </section>
  )
}

export function FAQSection() {
  return (
    <section id="faq" tabIndex={-1} aria-labelledby="faq-title" className="section-pad bg-white">
      <div className="shell grid gap-7 lg:grid-cols-[0.72fr_1.28fr] lg:gap-18">
        <Reveal>
          <span className="icon-tile mb-5 size-12"><CircleHelp size={24} aria-hidden="true" /></span>
          <SectionHeading id="faq-title">Frequently Asked Questions</SectionHeading>
        </Reveal>
        <Accordion items={faqs} />
      </div>
    </section>
  )
}

export function FinalCTASection({ onScreen }: { onScreen: OpenScreening }) {
  return (
    <section aria-labelledby="final-cta-title" className="bg-white pb-[var(--section-space)]">
      <div className="shell">
        <Reveal className="architecture-panel relative isolate rounded-photo border border-line bg-cream px-5 py-10 text-center sm:px-10 sm:py-15">
          <div className="relative mx-auto max-w-xl">
            <SectionHeading id="final-cta-title"
              description="Tell us about your housing needs. We'll help you understand your next steps and explore potential rental opportunities.">
              Ready to Take the Next Step?
            </SectionHeading>
            <div className="mt-7 flex flex-wrap justify-center gap-3">
              <Button variant="navy" arrow onClick={(event) => onScreen(event.currentTarget)}>Get Pre-Screened Today</Button>
              <Button variant="outline" href="#contact-details">Contact Our Team</Button>
            </div>
            <p className="mt-5 flex items-start justify-center gap-2 text-xs leading-relaxed text-muted">
              <ShieldCheck className="size-4 shrink-0 text-bronze" aria-hidden="true" />No upfront service payment. Screening comes first.
            </p>
          </div>
        </Reveal>
      </div>
    </section>
  )
}

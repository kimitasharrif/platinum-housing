import { Info, ShieldCheck } from 'lucide-react'
import { Button } from '../../components/ui/Button'
import { Reveal } from '../../components/ui/Reveal'
import { SectionHeading } from '../../components/ui/SectionHeading'
import { additionalFees, housing } from '../../data/housing'
import { steps } from '../../data/services'
import type { OpenScreening } from '../screening/screening.types'

export function HowItWorksSection() {
  return (
    <section id="how-it-works" tabIndex={-1} aria-labelledby="process-title" className="section-pad bg-cream">
      <div className="shell">
        <Reveal>
          <SectionHeading id="process-title" eyebrow="A Simpler Housing Journey" centered>Four Steps Toward Your Next Home</SectionHeading>
        </Reveal>
        <Reveal>
          <ol className="process-grid mt-9 grid gap-4 sm:mt-12 lg:grid-cols-4 lg:gap-7">
            {steps.map(({ title, description, icon: Icon }, index) => (
              <li className="process-step relative grid grid-cols-[3rem_1fr] gap-x-4 lg:block" key={title}>
                <div className="relative z-10 flex size-12 items-center justify-center rounded-full border border-gold bg-white text-navy lg:mb-5 lg:size-15">
                  <Icon size={24} aria-hidden="true" />
                </div>
                <div className="pb-2 lg:pb-0">
                  <p className="mb-1.5 text-[0.66rem] font-bold tracking-[0.14em] text-bronze uppercase">Step {String(index + 1).padStart(2, '0')}</p>
                  <h3 className="font-heading text-[1.03rem] leading-snug font-bold text-navy lg:text-lg">{title}</h3>
                  <p className="mt-2 text-sm leading-[1.75] text-muted">{description}</p>
                </div>
              </li>
            ))}
          </ol>
        </Reveal>
        <p className="mt-7 flex w-fit items-start gap-2.5 rounded-panel border border-line bg-white px-3.5 py-3 text-xs leading-relaxed text-ink sm:mt-9 sm:text-sm lg:mx-auto">
          <Info className="mt-[0.15rem] size-4 shrink-0 text-bronze" aria-hidden="true" />
          Pre-screening does not guarantee rental approval. The property owner or landlord makes the final decision.
        </p>
      </div>
    </section>
  )
}

export function PricingSection({ onScreen }: { onScreen: OpenScreening }) {
  return (
    <section id="pricing" tabIndex={-1} aria-labelledby="pricing-title" className="section-pad bg-cream">
      <div className="shell">
        <Reveal>
          <SectionHeading id="pricing-title" eyebrow="Clear and Straightforward" centered>Professional Assistance. Transparent Pricing.</SectionHeading>
        </Reveal>
        <ul className="mt-8 grid gap-5 md:grid-cols-3 lg:mt-11 lg:gap-7">
          {housing.map(({ id, feeLabel, fee, icon: Icon }) => (
            <li key={id}>
              <Reveal className="flex h-full flex-col rounded-photo border border-line border-t-[3px] border-t-gold bg-white p-6 shadow-card lg:p-8">
                <span className="icon-tile mb-4 size-11"><Icon size={22} aria-hidden="true" /></span>
                <h3 className="font-heading text-base leading-snug font-bold text-navy lg:text-lg">{feeLabel}</h3>
                <p className="mt-4 mb-5 flex flex-wrap items-baseline gap-x-2 gap-y-0.5">
                  <strong className="font-heading text-[2.65rem] leading-none font-extrabold tracking-[-0.06em] text-navy">${fee}</strong>
                  <span className="text-xs text-muted">service fee</span>
                </p>
                <Button className="mt-auto w-full" variant="outline" arrow onClick={(event) => onScreen(event.currentTarget, id)} aria-label={'Get Pre-Screened for ' + feeLabel}>
                  Get Pre-Screened
                </Button>
              </Reveal>
            </li>
          ))}
        </ul>
        <div className="mt-6 grid gap-4 rounded-photo border border-line bg-white p-5 lg:grid-cols-[0.78fr_1.22fr] lg:gap-8 lg:p-7">
          <div>
            <h3 className="font-heading text-[0.95rem] font-bold text-navy">Additional service fees</h3>
            <dl className="mt-2">
              {additionalFees.map(({ label, fee }) => (
                <div className="flex justify-between gap-3 border-b border-line py-2 text-sm last:border-b-0" key={label}>
                  <dt className="text-muted">{label}</dt><dd className="shrink-0 font-semibold text-navy">+${fee}</dd>
                </div>
              ))}
            </dl>
          </div>
          <div className="flex items-start gap-3 border-t border-line pt-4 text-sm leading-[1.7] text-muted lg:border-t-0 lg:border-l lg:pt-0 lg:pl-8">
            <ShieldCheck className="mt-1 size-5 shrink-0 text-bronze" aria-hidden="true" />
            <div>
              <p><strong className="text-navy">Screening is required before payment.</strong> No upfront service payment is collected. Payment is subject to the agreed service terms after a potential rental opportunity has been identified.</p>
              <p className="mt-2">Rental approval is determined by the property owner or landlord.</p>
            </div>
          </div>
        </div>
      </div>
    </section>
  )
}

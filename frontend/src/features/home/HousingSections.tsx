import { ArrowUpRight, Check } from 'lucide-react'
import { Button } from '../../components/ui/Button'
import { ResidentialImage } from '../../components/ui/ResidentialImage'
import { Reveal } from '../../components/ui/Reveal'
import { SectionHeading } from '../../components/ui/SectionHeading'
import { housing } from '../../data/housing'
import { benefits, differentiators, situations } from '../../data/services'
import type { OpenScreening } from '../screening/screening.types'

export function BenefitsStrip() {
  return (
    <section aria-label="Service benefits" className="border-b border-line bg-cream">
      <ul className="shell benefit-grid grid grid-cols-2 sm:py-4 lg:grid-cols-4 lg:py-5">
        {benefits.map(({ label, icon: Icon }) => (
          <li key={label} className="benefit flex items-center gap-2.5 py-4 text-[0.72rem] leading-snug font-semibold text-navy sm:gap-3 sm:text-sm">
            <span className="icon-tile size-9 shrink-0 sm:size-11"><Icon size={20} aria-hidden="true" /></span>
            {label}
          </li>
        ))}
      </ul>
    </section>
  )
}

export function WhoWeHelpSection() {
  return (
    <section id="about" tabIndex={-1} aria-labelledby="about-title" className="section-pad bg-white">
      <div className="shell grid items-center gap-9 lg:grid-cols-[1fr_1.03fr] lg:gap-16 xl:gap-24">
        <Reveal className="order-2 lg:order-1">
          <div className="offset-photo">
            <ResidentialImage src="/images/moving-day.webp" srcSet="/images/moving-day-620.webp 620w, /images/moving-day.webp 1080w"
              sizes="(min-width: 1060px) 580px, (min-width: 64rem) 48vw, 100vw"
              className="aspect-[6/5] rounded-photo" alt="A woman carrying a moving box into a sunlit home" />
          </div>
        </Reveal>
        <Reveal className="order-1 lg:order-2">
          <SectionHeading id="about-title" eyebrow="Housing Without Unnecessary Barriers"
            description="Everyone's housing journey is different. We take time to understand your circumstances and help you explore rental opportunities that may be a better fit.">
            Your Past Doesn't Have to Define Your Next Move.
          </SectionHeading>
          <ul className="mt-6 grid gap-x-5 sm:grid-cols-2 sm:mt-8">
            {situations.map(({ id, label, icon: Icon }) => (
              <li className="flex min-h-13 items-center gap-3 border-b border-line py-2.5 text-sm font-medium text-navy" key={id}>
                <Icon className="size-[1.15rem] shrink-0 text-bronze" aria-hidden="true" />{label}
              </li>
            ))}
          </ul>
        </Reveal>
      </div>
    </section>
  )
}

export function HousingSolutionsSection() {
  return (
    <section id="housing-solutions" tabIndex={-1} aria-labelledby="solutions-title" className="section-pad bg-white">
      <div className="shell">
        <Reveal className="mb-8 flex flex-wrap items-end justify-between gap-4 md:mb-11">
          <SectionHeading id="solutions-title" eyebrow="Housing Categories">Find a Place That Fits Your Life.</SectionHeading>
          <p className="text-xs font-medium text-muted">Illustrative photography.</p>
        </Reveal>
        <ul className="grid gap-6 md:grid-cols-3 lg:gap-7">
          {housing.map(({ id, name, image, alt, description, icon: Icon }) => (
            <li key={id} className="flex">
              <Reveal className="flex w-full flex-col overflow-hidden rounded-photo border border-line bg-white shadow-card">
                <ResidentialImage src={image} srcSet={image.replace('.webp', '-540.webp') + ' 540w, ' + image + ' 820w'}
                  sizes="(min-width: 80rem) 398px, (min-width: 48rem) 33vw, 100vw"
                  alt={alt} className="aspect-[1.65]" />
                <div className="flex flex-1 flex-col items-start p-5 lg:p-6">
                  <Icon className="mb-3 size-6 text-bronze" aria-hidden="true" />
                  <h3 className="font-heading text-lg leading-snug font-bold text-navy lg:text-xl">{name}</h3>
                  <p className="mt-2 mb-4 text-sm leading-[1.75] text-muted">{description}</p>
                  <a href="#pricing" className="mt-auto inline-flex min-h-10 items-center gap-1.5 text-sm font-semibold text-navy underline-offset-4 hover:underline">
                    View pricing<span className="sr-only"> for {name}</span><ArrowUpRight size={16} className="text-bronze" aria-hidden="true" />
                  </a>
                </div>
              </Reveal>
            </li>
          ))}
        </ul>
      </div>
    </section>
  )
}

export function WhyChooseSection({ onScreen }: { onScreen: OpenScreening }) {
  return (
    <section aria-labelledby="why-title" className="relative isolate bg-navy text-white">
      <div className="shell relative grid items-center gap-8 py-[var(--section-space)] lg:grid-cols-[1fr_0.9fr] lg:gap-20">
        <Reveal>
          <SectionHeading id="why-title" eyebrow="Why Choose Platinum"
            description="We believe your housing journey deserves more than a one-size-fits-all approach.">
            More Than a Search. A Better Way Forward.
          </SectionHeading>
          <ul className="mt-5 grid gap-x-6 sm:grid-cols-2 sm:mt-7">
            {differentiators.map((item) => (
              <li key={item} className="flex items-start gap-2.5 border-b border-white/15 py-3 text-[0.8rem] leading-relaxed text-white/90">
                <Check className="mt-0.5 size-4 shrink-0 text-gold-soft" aria-hidden="true" />{item}
              </li>
            ))}
          </ul>
          <Button className="mt-7" arrow onClick={(event) => onScreen(event.currentTarget)}>Start Your Housing Journey</Button>
        </Reveal>
        <Reveal>
          <ResidentialImage className="aspect-[6/5] rounded-photo ring-1 ring-white/20" src="/images/doorway.webp"
            srcSet="/images/doorway-620.webp 620w, /images/doorway.webp 1080w" sizes="(min-width: 75rem) 540px, (min-width: 64rem) 45vw, 100vw"
            alt="A hand holding brass house keys beside a welcoming blue front door" />
        </Reveal>
      </div>
    </section>
  )
}

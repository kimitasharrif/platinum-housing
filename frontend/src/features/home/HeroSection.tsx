import { Check, ChevronDown } from 'lucide-react'
import { Button } from '../../components/ui/Button'
import { ResidentialImage } from '../../components/ui/ResidentialImage'
import { Reveal } from '../../components/ui/Reveal'
import { heroTrust } from '../../data/services'
import type { OpenScreening } from '../screening/screening.types'

export function HeroSection({ onScreen }: { onScreen: OpenScreening }) {
  return (
    <section id="home" aria-labelledby="hero-title" tabIndex={-1} className="hero-surface relative isolate flex flex-col justify-between bg-deep-navy text-white">
      <ResidentialImage
        className="hero-image"
        src="/images/hero.webp"
        srcSet="/images/hero-640.webp 640w, /images/hero-1100.webp 1100w, /images/hero.webp 1536w"
        sizes="100vw"
        priority
        alt="Contemporary American apartment community with warmly lit windows at dusk"
      />
      <div className="hero-overlay" />
      <div className="shell relative flex flex-1 items-center pt-16 pb-14 sm:py-24 lg:pt-[6.6rem] lg:pb-[6.3rem]">
        <Reveal entrance className="w-full max-w-[47rem]">
          <p className="eyebrow mb-6 text-gold-soft sm:mb-7">Second-Chance Housing Solutions</p>
          <h1 id="hero-title" className="hero-title">
            <span className="block">Your Next Home.</span>
            <span className="block text-gold-soft">Your Fresh Start.</span>
          </h1>
          <p className="mt-6 max-w-[clamp(24rem,48vw,34rem)] text-sm leading-[1.85] text-white/90 sm:mt-7 sm:text-base">
            Previous evictions, poor credit or a challenging rental history shouldn't stop you from exploring your housing options. We help you identify suitable rental opportunities and navigate your next move with confidence.
          </p>
          <div className="mt-8 flex flex-wrap gap-3 sm:mt-9">
            <Button arrow onClick={(event) => onScreen(event.currentTarget)}>Get Pre-Screened</Button>
            <Button variant="light" href="#how-it-works">See How It Works<ChevronDown size={16} aria-hidden="true" /></Button>
          </div>
        </Reveal>
      </div>
      <div className="shell relative">
        <div className="flex items-center justify-between gap-4 border-t border-white/25 py-5 sm:py-6">
          <ul className="flex flex-wrap gap-x-7 gap-y-2 text-[0.72rem] text-white/95 sm:text-xs">
            {heroTrust.map((item) => (
              <li className="flex items-center gap-2" key={item}><Check size={15} className="shrink-0 text-gold-soft" aria-hidden="true" />{item}</li>
            ))}
          </ul>
        </div>
      </div>
    </section>
  )
}

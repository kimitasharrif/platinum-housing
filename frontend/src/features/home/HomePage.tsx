import type { OpenScreening } from '../screening/screening.types'
import { HeroSection } from './HeroSection'
import { BenefitsStrip, HousingSolutionsSection, WhoWeHelpSection, WhyChooseSection } from './HousingSections'
import { HowItWorksSection, PricingSection } from './ProcessPricingSections'
import { CommitmentSection, FAQSection, FinalCTASection } from './ClosingSections'

export function HomePage({ onScreen }: { onScreen: OpenScreening }) {
  return (
    <main id="main-content" tabIndex={-1}>
      <HeroSection onScreen={onScreen} />
      <BenefitsStrip />
      <WhoWeHelpSection />
      <HowItWorksSection />
      <HousingSolutionsSection />
      <WhyChooseSection onScreen={onScreen} />
      <PricingSection onScreen={onScreen} />
      <CommitmentSection />
      <FAQSection />
      <FinalCTASection onScreen={onScreen} />
    </main>
  )
}

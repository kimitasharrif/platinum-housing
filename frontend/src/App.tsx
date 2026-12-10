import { lazy, Suspense, useRef, useState } from 'react'
import { LazyMotion, domAnimation } from 'motion/react'
import { AnnouncementBar } from './components/layout/AnnouncementBar'
import { Footer } from './components/layout/Footer'
import { Header } from './components/layout/Header'
import { HomePage } from './features/home/HomePage'
import type { HousingType } from './data/housing'

const ScreeningDialog = lazy(async () => {
  const module = await import('./features/screening/ScreeningDialog')
  return { default: module.ScreeningDialog }
})

export default function App() {
  const [inquiry, setInquiry] = useState<{ request: number; housingType?: HousingType } | null>(null)
  const opener = useRef<HTMLElement | null>(null)

  function openScreening(trigger: HTMLElement, housingType?: HousingType) {
    opener.current = trigger
    setInquiry((previous) => ({ request: (previous?.request ?? 0) + 1, housingType }))
  }

  function closeScreening() {
    const fallback = document.getElementById('mobile-menu-toggle')
    const target = opener.current?.getClientRects().length ? opener.current : fallback
    target?.focus({ preventScroll: true })
    opener.current = null
  }

  return (
    <LazyMotion features={domAnimation} strict>
      <a className="skip-link" href="#main-content">Skip to content</a>
      <AnnouncementBar />
      <Header onScreen={openScreening} />
      <HomePage onScreen={openScreening} />
      <Footer onScreen={openScreening} />
      {inquiry && <Suspense fallback={<p className="sr-only" role="status">Loading screening form…</p>}>
        <ScreeningDialog key={inquiry.request} selected={inquiry.housingType} onClose={closeScreening} />
      </Suspense>}
    </LazyMotion>
  )
}

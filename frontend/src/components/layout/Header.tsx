import { useEffect, useRef, useState } from 'react'
import { Menu, X } from 'lucide-react'
import { navigation, siteConfig } from '../../config/site.config'
import { Button } from '../ui/Button'
import type { OpenScreening } from '../../features/screening/screening.types'

export function Header({ onScreen }: { onScreen: OpenScreening }) {
  const [menuOpen, setMenuOpen] = useState(false)
  const [scrolled, setScrolled] = useState(window.scrollY > 12)
  const [sessionToken, setSessionToken] = useState<string>()
  const [customerToken, setCustomerToken] = useState<string>()
  const toggle = useRef<HTMLButtonElement>(null)
  const firstLink = useRef<HTMLAnchorElement>(null)
  const header = useRef<HTMLElement>(null)
  const signedInCustomer = Boolean(sessionToken && customerToken === sessionToken)
  const accountHref = signedInCustomer ? '/portal' : '/portal/login'
  const accountLabel = signedInCustomer ? 'My Account' : 'Customer Login'

  useEffect(() => {
    let current = true
    let stop: (() => void) | undefined
    void import('../../lib/supabase').then(({supabase}) => {
      if (!current || !supabase) return
      const {data:{subscription}} = supabase.auth.onAuthStateChange((_event, session) => setSessionToken(session?.access_token))
      stop = () => subscription.unsubscribe()
    }).catch(() => undefined)
    return () => { current = false; stop?.() }
  }, [])

  useEffect(() => {
    if (!sessionToken) return
    let current = true
    void import('../../lib/supabase').then(async ({supabase}) => {
      if (!current || !supabase) return
      const {data,error}=await supabase.rpc('account_workspace')
      if (current) setCustomerToken(!error && data === 'customer' ? sessionToken : undefined)
    }).catch(() => { if (current) setCustomerToken(undefined) })
    return () => { current = false }
  }, [sessionToken])

  useEffect(() => {
    const onScroll = () => setScrolled(window.scrollY > 12)
    window.addEventListener('scroll', onScroll, { passive: true })
    return () => window.removeEventListener('scroll', onScroll)
  }, [])

  useEffect(() => {
    const desktop = window.matchMedia('(min-width: 72rem)')
    const onChange = () => { if (desktop.matches) setMenuOpen(false) }
    desktop.addEventListener('change', onChange)
    return () => desktop.removeEventListener('change', onChange)
  }, [])

  useEffect(() => {
    if (!menuOpen) return
    firstLink.current?.focus()
    const dismiss = (event: PointerEvent) => {
      if (event.target instanceof Node && !header.current?.contains(event.target)) setMenuOpen(false)
    }
    document.addEventListener('pointerdown', dismiss)
    return () => document.removeEventListener('pointerdown', dismiss)
  }, [menuOpen])

  return (
    <header ref={header} className="site-header sticky top-0 z-40 border-b border-line bg-white" data-scrolled={scrolled}
      onKeyDown={(event) => {
        if (event.key !== 'Escape' || !menuOpen) return
        event.preventDefault()
        setMenuOpen(false)
        toggle.current?.focus()
      }}
      onBlur={(event) => {
        if (menuOpen && event.relatedTarget && !event.currentTarget.contains(event.relatedTarget)) setMenuOpen(false)
      }}>
      <div className="shell flex min-h-[var(--header-height)] items-center justify-between gap-4">
        <a href="#home" className="brand-link" onClick={() => setMenuOpen(false)}>
          <img src="/brand/logo-primary.svg" alt={siteConfig.name} width="236" height="52" />
        </a>
        <nav aria-label="Main navigation" className="hidden items-center gap-5 desktop:flex wide:gap-7">
          {navigation.map(({ href, label }) => (
            <a key={href} href={href} className="nav-link">{label}</a>
          ))}
          <a href={accountHref} className="nav-link whitespace-nowrap">{accountLabel}</a>
        </nav>
        <Button id="header-screening" className="hidden shrink-0 desktop:inline-flex" variant="navy" arrow onClick={(event) => onScreen(event.currentTarget)}>
          Get Pre-Screened
        </Button>
        <button type="button" id="mobile-menu-toggle" ref={toggle} className="menu-toggle desktop:hidden"
          aria-controls="mobile-navigation" aria-expanded={menuOpen} aria-label={menuOpen ? 'Close menu' : 'Open menu'}
          onClick={() => setMenuOpen(!menuOpen)}>
          {menuOpen ? <X aria-hidden="true" /> : <Menu aria-hidden="true" />}
        </button>
      </div>
      <nav id="mobile-navigation" className="mobile-navigation desktop:hidden" aria-label="Mobile navigation"
        data-open={menuOpen} aria-hidden={!menuOpen} inert={!menuOpen}>
        <div className="shell py-3 pb-5">
          {navigation.map(({ href, label }, index) => (
            <a key={href} ref={index === 0 ? firstLink : undefined} href={href}
              className="block border-b border-line px-1 py-3.5 text-sm font-semibold hover:text-bronze"
              onClick={() => setMenuOpen(false)}>{label}</a>
          ))}
          <a href={accountHref} className="block border-b border-line px-1 py-3.5 text-sm font-semibold hover:text-bronze"
            onClick={() => setMenuOpen(false)}>{accountLabel}</a>
          <Button className="mt-4" variant="navy" arrow onClick={(event) => {
            setMenuOpen(false)
            onScreen(toggle.current ?? event.currentTarget)
          }}>
            Get Pre-Screened
          </Button>
        </div>
      </nav>
    </header>
  )
}

import { useEffect, useRef, useState } from 'react'
import type { FormEvent, ReactNode } from 'react'
import type { Session } from '@supabase/supabase-js'
import { Link, Navigate, Route, Routes, useNavigate, useParams, useSearchParams } from 'react-router-dom'
import { Button } from '../../components/ui/Button'
import { customerOtpEnabled, expressHousingEnabled, rentalApplicationsEnabled, releaseOperationsEnabled, serviceDocumentsEnabled, serviceOffersEnabled,
  stripeLiveEnabled, stripeSandboxEnabled, supabase } from '../../lib/supabase'
import { hashOfferToken, offerTokenPattern } from '../../lib/service-offer-link'
import { manualPaymentMethodLabel } from '../../lib/manual-payments'
import { exchangeRecovery } from '../../lib/auth-recovery'
import { useAdminQuery, uuidPattern } from '../admin/admin-data'
import { Badge, Facts, LoadState, PageHeading, Panel, RecordLink } from '../admin/AdminUi'
import { dateTime, dollars, formText, statusLabel } from '../admin/admin-format'
import { Field } from '../admin/AdminReleaseUi'
import { ApplicationDetail, ApplicationList, ApplicationOverview } from '../applications/ApplicationPages'
import { PortalBillingSection, PortalProfile } from './PortalSections'
import { InvoicePdfButton } from './InvoicePdfButton'
import { CaseMessages } from './CaseMessages'
import { ActivatePortal } from './ActivatePortal'
import { ServiceDocumentButton } from './ServiceDocumentButton'
import { ExpressCustomer } from './ExpressCustomer'
import { ManualPaymentForm } from './ManualPaymentForm'

type Notice = { id: string; kind: string; entity_id: string | null; created_at: string; read_at: string | null }
type Summary = {
  screenings: { id: string; reference: string; status: string; submitted_at: string }[]
  cases: { id: string; reference: string; status: string; updated_at: string }[]
  notifications: Notice[]
}
type Quote = { id: string; case_id: string; status: string; total_cents: number; version: number; terms_version: string | null
  terms_text: string | null; expires_at: string | null; can_accept: boolean; invoice_id: string | null; items: PriceLine[]
  original_cents?: number; discount_cents?: number }
type PriceLine = { label: string; line_cents: number }
type Invoice = { id: string; case_id: string; number: string; status: string; total_cents: number; verified_cents: number
  payment_instructions: string | null; manual_method?: string | null; items: PriceLine[]
  payments: { id: string; amount_cents: number; status: string; received_at: string; source?: string; reference?: string | null }[] }
type Case = { id: string; reference: string; status: string; next_step: string; updated_at: string
  history: { status: string; at: string }[]
  opportunities: { id: string; label: string; city: string; region: string; bedrooms: number; rent_cents: number; deposit_cents: number | null; verified_at: string }[]
  quotes: { id: string; status: string; total_cents: number }[]
  invoices: { id: string; status: string; number: string }[] }

function Shell({ children, showAccount = false }: { children: ReactNode; showAccount?: boolean }) {
  const [signOutError, setSignOutError] = useState(false)
  return <div className="min-h-dvh bg-cream text-ink">
    <a className="skip-link" href="#portal-main">Skip to content</a>
    <header className="bg-deep-navy text-white"><div className="shell flex min-h-16 flex-wrap items-center justify-between gap-3 py-3">
      <Link to="/"><img src="/brand/logo-light.svg" width="197" height="44" alt="Platinum Housing Solutions" /></Link>
      {showAccount && <nav className="flex flex-wrap items-center gap-4" aria-label="Customer portal">
        <Link className="text-sm underline underline-offset-4" to="/portal">{expressHousingEnabled?'My Account':rentalApplicationsEnabled ? 'Dashboard' : 'My housing cases'}</Link>
        <Button variant="text" className="text-white!" onClick={async () => {
          try {
            const response = await supabase?.auth.signOut({ scope: 'local' })
            setSignOutError(Boolean(response?.error))
          } catch { setSignOutError(true) }
        }}>Sign out</Button>
      </nav>}
    </div></header>
    <main id="portal-main" tabIndex={-1} className="shell py-8 sm:py-12">
      {showAccount && rentalApplicationsEnabled && <details open={!expressHousingEnabled} className="mb-5"><summary className="cursor-pointer text-sm font-semibold">Customer workspace</summary>
        <nav aria-label="Customer workspace" className="mt-3 flex flex-wrap gap-x-4 gap-y-3 text-sm">
        {[
          ['My screening','screening'],['My housing cases','cases'],['Rental applications','applications'],['Verification requirements','verification'],
          ['Quotations','quotes'],['Invoices','invoices'],['Payments','payments'],
          ...(releaseOperationsEnabled ? [['Messages','messages']] : []),['Notifications','notifications'],['My profile','profile'],
        ].map(([label,path]) => <Link key={path} className="text-navy underline underline-offset-4" to={'/portal/' + path}>{label}</Link>)}
      </nav></details>}
      {signOutError && <p role="alert" className="mb-4 text-error">Unable to sign out. Try again.</p>}
      {children}
    </main>
  </div>
}

function Login({ invite }: { invite: string | null }) {
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useState('')
  const [error, setError] = useState('')
  const [recovery, setRecovery] = useState(false)
  const [passwordMode, setPasswordMode] = useState(Boolean(invite))
  const [destination, setDestination] = useState('')
  const [retryAt, setRetryAt] = useState(0)
  const [now, setNow] = useState(Date.now)
  const otp = customerOtpEnabled && !passwordMode && !recovery
  const remaining = Math.max(0, Math.ceil((retryAt - now) / 1000))
  const submitting = useRef(false)
  useEffect(() => {
    if (!remaining) return
    const timer = window.setTimeout(() => setNow(Date.now()), 1000)
    return () => window.clearTimeout(timer)
  }, [remaining, now])

  async function sendCode(email: string) {
    if (!supabase || submitting.current || Date.now() < retryAt) return
    submitting.current = true; setBusy(true); setError('')
    setDestination(email)
    const setCooldown = (seconds: number) => { setNow(Date.now()); setRetryAt(Date.now() + seconds * 1000) }
    setCooldown(60)
    setMessage('If this address can sign in, you’ll receive a verification code.')
    try {
      const { error } = await supabase.auth.signInWithOtp({email,options:{shouldCreateUser:false,emailRedirectTo:location.origin + '/portal/login'}})
      if (error?.status === 429) setCooldown(90)
    } catch { /* Keep the response neutral for every address. */ }
    finally { submitting.current = false; setBusy(false) }
  }
  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (busy || !supabase) return
    const form = new FormData(event.currentTarget)
    const email = formText(form, 'email')
    if (otp && !destination) { await sendCode(email); return }
    if (submitting.current) return
    submitting.current = true; setBusy(true); setMessage(''); setError('')
    try {
      if (otp) {
        const { error } = await supabase.auth.verifyOtp({ email: destination, token: formText(form, 'code'), type:'email' })
        if (error) setError(error.status===429 ? 'Too many attempts. Wait before trying again.' : 'This code could not be verified. Check it or request a new one.')
      } else if (recovery) {
        await supabase.auth.resetPasswordForEmail(email, { redirectTo: location.origin + '/portal/reset-password' }).catch(() => undefined)
        setMessage('If password recovery is available for this address, you will receive an email.')
      } else {
        const { error } = await supabase.auth.signInWithPassword({ email, password: String(form.get('password') ?? '') })
        if (error) setError('Unable to sign in. Check your email and password or request a reset.')
      }
    } catch { setError('Unable to complete the request. Try again.') }
    finally { submitting.current = false; setBusy(false) }
  }
  return <Shell><div className="mx-auto max-w-md">
    <PageHeading title={recovery ? 'Reset your password' : invite ? 'Sign in to accept your invitation' : 'Customer portal sign-in'} />
    <Panel>
      {!supabase && <p role="status">The customer portal is unavailable.</p>}
      {supabase && <form className="grid gap-4" onSubmit={submit}>
        {otp && destination ? <Field label="Verification code"><input name="code" inputMode="numeric" autoComplete="one-time-code" pattern="[0-9]{6}" maxLength={6} className="admin-input" required /></Field> :
          <Field label="Email address"><input name="email" type="email" autoComplete="email" className="admin-input" defaultValue={destination} required /></Field>}
        {!recovery && !otp && <Field label="Password"><input name="password" type="password" autoComplete="current-password" className="admin-input" required /></Field>}
        {error && <p className="text-sm text-error" role="alert">{error}</p>}
        {message && <p className="text-sm" role="status">{message}</p>}
        <Button variant="navy" type="submit" disabled={busy || (otp && !destination && remaining>0)}>{busy ? 'Please wait…' : recovery ? 'Send reset email' : otp && !destination ? (remaining ? `Send a code in ${remaining}s` : 'Send verification code') : 'Sign in'}</Button>
        {otp && destination && <div className="flex flex-wrap gap-2">
          <Button variant="text" disabled={busy || remaining>0} onClick={() => void sendCode(destination)}>{remaining ? `Resend code in ${remaining}s` : 'Resend code'}</Button>
          <Button variant="text" disabled={busy} onClick={() => { setDestination(''); setError(''); setMessage('') }}>Use another email</Button>
        </div>}
        {customerOtpEnabled && !recovery && !invite && <Button variant="text" disabled={busy} onClick={() => { setPasswordMode(!passwordMode); setError(''); setMessage('') }}>{otp ? 'Sign in with a password' : 'Sign in with a verification code'}</Button>}
        {!otp && <Button variant="text" disabled={busy} onClick={() => { setRecovery(!recovery); setError(''); setMessage('') }}>{recovery ? 'Return to sign-in' : 'Forgot password?'}</Button>}
      </form>}
    </Panel>
  </div></Shell>
}

function ResetPassword() {
  const [code] = useState(() => new URLSearchParams(location.search).get('code'))
  const exchange = useRef<Promise<boolean> | null>(null)
  const [ready, setReady] = useState(false)
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const [complete, setComplete] = useState(false)
  useEffect(() => {
    let active = true
    if (!supabase || !code) return
    exchange.current ??= exchangeRecovery(code)
    history.replaceState(history.state, '', '/portal/reset-password')
    void exchange.current.then((verified) => {
      if (!active) return
      setReady(verified)
      if (!verified) setError('This recovery link is unavailable. Request a new password reset.')
    }).catch(() => { if (active) setError('Unable to open the recovery link.') })
    return () => { active = false }
  }, [code])
  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!ready || !supabase || busy) return
    setBusy(true); setError('')
    const form = new FormData(event.currentTarget)
    try {
      const { error } = await supabase.auth.updateUser({ password: String(form.get('password') ?? '') })
      if (error) { setError('Unable to update the password. Check its length and try again.'); return }
      const signOut = await supabase.auth.signOut({ scope: 'global' })
      if (signOut.error) { setError('Password updated. Sign out before continuing.'); return }
      setComplete(true)
    } catch { setError('Unable to update the password. Try again.') }
    finally { setBusy(false) }
  }
  return <Shell><div className="mx-auto max-w-md"><PageHeading title="Choose a new password" /><Panel>
    {complete ? <><p className="mb-4" role="status">Password updated.</p><RecordLink to="/portal/login">Sign in</RecordLink></>
      : ready ? <form onSubmit={submit} className="grid gap-4">
        <Field label="New password"><input type="password" name="password" autoComplete="new-password" minLength={12} className="admin-input" required /></Field>
        {error && <p role="alert" className="text-error">{error}</p>}
        <Button disabled={busy} type="submit" variant="navy">Update password</Button>
      </form> : <><p className="mb-4" role={error || !code ? 'alert' : 'status'}>{error || (!code ? 'This recovery link is unavailable.' : 'Checking recovery link…')}</p>
        <RecordLink to="/portal/login">Return to sign-in</RecordLink></>}
  </Panel></div></Shell>
}

function Invitation({ id }: { id: string | null }) {
  const navigate = useNavigate()
  const valid = id !== null && uuidPattern.test(id)
  const query = useAdminQuery<{ id: string; expires_at: string } | null, 'portal_read'>('portal_read', { p_view: 'invitation', p_id: id ?? undefined }, valid)
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  return <><PageHeading title="Accept invitation" /><Panel>
    <LoadState busy={query.busy} error={query.error} retry={query.reload} />
    {!valid || query.data === null ? <p role="status">This invitation is unavailable. Contact the housing team for help.</p> : null}
    {query.data && <div className="grid gap-4">
      <p>Accept this invitation to view your housing case in the customer portal.</p>
      {error && <p className="text-error" role="alert">{error}</p>}
      <Button variant="navy" disabled={busy} onClick={async () => {
        if (!supabase || !id || busy) return
        setBusy(true); setError('')
        try {
          const { error } = await supabase.rpc('claim_customer', { p_invitation: id })
          if (error) setError('This invitation could not be accepted. Confirm you are signed in with the invited account.')
          else navigate('/portal', { replace: true })
        } catch { setError('Unable to accept the invitation. Try again.') }
        finally { setBusy(false) }
      }}>Accept invitation</Button>
    </div>}
  </Panel></>
}

function SummaryPage({ section }: { section?: 'screening' | 'cases' | 'notifications' }) {
  const query = useAdminQuery<Summary, 'portal_read'>('portal_read', { p_view: 'summary' })
  const [noticeError, setNoticeError] = useState('')
  const [saving, setSaving] = useState<string | null>(null)
  const title = section === 'screening' ? 'My screening' : section === 'notifications' ? 'Notifications'
    : !section && rentalApplicationsEnabled ? 'Customer dashboard' : 'My housing cases'
  return <><PageHeading title={title} />
    <LoadState busy={query.busy} error={query.permissionDenied ? 'An invitation is required. Contact the housing team if you need access.' : query.error} retry={query.reload} />
    {query.data && <div className="grid gap-4 lg:grid-cols-2">
      {!section && rentalApplicationsEnabled && <ApplicationOverview />}
      {(!section || section === 'cases') && <Panel title="Housing cases"><ul className="divide-y divide-line">
        {query.data.cases.map((item) => <li key={item.id} className="flex flex-wrap justify-between gap-2 py-3"><RecordLink to={'/portal/cases/' + item.id}>{item.reference}</RecordLink><Badge status={item.status} /></li>)}
      </ul>{!query.data.cases.length && <p>No housing cases yet.</p>}</Panel>}
      {(!section || section === 'screening') && <Panel title="Screening history"><ul className="divide-y divide-line">
        {query.data.screenings.map((item) => <li key={item.id} className="flex flex-wrap justify-between gap-2 py-3"><span>{item.reference} · {dateTime(item.submitted_at)}</span><Badge status={item.status} /></li>)}
      </ul>{!query.data.screenings.length && <p>No screening requests yet.</p>}</Panel>}
      {(!section || section === 'notifications') && <Panel title="Notifications">
        {noticeError && <p role="alert" className="text-error">{noticeError}</p>}
        <ul className="divide-y divide-line">{query.data.notifications.map((item) => <li key={item.id} className="flex flex-wrap items-center justify-between gap-2 py-3">
          {item.entity_id ? <RecordLink to={'/portal/' + (item.kind.startsWith('application_') ? 'applications/' : item.kind.startsWith('quote_') ? 'quotes/' : 'invoices/') + item.entity_id}>{statusLabel(item.kind)}</RecordLink> : <span>{statusLabel(item.kind)}</span>}
          <time dateTime={item.created_at} className="text-xs text-muted">{dateTime(item.created_at)}</time>
          {!item.read_at && <Button variant="text" disabled={saving !== null} onClick={async () => {
            if (!supabase || saving) return
            setSaving(item.id); setNoticeError('')
            try {
              const { data, error } = await supabase.rpc('portal_mark_read', { p_id: item.id })
              if (error || !data) setNoticeError('Unable to mark this notification as read.')
              else query.reload()
            } catch { setNoticeError('Unable to mark this notification as read.') }
            finally { setSaving(null) }
          }}>Mark read</Button>}
        </li>)}</ul>
        {!query.data.notifications.length && <p>No notifications yet.</p>}
      </Panel>}
    </div>}
  </>
}

function CasePage() {
  const { id } = useParams()
  const query = useAdminQuery<Case, 'portal_read'>('portal_read', { p_view: 'case', p_id: id })
  const item = query.data
  return <><PageHeading title={item?.reference ?? 'Housing case'} />
    <LoadState busy={query.busy} error={query.error} retry={query.reload} />
    {item && <div className="grid gap-4">
      <Panel title="Case status"><Facts items={[[ 'Status', statusLabel(item.status) ], [ 'Next step', item.next_step ]]} /></Panel>
      <Panel title="Potential housing opportunities">
        {item.opportunities.length ? <>
          <p className="mb-4 text-sm text-muted">Availability can change. The landlord makes the final rental decision.</p>
          <ul className="grid gap-3">{item.opportunities.map((opportunity) => <li key={opportunity.id} className="rounded-panel border border-line p-4">
            <p className="mb-2 font-semibold">{opportunity.label} · {opportunity.city}, {opportunity.region}</p>
            <Facts items={[[ 'Bedrooms', opportunity.bedrooms ], [ 'Monthly rent', dollars(opportunity.rent_cents) ],
              [ 'Security deposit', opportunity.deposit_cents === null ? 'To be confirmed' : dollars(opportunity.deposit_cents) ],
              [ 'Availability checked', dateTime(opportunity.verified_at) ]]} />
          </li>)}</ul>
        </> : <p className="text-sm text-muted">No current opportunities have been shared.</p>}
      </Panel>
      <Panel title="Quotations and invoices">
        <ul className="grid gap-2">{item.quotes.map((quote) => <li key={quote.id}><RecordLink to={'/portal/quotes/' + quote.id}>Quotation for {dollars(quote.total_cents)}</RecordLink> · {statusLabel(quote.status)}</li>)}
          {item.invoices.map((invoice) => <li key={invoice.id}><RecordLink to={'/portal/invoices/' + invoice.id}>{invoice.number}</RecordLink> · {statusLabel(invoice.status)}</li>)}</ul>
        {!item.quotes.length && !item.invoices.length && <p>No quotations or invoices yet.</p>}
      </Panel>
      <Panel title="Case timeline"><ul className="grid gap-2">{item.history.map((entry) => <li key={entry.status + entry.at}>
        <Badge status={entry.status} /> <time dateTime={entry.at} className="text-sm">{dateTime(entry.at)}</time>
      </li>)}</ul></Panel>
    </div>}
  </>
}

function PriceLines({ items }: { items: PriceLine[] }) {
  return <ul className="divide-y divide-line">{items.map((item, index) => <li key={item.label + index} className="flex justify-between gap-2 py-3">
    <span>{item.label}</span><span>{dollars(item.line_cents)}</span>
  </li>)}</ul>
}

function QuotePage() {
  const { id } = useParams()
  const navigate = useNavigate()
  const query = useAdminQuery<Quote, 'portal_read'>('portal_read', { p_view: 'quote', p_id: id })
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const item = query.data
  const paymentOptions = useAdminQuery<{depositCents: number; totalCents: number}, 'service_offer_payment_options'>(
    'service_offer_payment_options', { p_quote: id ?? '' }, (serviceOffersEnabled || expressHousingEnabled) && item?.status==='published',
  )
  async function accept(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || !item?.can_accept || !item.terms_version || busy || !new FormData(event.currentTarget).has('terms')) return
    setBusy(true); setError('')
    try {
      const { data, error } = await supabase.rpc('accept_quote', { p_quote: item.id, p_expected_version: item.version, p_terms_version: item.terms_version })
      if (error || !data || typeof data !== 'object' || !('invoiceId' in data) || typeof data.invoiceId !== 'string') {
        setError('This quotation could not be accepted. Reload to check whether it changed or an invoice was issued.')
      } else navigate('/portal/invoices/' + data.invoiceId)
    } catch { setError('Unable to confirm acceptance. Try again.') }
    finally { setBusy(false) }
  }
  return <><PageHeading title={paymentOptions.data ? 'Your housing assistance offer' : 'Service quotation'} /><LoadState busy={query.busy} error={query.error} retry={query.reload} />
    {item && <Panel><div className="grid gap-4">
      <RecordLink to={'/portal/cases/' + item.case_id}>Back to housing case</RecordLink>
      <Facts items={[[ 'Status', statusLabel(item.status) ],
        [ 'Original service fee', item.original_cents==null ? null : dollars(item.original_cents) ],
        [ 'Discount', item.discount_cents ? dollars(item.discount_cents) : null ],
        [ 'Final quoted amount', dollars(item.total_cents) ], [ 'Offer expiration', item.expires_at ? dateTime(item.expires_at) : null ]]} />
      <PriceLines items={item.items} />
      <p className="text-sm">Payment covers housing assistance services only. Rent, property deposits and reservations are separate, and rental approval is at the landlord’s discretion.</p>
      {paymentOptions.data && <section className="grid gap-3">
        {item.expires_at && <OfferTimeRemaining expiresAt={item.expires_at} />}
        <Facts items={[
          ['Full payment', dollars(paymentOptions.data.totalCents)],
          ...(paymentOptions.data.depositCents > 0 ? [
            ['Deposit option', dollars(paymentOptions.data.depositCents)],
            ['Balance after deposit', dollars(paymentOptions.data.totalCents - paymentOptions.data.depositCents)],
          ] as [string, string][] : []),
        ]} />
      </section>}
      {item.status==='quotation_published' && <p role="status" className="text-sm">This quotation is ready for review. Payment is not yet available.</p>}
      {item.terms_text && <section><h2 className="mb-2 font-semibold">Service terms</h2><p className="whitespace-pre-wrap">{item.terms_text}</p></section>}
      {item.invoice_id && <RecordLink to={'/portal/invoices/' + item.invoice_id}>View invoice</RecordLink>}
      {item.can_accept && <form className="grid gap-3" onSubmit={accept}>
        <label className="flex gap-2"><input type="checkbox" name="terms" required />I accept the displayed service terms, including any refund conditions, and the fee.</label>
        <Button variant="navy" type="submit" disabled={busy}>{busy ? 'Accepting…' : 'Accept and issue invoice'}</Button>
      </form>}
      {error && <p role="alert" className="text-error">{error}</p>}
    </div></Panel>}
  </>
}

function OfferTimeRemaining({ expiresAt }: { expiresAt: string }) {
  const [now, setNow] = useState(Date.now)
  useEffect(() => {
    const timer = window.setInterval(() => setNow(Date.now()), 1000)
    return () => window.clearInterval(timer)
  }, [])
  const seconds = Math.max(0, Math.floor((Date.parse(expiresAt) - now) / 1000))
  return <p className="text-sm font-semibold text-navy">{seconds
    ? 'Time remaining ' + Math.floor(seconds / 3600) + 'h ' + Math.floor(seconds % 3600 / 60) + 'm ' + seconds % 60 + 's'
    : 'This offer has expired.'}</p>
}

function OfferEntry() {
  const navigate = useNavigate()
  const [token] = useState(() => location.hash.slice(1))
  const [state, setState] = useState<'loading' | 'expired' | 'unavailable'>(
    offerTokenPattern.test(token) ? 'loading' : 'unavailable',
  )
  useEffect(() => {
    if (location.hash) history.replaceState(history.state, '', location.pathname + location.search)
    const client = supabase
    if (!client || !offerTokenPattern.test(token)) return
    let active = true
    async function resolve() {
      const hash = await hashOfferToken(token)
      const { data, error } = await client!.rpc('resolve_service_offer', { p_token_hash: hash })
      if (!active) return
      if (!error && data && typeof data === 'object' && 'state' in data) {
        if (data.state === 'expired') { setState('expired'); return }
        if (data.state === 'available' && 'quoteId' in data && typeof data.quoteId === 'string' && uuidPattern.test(data.quoteId)) {
          navigate('/portal/quotes/' + data.quoteId, { replace: true })
          return
        }
      }
      setState('unavailable')
    }
    void resolve().catch(() => { if (active) setState('unavailable') })
    return () => { active = false }
  }, [navigate, token])
  return <Panel title="Housing assistance offer">
    {state === 'loading' ? <p role="status">Opening your offer…</p> : <>
      <p role="status">{state === 'expired' ? 'This offer has expired. Contact the housing team to request a review.'
        : 'This offer is unavailable for your account. Sign in with the invited account or ask the housing team for assistance.'}</p>
      <RecordLink to="/portal">Open your housing cases</RecordLink>
    </>}
  </Panel>
}

function InvoicePage() {
  const { id } = useParams()
  const [params] = useSearchParams()
  const query = useAdminQuery<Invoice, 'portal_read'>('portal_read', { p_view: 'invoice', p_id: id })
  const item = query.data
  const service = useAdminQuery<{ depositRemaining: number; checkoutState: string; paymentOpen?: boolean;
    stripeLiveReady?: boolean; stripeSandboxReady?: boolean; booking: { state: string; reference: string } | null },'service_invoice_details'>(
    'service_invoice_details', { p_invoice: id ?? '' }, Boolean(item),
  )
  const returnStatus = params.get('checkout')
  const production = location.origin === 'https://platinum-housing-solutions.vercel.app'
  const checkoutFunction = production ? (stripeLiveEnabled ? 'stripe-live-checkout' : null)
    : (stripeSandboxEnabled ? 'stripe-checkout' : null)
  const [checkoutError, setCheckoutError] = useState('')
  const [paymentReported,setPaymentReported] = useState(false)
  const [starting, setStarting] = useState(false)
  const startLock = useRef(false)
  const balance = Math.max(0,(item?.total_cents??0)-(item?.verified_cents??0))
  const stripeReady = production ? service.data?.stripeLiveReady : service.data?.stripeSandboxReady
  const onlineUnavailable = !checkoutFunction ? 'Online payments are currently unavailable.' :
    service.busy ? 'Checking online payment availability…' :
    !stripeReady ? 'Online payments are unavailable for this invoice. Check again later.' :
    !service.data?.paymentOpen ? 'This invoice is currently unavailable for online payment.' :
    balance<50 ? 'The remaining balance is below the online payment minimum.' : ''
  const processing = service.data?.checkoutState==='pending' || service.data?.checkoutState==='exception'
  async function pay(kind: 'deposit' | 'balance') {
    if (!supabase || !id || !checkoutFunction || onlineUnavailable || processing || startLock.current) return
    startLock.current = true
    setStarting(true); setCheckoutError('')
    try {
      const { data, error } = await supabase.functions.invoke<{ url: string }>(checkoutFunction,{ body: { invoice: id, kind } })
      if (error || typeof data?.url !== 'string') throw new Error('Checkout unavailable')
      const url = new URL(data.url)
      if (url.origin !== 'https://checkout.stripe.com' || !url.pathname.startsWith('/c/pay/') || url.username || url.password)
        throw new Error('Unexpected payment destination')
      location.assign(url.href)
    } catch { setCheckoutError('Checkout could not be opened. Refresh payment status before retrying.') }
    finally { startLock.current = false; setStarting(false) }
  }
  return <><PageHeading title={item?.number ?? 'Invoice'} /><LoadState busy={query.busy} error={query.error} retry={query.reload} />
    {item && <div className="grid gap-4">
      <Panel title="Invoice summary"><RecordLink to={'/portal/cases/' + item.case_id}>Back to housing case</RecordLink>
        <div className="my-4"><Facts items={[[ 'Status', statusLabel(item.status) ], [ 'Service fee', dollars(item.total_cents) ],
          [ 'Verified payments', dollars(item.verified_cents) ], [ 'Balance', dollars(item.total_cents - item.verified_cents) ]]} /></div>
        {service.data?.booking && <div className="mb-4">
          <Facts items={[[ 'Service booking', service.data.booking.reference ],
            ['Booking status', statusLabel(service.data.booking.state)]]} />
          <p className="mt-2 text-sm">A booking confirms your housing assistance service. The landlord makes the rental decision.</p>
          {id && serviceDocumentsEnabled && ['booked','fully_paid'].includes(service.data.booking.state) &&
            <div className="mt-3"><ServiceDocumentButton invoice={id} /></div>}
        </div>}
        {(balance>0 || returnStatus) && <section className="mb-4 grid gap-3 rounded-panel border border-line bg-cream p-4" aria-label="Online payment">
          <h2 className="font-semibold text-navy">Online payment</h2>
          {returnStatus === 'returned' && <p role="status">{service.data?.checkoutState === 'paid'
            ? 'The latest checkout payment is verified.' : 'We are checking the status of your payment.'}</p>}
          {returnStatus === 'cancelled' && <p role="status">You left checkout. Check the payment status before trying again.</p>}
          {service.data?.checkoutState === 'exception' && <p role="status">A payment needs review by the housing team.</p>}
          {service.data?.checkoutState === 'pending' && <p role="status">A payment is awaiting confirmation.</p>}
          {balance>0 && onlineUnavailable && <p role="status" className="text-sm">{onlineUnavailable}</p>}
          {balance>0 && !onlineUnavailable && !processing && service.data && <div className="flex flex-wrap gap-2">
            <Button variant="navy" disabled={starting}
              onClick={() => void pay('balance')}>{starting?'Opening Stripe Checkout…':`Pay ${dollars(balance)} Now`}</Button>
            {service.data.depositRemaining >= 50 && service.data.depositRemaining<balance && <Button variant="outline" disabled={starting}
              onClick={() => void pay('deposit')}>Pay deposit {dollars(service.data.depositRemaining)}</Button>}
          </div>}
          {(returnStatus || checkoutError || processing || (checkoutFunction && onlineUnavailable && !service.busy)) && <div>
            <Button variant="text" onClick={() => { query.reload(); service.reload() }}>Refresh payment status</Button>
          </div>}
          {checkoutError && <p role="alert" className="text-error">{checkoutError}</p>}
        </section>}
        <PriceLines items={item.items} />
        {rentalApplicationsEnabled && <div className="mt-4"><InvoicePdfButton invoice={item} /></div>}
        {rentalApplicationsEnabled && item.status === 'paid' && <div className="mt-4"><RecordLink to={'/portal/applications/' + item.id}>Check rental application eligibility</RecordLink></div>}
      </Panel>
      {paymentReported && <p role="status" className="rounded-panel bg-cream p-3 text-sm">Payment reported. The balance changes after independent review.</p>}
      {item.manual_method && item.verified_cents<item.total_cents && <Panel><details open={paymentReported}>
        <summary className="cursor-pointer font-semibold text-navy">Manual payment options</summary>
        <div className="mt-3 grid gap-3">
        {item.payment_instructions && <section><h2 className="font-semibold">{manualPaymentMethodLabel(item.manual_method)}</h2>
          <p className="whitespace-pre-wrap">{item.payment_instructions}</p>
        </section>}
        <ManualPaymentForm invoice={item.id}
          reportableCents={Math.max(0,item.total_cents-item.verified_cents-item.payments.reduce((sum,payment) =>
            payment.status==='pending' && payment.source==='manual' ? sum+payment.amount_cents : sum,0))}
          onSubmitted={() => { setPaymentReported(true);query.reload();service.reload() }} />
        </div></details></Panel>}
      <Panel title="Payments"><ul className="divide-y divide-line">{item.payments.map((payment) => <li className="flex flex-wrap justify-between gap-2 py-3" key={payment.id}>
        <span>{dollars(payment.amount_cents)} · {dateTime(payment.received_at)}{payment.reference && <span className="block break-all text-sm text-muted">Reference {payment.reference}</span>}</span>
        <Badge status={payment.status} />
        {id && (serviceDocumentsEnabled || ['manual','stripe_live','stripe_sandbox'].includes(payment.source??'')) && payment.status === 'verified' && <ServiceDocumentButton invoice={id} payment={payment.id} />}
      </li>)}</ul>{!item.payments.length && <p>No payments recorded.</p>}</Panel>
    </div>}
  </>
}

function PortalAccess() {
  const [session, setSession] = useState<Session | null | undefined>(undefined)
  const [workspace, setWorkspace] = useState<{ token: string; kind: string | null }>()
  const [params] = useSearchParams()
  const invite = params.get('invite')
  useEffect(() => {
    if (!supabase) return
    const { data } = supabase.auth.onAuthStateChange((_event, session) => setSession(session))
    return () => data.subscription.unsubscribe()
  }, [])
  const token = session?.access_token
  useEffect(() => {
    if (!supabase || !token) return
    let active = true
    void supabase.rpc('account_workspace').then(result => {
      if (active) setWorkspace({ token, kind: result.error ? null : result.data })
    }, () => { if (active) setWorkspace({ token, kind: null }) })
    return () => { active = false }
  }, [token])
  if (!supabase || session === null) return <Login invite={invite} />
  if (session === undefined) return <Shell><p role="status">Loading customer portal…</p></Shell>
  if (workspace && workspace.token === token && (workspace.kind === 'staff' || workspace.kind?.startsWith('staff_'))) {
    return <Shell showAccount><Panel title="Use the staff workspace">
      <p>Your account is associated with administration.</p>
      <RecordLink to="/admin/login">Open administration</RecordLink>
    </Panel></Shell>
  }
  return <Shell key={session.user.id} showAccount><Routes>
    <Route index element={expressHousingEnabled ? <ExpressCustomer /> : <SummaryPage />} />
    {expressHousingEnabled && <Route path="activity" element={<SummaryPage />} />}
    <Route path="login" element={<Navigate to={invite && uuidPattern.test(invite) ? '/portal/accept-invite?invite=' + invite : '/portal'} replace />} />
    <Route path="accept-invite" element={<Invitation id={invite} />} />
    <Route path="cases/:id" element={<CasePage />} />
    <Route path="quotes/:id" element={<QuotePage />} />
    {serviceOffersEnabled && <Route path="offer" element={<OfferEntry />} />}
    <Route path="invoices/:id" element={<InvoicePage />} />
    {rentalApplicationsEnabled && <Route path="applications" element={<ApplicationList />} />}
    {rentalApplicationsEnabled && <Route path="applications/:id" element={<ApplicationDetail />} />}
    {rentalApplicationsEnabled && <Route path="verification" element={<ApplicationList key="verification" verification />} />}
    {rentalApplicationsEnabled && <Route path="screening" element={<SummaryPage section="screening" />} />}
    {rentalApplicationsEnabled && <Route path="cases" element={<SummaryPage section="cases" />} />}
    {rentalApplicationsEnabled && <Route path="notifications" element={<SummaryPage section="notifications" />} />}
    {rentalApplicationsEnabled && <Route path="quotes" element={<PortalBillingSection section="quotes" />} />}
    {rentalApplicationsEnabled && <Route path="invoices" element={<PortalBillingSection section="invoices" />} />}
    {rentalApplicationsEnabled && <Route path="payments" element={<PortalBillingSection section="payments" />} />}
    {rentalApplicationsEnabled && <Route path="profile" element={<PortalProfile email={session.user.email_confirmed_at ? session.user.email : undefined} />} />}
    {rentalApplicationsEnabled && releaseOperationsEnabled && <Route path="messages" element={<CaseMessages />} />}
    {rentalApplicationsEnabled && releaseOperationsEnabled && <Route path="messages/:id" element={<CaseMessages />} />}
    <Route path="*" element={<Navigate to="/portal" replace />} />
  </Routes></Shell>
}

export default function PortalRoutes() {
  return <Routes><Route path="reset-password" element={<ResetPassword />} />
    <Route path="activate" element={<Shell><ActivatePortal /></Shell>} />
    <Route path="*" element={<PortalAccess />} /></Routes>
}

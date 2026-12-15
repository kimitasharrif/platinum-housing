import { useEffect, useRef, useState } from 'react'
import type { FormEvent, ReactNode } from 'react'
import { Eye, EyeOff, LockKeyhole } from 'lucide-react'
import { Link, Navigate, useNavigate } from 'react-router-dom'
import { Button } from '../../components/ui/Button'
import { staffManagementEnabled, supabase } from '../../lib/supabase'
import { exchangeRecovery } from '../../lib/auth-recovery'
import { useAdminAuth } from './admin-auth-context'
import { protectedDestination } from './auth-state'
import { adminHome } from './admin-landing'
import { staffActivationState } from './staff-activation-state'

export function AuthFrame({ title, description, children }: { title: string; description?: string; children?: ReactNode }) {
  return (
    <main className="grid min-h-dvh place-items-center bg-navy px-4 py-12">
      <section className="w-full max-w-md rounded-photo border border-line bg-white p-6 shadow-2xl sm:p-9" aria-labelledby="auth-title">
        <Link to="/" aria-label="Platinum Housing Solutions home"><img src="/brand/logo-primary.svg" alt="Platinum Housing Solutions" width="205" height="45" /></Link>
        <div className="mt-7 border-t border-line pt-6">
          <LockKeyhole size={22} className="mb-3 text-bronze" aria-hidden="true" />
          <h1 id="auth-title" className="font-heading text-2xl font-bold text-navy">{title}</h1>
          {description && <p className="mt-2 text-sm leading-relaxed text-muted">{description}</p>}
          <div className="mt-6">{children}</div>
        </div>
      </section>
    </main>
  )
}

export function PasswordField({ label, name = 'password', current = false, minLength, maxLength }: { label: string; name?: string; current?: boolean; minLength?: number; maxLength?: number }) {
  const [visible, setVisible] = useState(false)
  return <div>
    <label className="field-label" htmlFor={name}>{label}</label>
    <div className="relative">
      <input id={name} name={name} type={visible ? 'text' : 'password'} autoComplete={current ? 'current-password' : 'new-password'}
        required minLength={minLength} maxLength={maxLength} className="admin-input pr-12" />
      <button type="button" aria-label={visible ? 'Hide password' : 'Show password'} aria-pressed={visible}
        className="absolute inset-y-0 right-0 grid w-11 place-items-center rounded-panel text-navy" onClick={() => setVisible((n) => !n)}>
        {visible ? <EyeOff size={18} aria-hidden="true" /> : <Eye size={18} aria-hidden="true" />}
      </button>
    </div>
  </div>
}

export function AdminSignOut() {
  const auth = useAdminAuth()
  const [message, setMessage] = useState('')
  const [busy, setBusy] = useState(false)
  return <div>
    <Button variant="outline" disabled={busy} onClick={async () => {
      setBusy(true)
      try { await auth.signOut() }
      catch { setMessage('Unable to sign out. Try again.') }
      finally { setBusy(false) }
    }}>{busy ? 'Signing out…' : 'Sign out'}</Button>
    {message && <p className="mt-2 text-sm text-error" role="alert">{message}</p>}
  </div>
}

const accountMessages: Record<string, [string, string]> = {
  staff_suspended: ['Staff account suspended', 'Contact your Super Administrator to review your account status.'],
  staff_pending: ['Staff invitation pending', 'Ask your Super Administrator to confirm the invitation status.'],
  staff_revoked: ['Staff invitation revoked', 'Ask your Super Administrator for a new invitation.'],
  staff_expired: ['Staff invitation expired', 'Ask your Super Administrator to resend the invitation.'],
  staff_invite_failed: ['Staff invitation needs attention', 'Ask your Super Administrator to check delivery and resend the invitation.'],
  staff_verify_email: ['Verify your staff email', 'Open the activation link in your staff invitation email.'],
  staff_continue: ['Complete staff activation', 'Finish setting a password and verifying your authenticator to activate your account.'],
  staff: ['No administration pages available', 'Ask your Super Administrator to review your assigned permissions.'],
  unavailable: ['Unable to verify account status', 'Try again to check your account status.'],
}

export function AdminAccountNotice() {
  const auth = useAdminAuth()
  const workspace = auth.access?.workspace ?? (auth.access?.staff ? 'staff' : 'unassigned')
  if (workspace === 'customer') return <Navigate to="/portal" replace />
  const [title, description] = Object.hasOwn(accountMessages, workspace) ? accountMessages[workspace] :
    ['No staff role assigned', 'Ask your Super Administrator to send a staff invitation or review your access.']
  return <AuthFrame title={title} description={description}>
    <div className="grid gap-4">
      {workspace === 'staff_continue' && staffManagementEnabled && <Link className="font-semibold underline" to="/admin/activate">Complete activation</Link>}
      {workspace === 'unavailable' && <Button variant="outline" onClick={auth.refresh}>Try again</Button>}
      <AdminSignOut />
    </div>
  </AuthFrame>
}

export function AdminGuard({ permission, children }: { permission?: string; children: ReactNode }) {
  const auth = useAdminAuth()
  const result = protectedDestination(auth.stage, !permission || auth.access?.permissions.includes(permission) === true)
  if (result === 'allow') return children
  if (result !== 'block') return <Navigate to={result} replace />
  if (auth.stage === 'loading') return <AuthFrame title="Checking access"><p role="status">Loading your session…</p></AuthFrame>
  if (auth.stage === 'unconfigured') return <AuthFrame title="Administration unavailable" description="The administrator connection has not been configured." />
  if (auth.stage === 'error') return <AuthFrame title="Unable to verify access"><Button variant="outline" onClick={auth.refresh}>Try again</Button> <AdminSignOut /></AuthFrame>
  if (auth.stage === 'ready') return <AuthFrame title="Page unavailable for your role" description="Your staff role has access to other administration pages.">
    <div className="grid gap-4"><Link className="font-semibold underline" to={adminHome(auth.access)}>Return to your workspace</Link><AdminSignOut /></div>
  </AuthFrame>
  return <AdminAccountNotice />
}

export function LoginPage() {
  const auth = useAdminAuth()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  if (auth.stage === 'ready') return <Navigate to={adminHome(auth.access)} replace />
  if (auth.stage === 'mfa') return <Navigate to="/admin/mfa" replace />
  if (auth.stage !== 'guest') return <AdminGuard><></></AdminGuard>

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || busy) return
    setError('')
    const fields = new FormData(event.currentTarget)
    setBusy(true)
    try {
      const result = await supabase.auth.signInWithPassword({ email: String(fields.get('email')).trim(), password: String(fields.get('password')) })
      if (result.error) setError('Unable to sign in. Check your credentials or reset your password.')
    } catch {
      setError('Unable to sign in. Try again shortly.')
    } finally {
      setBusy(false)
    }
  }
  return <AuthFrame title="Administration portal" description="Use your authorized staff account. Multi-factor verification is required.">
    <form onSubmit={submit} className="grid gap-4">
      <label className="grid gap-1.5 text-sm font-semibold text-navy">Email address<input className="admin-input" name="email" type="email" autoComplete="username" required /></label>
      <PasswordField label="Password" current />
      {error && <p role="alert" className="text-sm font-semibold text-error">{error}</p>}
      <Button variant="navy" type="submit" disabled={busy}>{busy ? 'Signing in…' : 'Sign in'}</Button>
      <Link to="/admin/forgot-password" className="text-center text-sm font-semibold text-navy underline underline-offset-4">Forgot password?</Link>
    </form>
  </AuthFrame>
}

export function ForgotPasswordPage() {
  const [status, setStatus] = useState<'idle' | 'sending' | 'sent'>('idle')
  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || status === 'sending') return
    const email = String(new FormData(event.currentTarget).get('email')).trim()
    setStatus('sending')
    try {
      await supabase.auth.resetPasswordForEmail(email, { redirectTo: new URL('/admin/reset-password', window.location.origin).href })
    } catch {
      // Recovery acknowledgement stays generic regardless of account state.
    } finally {
      setStatus('sent')
    }
  }
  return <AuthFrame title="Reset your password" description="Enter your staff email to request a recovery link.">
    {status === 'sent' ? <p role="status" className="text-sm text-muted">If the address can receive a recovery link, check your inbox. Open it in the same browser.</p> : (
      <form className="grid gap-4" onSubmit={submit}>
        <label className="grid gap-1.5 text-sm font-semibold text-navy">Email address<input className="admin-input" name="email" type="email" autoComplete="email" required /></label>
        <Button type="submit" variant="navy" disabled={!supabase || status === 'sending'}>{status === 'sending' ? 'Sending…' : 'Send recovery link'}</Button>
      </form>
    )}
    <Link to="/admin/login" className="mt-4 inline-block text-sm font-semibold text-navy underline underline-offset-4">Return to sign in</Link>
  </AuthFrame>
}

export function ResetPasswordPage() {
  const navigate = useNavigate()
  const [code] = useState(() => new URLSearchParams(window.location.search).get('code'))
  const pendingExchange = useRef<Promise<boolean> | null>(null)
  const [recovery, setRecovery] = useState<'loading' | 'ready' | 'invalid'>(code && supabase ? 'loading' : 'invalid')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  useEffect(() => {
    if (!supabase || !code) return
    pendingExchange.current ??= exchangeRecovery(code)
    window.history.replaceState(window.history.state, '', '/admin/reset-password')
    let active = true
    void pendingExchange.current.then((verified) => {
      if (active) setRecovery(verified ? 'ready' : 'invalid')
    }, () => { if (active) setRecovery('invalid') })
    return () => { active = false }
  }, [code])
  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || recovery !== 'ready' || busy) return
    const fields = new FormData(event.currentTarget)
    const password = String(fields.get('password'))
    if (password !== fields.get('repeatPassword')) { setError('The passwords must match.'); return }
    setBusy(true)
    setError('')
    try {
      const result = await supabase.auth.updateUser({ password })
      if (result.error) { setError('Could not update your password. Use a longer password or request a new recovery link.'); return }
      const signedOut = await supabase.auth.signOut({ scope: 'global' })
      if (signedOut.error) { setError('Password updated. Sign out before continuing.'); return }
      navigate('/admin/login', { replace: true })
    } catch {
      setError('Could not complete password recovery. Try again.')
    } finally { setBusy(false) }
  }
  return <AuthFrame title="Choose a new password">
    {recovery === 'loading' && <p role="status">Verifying your recovery link…</p>}
    {recovery === 'invalid' && <p className="text-sm text-muted">Request a <Link className="underline" to="/admin/forgot-password">new recovery link</Link> in this browser.</p>}
    {recovery === 'ready' && <form className="grid gap-4" onSubmit={submit}>
      <PasswordField label="New password" minLength={12} />
      <PasswordField label="Confirm new password" name="repeatPassword" minLength={12} />
      {error && <p role="alert" className="text-sm text-error">{error}</p>}
      <Button variant="navy" type="submit" disabled={busy}>{busy ? 'Updating…' : 'Update password'}</Button>
    </form>}
  </AuthFrame>
}

type FactorSetup = { id: string; qr?: string; secret?: string }
export function MfaPage({ activation = false }: { activation?: boolean }) {
  const auth = useAdminAuth()
  const navigate = useNavigate()
  const [factors, setFactors] = useState<{ id: string; label: string }[] | null>(null)
  const [setup, setSetup] = useState<FactorSetup | null>(null)
  const [choice, setChoice] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [factorRefresh, setFactorRefresh] = useState(0)
  const canVerify = activation ? Boolean(auth.email) : auth.stage === 'mfa'
  useEffect(() => {
    if (!supabase || !canVerify) return
    let active = true
    const client = supabase
    async function loadFactors() {
      if (activation) {
        const state = await staffActivationState()
        if (!active) return
        if (state==='active') { navigate('/admin',{ replace:true }); return }
        if (state!=='mfa_required') { navigate('/admin/activate',{ replace:true }); return }
      }
      const { data,error } = await client.auth.mfa.listFactors()
      if (!active) return
      if (error) { setError('Could not load your verification methods.'); return }
      setFactors(data.totp.map((factor) => ({ id: factor.id, label: factor.friendly_name ?? 'Authenticator' })))
    }
    void loadFactors().catch(() => { if (active) setError('Could not load your verification methods.') })
    return () => { active = false }
  }, [activation, canVerify, factorRefresh, navigate])
  if (auth.stage === 'ready') return <Navigate to={adminHome(auth.access)} replace />
  if (activation && !auth.email && auth.stage !== 'loading') return <Navigate to="/admin/activate" replace />
  if (!activation && !canVerify) return <AdminGuard><></></AdminGuard>

  async function enroll() {
    if (!supabase || busy) return
    setBusy(true); setError('')
    try {
      const factors = await supabase.auth.mfa.listFactors()
      if (factors.error) throw factors.error
      for (const factor of factors.data.all) {
        if (factor.factor_type === 'totp' && factor.status === 'unverified') {
          const removed = await supabase.auth.mfa.unenroll({ factorId: factor.id })
          if (removed.error) throw removed.error
        }
      }
      const { data, error } = await supabase.auth.mfa.enroll({ factorType: 'totp', issuer: 'Platinum Housing Solutions' })
      if (error || !data.totp.qr_code.startsWith('data:image/svg+xml')) throw new Error('Enrollment unavailable')
      setSetup({ id: data.id, qr: data.totp.qr_code, secret: data.totp.secret })
    } catch {
      setError('Unable to set up an authenticator. Try again or contact the account owner.')
    } finally { setBusy(false) }
  }

  async function verify(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const factorId = setup?.id ?? (choice || factors?.[0]?.id)
    if (!supabase || !factorId || busy) return
    const code = String(new FormData(event.currentTarget).get('code')).trim()
    if (!/^\d{6}$/.test(code)) { setError('Enter the six-digit code from your authenticator.'); return }
    setBusy(true); setError('')
    try {
      const result = await supabase.auth.mfa.challengeAndVerify({ factorId, code })
      if (result.error) { setError('Unable to verify the code. Use the current code from your authenticator.'); return }
      if (activation) {
        const state = await staffActivationState(true)
        if (state!=='active') {
          setError('Activation could not be completed. Return to your staff invitation or contact your Super Administrator.')
          return
        }
        navigate('/admin',{ replace:true })
      }
      auth.refresh()
    } catch { setError('Verification is temporarily unavailable.') }
    finally { setBusy(false) }
  }

  return <AuthFrame title={factors?.length === 0 ? 'Set up multi-factor authentication' : 'Verify your sign-in'} description="Use a time-based authenticator to protect access to applicant records.">
    {!factors && !error && <p role="status">Loading verification methods…</p>}
    {!factors && error && <Button variant="outline" onClick={() => { setError(''); setFactorRefresh((n) => n + 1) }}>Retry loading methods</Button>}
    {factors?.length === 0 && !setup && <Button variant="navy" disabled={busy} onClick={() => void enroll()}>Set up an authenticator</Button>}
    {setup && <div className="mb-4">
      <img src={setup.qr} width="180" height="180" alt="Scan this QR code with your authenticator" />
      <p className="text-sm text-muted">Or enter this setup key in the authenticator.</p>
      <code className="mt-1 block break-all text-sm">{setup.secret}</code>
    </div>}
    {(setup || Boolean(factors?.length)) && <form className="grid gap-4" onSubmit={verify}>
      {!setup && factors && factors.length > 1 && <label className="grid gap-1.5 text-sm">Authenticator<select className="admin-input" value={choice || factors[0].id} onChange={(e) => setChoice(e.target.value)}>{factors.map((factor) => <option key={factor.id} value={factor.id}>{factor.label}</option>)}</select></label>}
      <label className="grid gap-1.5 text-sm font-semibold text-navy">Verification code<input className="admin-input" name="code" inputMode="numeric" autoComplete="one-time-code" maxLength={6} required /></label>
      <Button variant="navy" type="submit" disabled={busy}>{busy ? 'Verifying…' : 'Verify code'}</Button>
    </form>}
    {error && <p role="alert" className="mt-4 text-sm font-semibold text-error">{error}</p>}
    <div className="mt-5"><AdminSignOut /></div>
  </AuthFrame>
}

import { useState } from 'react'
import type { FormEvent } from 'react'
import { useNavigate } from 'react-router-dom'
import { Button } from '../../components/ui/Button'
import { customerInviteResumeEnabled, expressHousingEnabled, offerInvitationsEnabled, serviceOffersEnabled, supabase } from '../../lib/supabase'
import { uuidPattern } from '../admin/admin-data'
import { inviteToken } from '../../lib/auth-invitation'
import { Field } from '../admin/AdminReleaseUi'
import { PageHeading, Panel, RecordLink } from '../admin/AdminUi'

type Step = 'verify' | 'password' | 'verify_email' | 'unavailable' | 'expired' | 'accepted'
const continuationKey = 'phs-customer-activation-continuation'
async function activationState(accept = false) {
  const proof = accept ? sessionStorage.getItem(continuationKey) : null
  const response = await supabase?.rpc('customer_portal_activate',{ p_accept:accept, ...(proof ? { p_proof:proof } : {}) })
  if (response?.error) throw response.error
  const data = response?.data
  if (!data || typeof data!=='object' || !('state' in data)) return null
  if (data.state==='pending' && 'proof' in data && typeof data.proof==='string') sessionStorage.setItem(continuationKey,data.proof)
  if (data.state==='accepted' || data.state==='expired' || data.state==='verify_email') sessionStorage.removeItem(continuationKey)
  return data.state
}

export function ActivatePortal() {
  const navigate = useNavigate()
  const [token,setToken] = useState(inviteToken)
  const [step,setStep] = useState<Step>('verify')
  const [pending,setPending] = useState(false)
  const [error,setError] = useState('')
  async function openPortal() {
    let destination = '/portal'
    try {
      if (supabase && customerInviteResumeEnabled) {
        const next = await supabase.rpc('customer_activation_destination',{})
        if (!next.error && next.data && typeof next.data==='object' && !Array.isArray(next.data)) {
          const {caseId,quoteId}=next.data
          if ((expressHousingEnabled || serviceOffersEnabled) && typeof quoteId==='string' && uuidPattern.test(quoteId)) destination='/portal/quotes/'+quoteId
          else if (typeof caseId==='string' && uuidPattern.test(caseId)) destination='/portal/cases/'+caseId
        }
      }
      if (destination==='/portal' && supabase && offerInvitationsEnabled && serviceOffersEnabled) {
        const offer = await supabase.rpc('current_customer_service_offer')
        if (!offer.error && offer.data) destination = '/portal/quotes/' + offer.data
      }
    } catch { /* The portal remains available if offer lookup is temporarily unavailable. */ }
    navigate(destination, { replace: true })
  }

  async function verify() {
    if (!supabase || pending) return
    setPending(true); setError('')
    try {
      if (token) {
        const { error } = await supabase.auth.verifyOtp({ token_hash:token.value,type:token.type })
        if (error) {
          if (error.code==='otp_expired') {
            setToken(null)
            history.replaceState(history.state,'',location.pathname)
            // A used token may have opened this account on this browser before activation completed.
            const current = await activationState().catch(() => null)
            setStep(current==='accepted' ? 'accepted' : 'expired')
          } else setError('The email could not be verified. Check your connection or ask the housing team for a new link.')
          return
        }
        setToken(null)
        history.replaceState(history.state,'',location.pathname)
      }
      const status = await activationState()
      if (status==='pending') setStep('password')
      else if (status==='accepted') setStep('accepted')
      else if (status==='expired' || status==='verify_email') setStep(status)
      else if (status==='sending') setError('The invitation is still being processed. Try again shortly.')
      else setStep('unavailable')
    } catch { setError('This invitation could not be verified. Try again or check with the housing team.') }
    finally { setPending(false) }
  }

  async function finish(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || pending) return
    const form = new FormData(event.currentTarget)
    const password = String(form.get('password') ?? '')
    if (password.length < 12 || password.length > 128) { setError('Choose a password of 12 to 128 characters.'); return }
    if (password!==form.get('confirmation')) { setError('The passwords do not match.'); return }
    setPending(true); setError('')
    try {
      const state = await activationState()
      if (state==='accepted') { setStep('accepted'); return }
      if (state!=='pending') { setStep(state==='expired'||state==='verify_email'?state:'unavailable'); return }
      const changed = await supabase.auth.updateUser({ password })
      const email = changed.data.user?.email
      if (changed.error || !email) { setError('This password could not be saved. Try a different, unique password.'); return }
      const signedIn = await supabase.auth.signInWithPassword({ email,password })
      if (signedIn.error) throw new Error('Password sign-in unavailable')
      const activated = await activationState(true)
      if (activated==='verify_email') { setStep('verify_email'); return }
      if (activated!=='accepted') throw new Error('Activation unavailable')
      await openPortal()
    } catch { setError('Activation could not be confirmed. Retry or contact the housing team.') }
    finally { setPending(false) }
  }

  return <div className="mx-auto max-w-md"><PageHeading title="Activate your customer portal" /><Panel>
    {step==='verify' && <div className="grid gap-4">
      <p>Verify your invitation so you can set a password and view your housing updates.</p>
      <Button variant="navy" onClick={() => void verify()} disabled={pending || !supabase}>{pending?'Verifying…':'Verify invitation'}</Button>
      <RecordLink to="/portal/login">Return to sign-in</RecordLink>
    </div>}
    {step==='password' && <form className="grid gap-4" onSubmit={finish}>
      <p>Choose a unique password with at least 12 characters.</p>
      <Field label="New password"><input className="admin-input" name="password" type="password" autoComplete="new-password" minLength={12} maxLength={128} required /></Field>
      <Field label="Confirm password"><input className="admin-input" name="confirmation" type="password" autoComplete="new-password" minLength={12} maxLength={128} required /></Field>
      <Button variant="navy" type="submit" disabled={pending}>{pending?'Activating…':'Activate and open portal'}</Button>
    </form>}
    {step==='accepted' && <div className="grid gap-4"><p role="status">This account is already active.</p>
      <Button variant="navy" onClick={() => void openPortal()}>Open the portal</Button></div>}
    {(step==='unavailable' || step==='expired') && <div className="grid gap-4">
      <p role="alert">{step==='expired' ? 'This invitation has expired or was already used.' : 'This invitation is unavailable or was revoked.'}</p>
      <p>Contact the housing team for a replacement invitation, or sign in if your account is active.</p><RecordLink to="/portal/login">Return to sign-in</RecordLink>
    </div>}
    {step==='verify_email' && <p role="alert">Open the latest customer invitation in this browser and finish setup in the same tab. Ask the housing team for a fresh invitation if you already used the link.</p>}
    {error && <p className="mt-3 text-error" role="alert">{error}</p>}
  </Panel></div>
}

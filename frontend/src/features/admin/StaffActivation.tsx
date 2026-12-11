import { useState } from 'react'
import type { FormEvent } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import { Button } from '../../components/ui/Button'
import { supabase, staffManagementEnabled } from '../../lib/supabase'
import { inviteToken } from '../../lib/auth-invitation'
import { AuthFrame, PasswordField } from './AdminAuthPages'
import { staffActivationState } from './staff-activation-state'

type Step = 'verify' | 'password' | 'expired' | 'unavailable' | 'active'

export function StaffActivation() {
  const navigate = useNavigate()
  const [token,setToken] = useState(inviteToken)
  const [step,setStep] = useState<Step>('verify')
  const [busy,setBusy] = useState(false)
  const [error,setError] = useState('')

  function show(state: Awaited<ReturnType<typeof staffActivationState>>) {
    if (state==='mfa_required') navigate('/admin/activate/mfa',{ replace:true })
    else if (state==='password' || state==='active' || state==='expired') setStep(state)
    else if (state==='sending') setError('The invitation is still being processed. Try again shortly.')
    else setStep('unavailable')
  }

  async function verify() {
    if (!supabase || busy) return
    setBusy(true); setError('')
    try {
      if (token) {
        const { error } = await supabase.auth.verifyOtp({ token_hash:token.value,type:token.type })
        if (error) {
          if (error.code==='otp_expired') {
            setStep('expired')
            setToken(null)
            history.replaceState(history.state,'',location.pathname)
          } else setError('The invitation could not be verified. Try again or ask your Super Administrator for a new link.')
          return
        }
        setToken(null)
        history.replaceState(history.state,'',location.pathname)
      }
      show(await staffActivationState())
    } catch { setError('The invitation could not be checked. Try again shortly.') }
    finally { setBusy(false) }
  }

  async function setPassword(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || busy) return
    const form = new FormData(event.currentTarget)
    const password = String(form.get('password') ?? '')
    if (password.length<12 || password.length>128 || password!==form.get('confirmation')) {
      setError('Enter a matching password of 12 to 128 characters.'); return
    }
    setBusy(true); setError('')
    try {
      const state = await staffActivationState()
      if (state!=='password') { show(state); return }
      const updated = await supabase.auth.updateUser({ password })
      if (updated.error || !updated.data.user.email) {
        setError('The password could not be saved. Choose a different, unique password.'); return
      }
      const signedIn = await supabase.auth.signInWithPassword({ email:updated.data.user.email,password })
      if (signedIn.error) throw signedIn.error
      show(await staffActivationState())
    } catch { setError('Activation could not continue. Use your invitation link or contact your Super Administrator.') }
    finally { setBusy(false) }
  }

  return <AuthFrame title="Activate your staff account">
    {staffManagementEnabled && supabase ? <>
      {step==='verify' && <div className="grid gap-4">
        <p>Confirm your invitation to create a password and set up an authenticator.</p>
        <Button variant="navy" disabled={busy} onClick={() => void verify()}>{busy ? 'Verifying…' : token ? 'Verify invitation' : 'Continue activation'}</Button>
      </div>}
      {step==='password' && <form className="grid gap-4" onSubmit={setPassword}>
        <PasswordField label="Create a password" minLength={12} maxLength={128} />
        <PasswordField label="Confirm password" name="confirmation" minLength={12} maxLength={128} />
        <Button variant="navy" type="submit" disabled={busy}>{busy ? 'Saving…' : 'Continue to MFA'}</Button>
      </form>}
      {step==='active' && <p role="status">Your staff account is active. Continue to administration to sign in.</p>}
      {step==='expired' && <p role="alert">This invitation has expired or was already used. Ask your Super Administrator for a new invitation.</p>}
      {step==='unavailable' && <p role="alert">This invitation is unavailable or was revoked. Ask your Super Administrator to check its status.</p>}
    </> : <p role="status">Staff activation is currently unavailable. Contact your Super Administrator for help.</p>}
    {error && <p role="alert" className="mt-3 text-error">{error}</p>}
    <Link className="mt-5 inline-block text-navy underline" to={step==='active' ? '/admin' : '/admin/login'}>{step==='active' ? 'Open administration' : 'Return to sign-in'}</Link>
  </AuthFrame>
}

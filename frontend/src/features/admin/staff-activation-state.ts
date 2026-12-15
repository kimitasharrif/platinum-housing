import { supabase } from '../../lib/supabase'

const continuationKey = 'phs-staff-activation-continuation'

export async function staffActivationState(accept = false) {
  const proof = sessionStorage.getItem(continuationKey)
  const response = await supabase?.rpc('staff_activate',{ p_accept:accept, ...(proof ? { p_proof:proof } : {}) })
  if (response?.error) throw response.error
  const data = response?.data
  if (!data || typeof data !== 'object' || !('state' in data)) return null
  if (data.state === 'password' && 'proof' in data && typeof data.proof === 'string') sessionStorage.setItem(continuationKey,data.proof)
  if (data.state === 'active' || data.state === 'expired') sessionStorage.removeItem(continuationKey)
  return data.state
}

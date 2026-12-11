import { supabase } from '../../lib/supabase'

export async function staffActivationState(accept = false) {
  const response = await supabase?.rpc('staff_activate',{ p_accept:accept })
  if (response?.error) throw response.error
  const data = response?.data
  return data && typeof data === 'object' && 'state' in data ? data.state : null
}

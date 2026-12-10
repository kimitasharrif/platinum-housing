import { supabase } from './supabase'

export async function exchangeRecovery(code: string) {
  if (!supabase) return false
  let recovery = false
  const { data: { subscription } } = supabase.auth.onAuthStateChange((event) => {
    if (event === 'PASSWORD_RECOVERY') recovery = true
  })
  try {
    const { data, error } = await supabase.auth.exchangeCodeForSession(code)
    return !error && Boolean(data.session) && recovery
  } finally {
    subscription.unsubscribe()
  }
}

import { useEffect, useState } from 'react'
import type { ReactNode } from 'react'
import type { Session } from '@supabase/supabase-js'
import { supabase } from '../../lib/supabase'
import { authStage } from './auth-state'
import type { AdminAccess } from './auth-state'
import { AdminAuthContext } from './admin-auth-context'

type AccessSnapshot = { token: string; access: AdminAccess | null }

export function AdminAuth({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null)
  const [initialized, setInitialized] = useState(false)
  const [snapshot, setSnapshot] = useState<AccessSnapshot>()
  const [revision, setRevision] = useState(0)
  const token = session?.access_token

  useEffect(() => {
    const client = supabase
    if (!client) return
    let active = true
    let receivedEvent = false
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, next) => {
      if (!active) return
      receivedEvent = true
      setSession(next)
      setInitialized(true)
    })
    void client.auth.getSession().then(({ data }) => {
      if (!active || receivedEvent) return
      setSession(data.session)
      setInitialized(true)
    }, () => { if (active && !receivedEvent) setInitialized(true) })
    return () => { active = false; subscription.unsubscribe() }
  }, [])

  useEffect(() => {
    const client = supabase
    if (!client || !token) return
    let active = true
    async function refresh() {
      if (!client || !token) return
      try {
        const { data, error } = await client.rpc('admin_access')
        const access = error ? null : data as unknown as AdminAccess
        if (access && !access.staff) {
          const workspace = await client.rpc('account_workspace')
          if (!workspace.error) access.workspace = workspace.data
          else if (workspace.error.code !== 'PGRST202') access.workspace = 'unavailable'
        }
        if (active) setSnapshot({ token, access })
      } catch {
        if (active) setSnapshot({ token, access: null })
      }
    }
    void refresh()
    const interval = window.setInterval(() => void refresh(), 60_000)
    const focus = () => { void refresh() }
    window.addEventListener('focus', focus)
    return () => { active = false; window.clearInterval(interval); window.removeEventListener('focus', focus) }
  }, [token, revision])

  const access = snapshot?.token === token ? snapshot?.access : undefined
  return (
    <AdminAuthContext.Provider value={{
      stage: authStage(Boolean(supabase), initialized, Boolean(session), access),
      access, email: session?.user.email,
      refresh: () => setRevision((n) => n + 1),
      signOut: async () => {
        const result = await supabase?.auth.signOut({ scope: 'local' })
        if (result?.error) throw new Error('Unable to sign out. Try again.')
        setSession(null)
        setSnapshot(undefined)
      },
    }}>
      {children}
    </AdminAuthContext.Provider>
  )
}

import { createClient } from 'npm:@supabase/supabase-js@2.120.0'
import { InvitationError } from '../customer-invitations/handler.ts'
import { createStaffInvitationHandler } from './handler.ts'

const env = (name: string) => Deno.env.get(name)?.trim() ?? ''
const url = env('SUPABASE_URL')
const origin = env('PHS_INVITATION_SITE_ORIGIN')
const options = { auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false } } as const
function managedKey(name: string, fallback: string) {
  try { return JSON.parse(env(name) || '{}').default || env(fallback) } catch { return '' }
}
const publicKey = managedKey('SUPABASE_PUBLISHABLE_KEYS','SUPABASE_ANON_KEY')
const secret = managedKey('SUPABASE_SECRET_KEYS','SUPABASE_SERVICE_ROLE_KEY')
const allowedOrigin = /^https:\/\/[a-z0-9.-]+$/i.test(origin) || /^http:\/\/(localhost|127\.0\.0\.1):5173$/.test(origin)

if (env('PHS_STAFF_INVITATIONS_ENABLED') !== 'true' || !url || !publicKey || !secret || !allowedOrigin) {
  Deno.serve((request) => {
    const headers = new Headers({ 'Cache-Control':'no-store', Vary:'Origin' })
    if (allowedOrigin && request.headers.get('Origin')===origin) {
      headers.set('Access-Control-Allow-Origin',origin)
      if (request.method==='OPTIONS') {
        headers.set('Access-Control-Allow-Methods','POST, OPTIONS')
        headers.set('Access-Control-Allow-Headers','apikey, authorization, content-type, x-client-info')
        return new Response(null,{ status:204,headers })
      }
    }
    return Response.json({ state:'unavailable' },{ status:503,headers })
  })
} else {
  const auth = createClient(url,publicKey,options)
  const admin = createClient(url,secret,options)
  async function worker(request: string, actor: string, action: string, user?: string) {
    const { data,error } = await admin.rpc('staff_invitation_worker', { p_request: request, p_actor: actor, p_action: action, p_user: user })
    if (error || !data) throw new Error('Staff invitation operation unavailable')
    return data
  }
  Deno.serve(createStaffInvitationHandler({
    origin,
    async validateSession(token) {
      const { data,error } = await auth.auth.getUser(token)
      return !error && Boolean(data.user)
    },
    async reserve(token,input) {
      const staff = createClient(url,publicKey,{ ...options,global:{ headers:{ Authorization:'Bearer '+token } } })
      const { data,error } = input.reuseIdentity ? await staff.rpc('staff_invitation_reserve_existing',{
        p_request:input.request,p_profile:input.profile,
      }) : await staff.rpc('staff_invitation_reserve',{
        p_request:input.request,p_staff:input.staff,p_profile:input.profile,
      })
      if (error) throw new InvitationError(error.code==='42501' ? 403 : error.code==='P0001' ? 429 :
        ['22023','P0002','23505','23514','23502'].includes(error.code) ? 409 : 503)
      return data
    },
    async dispatch(request,actor) {
      const existing = await admin.rpc('staff_invitation_existing_target',{p_request:request,p_actor:actor})
      if (existing.error && existing.error.code!=='PGRST202') throw new Error('Staff identity unavailable')
      if (existing.data) {
        const target = existing.data
        const { error } = await admin.auth.admin.updateUserById(target.user,{
          app_metadata:{phs_staff_invite:target.staff},
          user_metadata:{phs_staff_name:target.name,phs_staff_role:target.roleLabel},
        })
        if (error) throw new Error('Staff email setup unavailable')
      }
      const target = await worker(request,actor,'resolve')
      let user = target.user
      const metadata = { phs_staff_name:target.name,phs_staff_role:target.roleLabel }
      if (!user) {
        const created = await admin.auth.admin.createUser({ email:target.email,email_confirm:false,
          app_metadata:{ phs_staff_invite:target.staff },user_metadata:metadata })
        user = created.data.user?.id ?? (await worker(request,actor,'resolve')).user
        if (!user) throw new Error('Staff Auth account unavailable')
      }
      await worker(request,actor,'bind',user)
      const redirectTo = origin+'/admin/activate'
      if (target.verified || existing.data) {
        const updated = await admin.auth.admin.updateUserById(user,{ user_metadata:metadata })
        if (updated.error) throw new Error('Staff email setup unavailable')
        const { error } = await auth.auth.signInWithOtp({ email:target.email,options:{ shouldCreateUser:false,emailRedirectTo:redirectTo } })
        if (error) throw new Error('Staff activation email unavailable')
      } else {
        const { data,error } = await admin.auth.admin.inviteUserByEmail(target.email,{ redirectTo,data:metadata })
        if (error || data.user?.id!==user) throw new Error('Staff invitation email unavailable')
      }
      await worker(request,actor,'accepted')
    },
    async failed(request,actor) { await worker(request,actor,'failed') },
  }))
}

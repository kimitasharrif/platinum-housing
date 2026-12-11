import { createClient } from 'npm:@supabase/supabase-js@2.120.0'
import { createInvitationHandler, InvitationError } from './handler.ts'

const env = (name: string) => Deno.env.get(name)?.trim() ?? ''
const url = env('SUPABASE_URL')
const origin = env('PHS_INVITATION_SITE_ORIGIN')
const options = { auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false } } as const
function key(name: string, fallback: string) {
  try { return JSON.parse(env(name) || '{}').default || env(fallback) } catch { return '' }
}
const publicKey = key('SUPABASE_PUBLISHABLE_KEYS','SUPABASE_ANON_KEY')
const secret = key('SUPABASE_SECRET_KEYS','SUPABASE_SERVICE_ROLE_KEY')
const ready = env('PHS_CUSTOMER_INVITATIONS_ENABLED')==='true' && url && publicKey && secret && /^https:\/\/[a-z0-9.-]+$/i.test(origin)
if (!ready) {
  Deno.serve(() => Response.json({ state:'unavailable' },{ status:503,headers:{'Cache-Control':'no-store'} }))
} else {
  const auth = createClient(url,publicKey,options)
  const admin = createClient(url,secret,options)
  async function worker(request: string, actor: string, action: string, user?: string) {
    const { data,error } = await admin.rpc('customer_invitation_worker',{ p_request:request,p_actor:actor,p_action:action,p_user:user })
    if (error || !data) throw new Error('Invitation processing unavailable')
    return data
  }
  Deno.serve(createInvitationHandler({
    origin,
    async validateSession(token) {
      const { data,error } = await auth.auth.getUser(token)
      return !error && Boolean(data.user)
    },
    async reserve(token,input) {
      const staff = createClient(url,publicKey,{ ...options,global:{headers:{Authorization:'Bearer '+token}} })
      const { data,error } = await staff.rpc('customer_invitation_manage',{
        p_customer:input.customer,p_action:'reserve',p_request:input.request,p_case:input.caseId,p_confirmed:input.confirmed,
      })
      if (error) throw new InvitationError(error.code==='42501' ? 403 : error.code==='P0001' ? 429 :
        ['22023','P0002','23505'].includes(error.code) ? 409 : 503)
      return data
    },
    async dispatch(request,actor) {
      const target = await worker(request,actor,'resolve')
      let user = target.user
      if (!user) {
        const created = await admin.auth.admin.createUser({ email:target.email,email_confirm:false,app_metadata:{phs_customer:target.customer} })
        if (created.error || !created.data.user) {
          user = (await worker(request,actor,'resolve')).user
          if (!user) throw new Error('Account setup unavailable')
        } else user = created.data.user.id
      }
      await worker(request,actor,'bind',user)
      const redirectTo = origin+'/portal/activate'
      if (target.verified) {
        const { error } = await auth.auth.signInWithOtp({ email:target.email,options:{ shouldCreateUser:false,emailRedirectTo:redirectTo } })
        if (error) throw new Error('Activation email unavailable')
      } else {
        const { data,error } = await admin.auth.admin.inviteUserByEmail(target.email,{ redirectTo })
        if (error || data.user?.id!==user) throw new Error('Invitation email unavailable')
      }
      await worker(request,actor,'accepted')
    },
    async failed(request,actor) { await worker(request,actor,'failed') },
  }))
}

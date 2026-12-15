import { createClient } from 'npm:@supabase/supabase-js@2.120.0'
import { createInvitationHandler, InvitationError } from './handler.ts'
import { dispatchCustomerInvitation, InvitationProviderRejected, OfferMailOutcomeUnknown } from './dispatch.ts'
import { createHash, timingSafeEqual } from 'node:crypto'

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
    if (error?.code==='42501' && error.message==='Account requires operator review') throw new InvitationError(409,'identity_conflict')
    if (error || !data) throw new Error('Invitation processing unavailable')
    return data
  }
  async function dispatch(request: string,actor: string,automated = false) {
    async function requireCurrentOffer() {
      if (automated) {
        const check=await admin.rpc('offer_invitation_current',{p_dispatch:request})
        if (check.error || check.data!==true) throw Error('Offer invitation unavailable')
      }
    }
    await requireCurrentOffer()
    const reusable = automated ? null : await admin.rpc('customer_invitation_existing_target',{p_request:request,p_actor:actor})
    if (reusable?.error) {
      if (reusable.error.code==='42501') throw new InvitationError(409,'identity_conflict')
      throw new Error('Invitation processing unavailable')
    }
    if (reusable?.data) {
      const { user,customer } = reusable.data
      const { error } = await admin.auth.admin.updateUserById(user,{app_metadata:{phs_customer:customer}})
      if (error) throw new Error('Account setup unavailable')
    }
    return dispatchCustomerInvitation({
      resolve: () => worker(request,actor,'resolve'),
      async create(target) {
        const response = await admin.auth.admin.createUser({
          email:target.email,email_confirm:false,app_metadata:{phs_customer:target.customer},
        })
        return response.data.user?.id
      },
      async bind(user) {
        await worker(request,actor,'bind',user)
        await requireCurrentOffer()
      },
      async send(target,user) {
        const redirectTo = origin+'/portal/activate'
        if (target.verified || reusable?.data) {
          const { error } = await auth.auth.signInWithOtp({ email:target.email,options:{ shouldCreateUser:false,emailRedirectTo:redirectTo } })
          if (error) {
            if (error.status && error.status>=400 && error.status<500) throw new InvitationProviderRejected()
            throw error
          }
        } else {
          const { data,error } = await admin.auth.admin.inviteUserByEmail(target.email,{ redirectTo })
          if (error?.status && error.status>=400 && error.status<500) throw new InvitationProviderRejected()
          if (error || data.user?.id!==user) throw new Error('Invitation email unavailable')
        }
      },
      accepted: () => worker(request,actor,'accepted'),
    })
  }
  const browser = createInvitationHandler({
    origin,
    async validateSession(token) {
      const { data,error } = await auth.auth.getUser(token)
      return !error && Boolean(data.user)
    },
    async reserve(token,input) {
      const staff = createClient(url,publicKey,{ ...options,global:{headers:{Authorization:'Bearer '+token}} })
      const { data,error } = await staff.rpc('customer_invitation_request',{
        p_customer:input.customer,p_request:input.request,p_case:input.caseId,p_confirmed:input.confirmed,
        p_reuse:input.reuseIdentity,p_replace:input.replacePending,
      })
      if (error) throw new InvitationError(error.code==='42501' ? 403 : error.code==='P0001' ? 429 :
        error.code==='23505' ? 409 : 503,error.code==='23505' ? 'duplicate_request' : 'unavailable')
      return data
    },
    async dispatch(request,actor) {
      try { await dispatch(request,actor) }
      catch (error) {
        if (error instanceof OfferMailOutcomeUnknown) throw new InvitationError(502,'submission_unknown',true)
        if (error instanceof InvitationProviderRejected) throw new InvitationError(502,'provider_rejected')
        throw error
      }
    },
    async failed(request,actor) { await worker(request,actor,'failed') },
  })
  const jobSecret = env('PHS_OFFER_INVITATION_JOB_SECRET')
  const digest = (value: string) => createHash('sha256').update(value).digest()
  const expected = digest('Bearer '+jobSecret)
  Deno.serve(async request => {
    if (!new URL(request.url).pathname.endsWith('/offer-jobs')) return browser(request)
    const reply = (status: number) => new Response(null,{status,headers:{'Cache-Control':'no-store'}})
    if (env('PHS_OFFER_INVITATIONS_ENABLED')!=='true' || jobSecret.length<32) return reply(503)
    if (request.method!=='POST') return reply(405)
    if (!timingSafeEqual(expected,digest(request.headers.get('Authorization') ?? ''))) return reply(403)
    try {
      const {data,error} = await admin.rpc('claim_offer_invitation')
      if (error) return reply(503)
      if (!data) return reply(204)
      try { await dispatch(data.request,data.actor,true) }
      catch (error) {
        if (!(error instanceof OfferMailOutcomeUnknown)) await worker(data.request,data.actor,'failed')
        return reply(503)
      }
      return reply(204)
    } catch { return reply(503) }
  })
}

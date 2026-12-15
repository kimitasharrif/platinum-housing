import { createClient } from 'npm:@supabase/supabase-js@2.120.0'
import { createEmailWorker } from './handler.ts'
import { gmailAdapter, officialSender, resendAdapter } from './providers.ts'

const read = (name: string) => Deno.env.get(name)?.trim() ?? ''
const url = read('SUPABASE_URL')
const workerSecret = read('PHS_EMAIL_WORKER_SECRET')
const providerKey = read('PHS_EMAIL_RESEND_API_KEY')
const sender = read('PHS_EMAIL_FROM')
const siteOrigin = read('PHS_EMAIL_SITE_ORIGIN')
const provider = read('PHS_EMAIL_PROVIDER') || 'resend'
const runtimeKeys = read('SUPABASE_SECRET_KEYS')
let serviceKey = read('SUPABASE_SERVICE_ROLE_KEY')
if (runtimeKeys) {
  try {
    const keys = JSON.parse(runtimeKeys) as Record<string, unknown>
    if (typeof keys.default === 'string') serviceKey = keys.default
  } catch { serviceKey = '' }
}
async function configureSender() {
  if (read('PHS_EMAIL_DELIVERY_ENABLED')!=='true') return null
  if (provider==='resend' && providerKey && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(sender))
    return resendAdapter(providerKey,sender)
  if (provider==='gmail') {
    const password=read('PHS_EMAIL_GMAIL_APP_PASSWORD')
    if (!password || sender!==officialSender) return null
    const { default:nodemailer }=await import('npm:nodemailer@10.6.7')
    return gmailAdapter(nodemailer.createTransport({
      host:'smtp.gmail.com',port:465,secure:true,auth:{user:officialSender,pass:password},
      connectionTimeout:5000,greetingTimeout:5000,socketTimeout:8000,
      disableFileAccess:true,disableUrlAccess:true,logger:false,debug:false,
    }))
  }
  return null
}
const send = await configureSender().catch(() => null)
const configured = send && url && serviceKey && workerSecret.length >= 32 && /^https:\/\/[a-z0-9.-]+$/i.test(siteOrigin)
const client = configured ? createClient(url, serviceKey, { auth: { autoRefreshToken: false, persistSession: false } }) : null
const handler = client && send && createEmailWorker({
  workerSecret, siteOrigin,
  async claim() {
    const { data, error } = await client.rpc('notification_email_claim', { p_limit: 10 })
    if (error || !Array.isArray(data)) throw Error('Unable to claim notifications')
    return data
  },
  send,
  async checkConfirmation(item) {
    const {data,error}=await client.rpc('prepare_service_confirmation_email',{p_id:item.id,p_lease:item.lease_token})
    if (error) return {state:'retry'}
    if (data?.state==='cancelled') return {state:'cancelled'}
    return data?.state==='current' && typeof data.email==='string' ? {state:'current',email:data.email} : {state:'retry'}
  },
  async finish(item, outcome) {
    const { data, error } = await client.rpc('notification_email_finish', {
      p_id: item.id, p_lease: item.lease_token, p_state: outcome.status, p_provider_id: outcome.providerId,
    })
    if (error) throw Error('Unable to finish notification')
    return data === true
  },
  async checkReminder(item) {
    const args = { p_id: item.id, p_lease: item.lease_token }
    const check = await client.rpc('notification_reminder_current', args)
    if (check.error) return 'retry'
    if (check.data === true) return 'current'
    const cancel = await client.rpc('cancel_stale_offer_reminder', args)
    return !cancel.error && cancel.data === true ? 'cancelled' : 'retry'
  },
})
Deno.serve(handler || (() => Response.json({ error: 'Delivery unavailable' }, { status: 503 })))

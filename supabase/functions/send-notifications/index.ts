import { createClient } from 'npm:@supabase/supabase-js@2.120.0'
import { createEmailWorker } from './handler.ts'

const read = (name: string) => Deno.env.get(name)?.trim() ?? ''
const url = read('SUPABASE_URL')
const workerSecret = read('PHS_EMAIL_WORKER_SECRET')
const providerKey = read('PHS_EMAIL_RESEND_API_KEY')
const sender = read('PHS_EMAIL_FROM')
const siteOrigin = read('PHS_EMAIL_SITE_ORIGIN')
const runtimeKeys = read('SUPABASE_SECRET_KEYS')
let serviceKey = read('SUPABASE_SERVICE_ROLE_KEY')
if (runtimeKeys) {
  try {
    const keys = JSON.parse(runtimeKeys) as Record<string, unknown>
    if (typeof keys.default === 'string') serviceKey = keys.default
  } catch { serviceKey = '' }
}
const configured = read('PHS_EMAIL_DELIVERY_ENABLED') === 'true' && url && serviceKey && workerSecret.length >= 32 &&
  providerKey && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(sender) && /^https:\/\/[a-z0-9.-]+$/i.test(siteOrigin)
const client = configured ? createClient(url, serviceKey, { auth: { autoRefreshToken: false, persistSession: false } }) : null
const handler = client && createEmailWorker({
  workerSecret, siteOrigin,
  async claim() {
    const { data, error } = await client.rpc('notification_email_claim', { p_limit: 10 })
    if (error || !Array.isArray(data)) throw Error('Unable to claim notifications')
    return data
  },
  async send({ to, subject, text, idempotencyKey }) {
    const response = await fetch('https://api.resend.com/emails', {
      method: 'POST', redirect: 'error', signal: AbortSignal.timeout(5000),
      headers: { Authorization: 'Bearer ' + providerKey, 'Content-Type': 'application/json', 'Idempotency-Key': idempotencyKey },
      body: JSON.stringify({ from: 'Platinum Housing Solutions <' + sender + '>',
        reply_to: 'platinumhousingsolutions@gmail.com', to: [to], subject, text }),
    })
    if (response.status === 429 || response.status >= 500) return { status: 'retry' }
    if (!response.ok) return { status: 'failed' }
    const data = await response.json()
    return typeof data?.id === 'string' && /^[A-Za-z0-9._-]{1,100}$/.test(data.id)
      ? { status: 'sent', providerId: data.id } : { status: 'retry' }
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

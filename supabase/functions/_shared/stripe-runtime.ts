import { createClient } from 'npm:@supabase/supabase-js@2.120.0'
import { stripeAccount, stripeClient } from './stripe.ts'

export function getStripeRuntime() {
  const read = (name: string) => Deno.env.get(name)?.trim() ?? ''
  const account = read('PHS_STRIPE_ACCOUNT')
  const key = read('PHS_STRIPE_SANDBOX_KEY')
  const signingSecret = read('PHS_STRIPE_SANDBOX_WEBHOOK_SECRET')
  const url = read('SUPABASE_URL')
  const serviceKey = read('SUPABASE_SERVICE_ROLE_KEY')
  const origin = read('PHS_STRIPE_SITE_ORIGIN')
  // Require an isolated frontend. No live Stripe key or production website can
  // reach this runtime while refund/dispute automation and live rollout are pending.
  if (read('PHS_STRIPE_SANDBOX_ENABLED') !== 'true' || !stripeAccount.test(account) ||
    !/^(sk|rk)_test_[A-Za-z0-9_]+$/.test(key) || !signingSecret.startsWith('whsec_') || !url || !serviceKey ||
    origin === 'https://platinum-housing-solutions.vercel.app' || new URL(url).hostname === 'pidxyvgyetusvseioupp.supabase.co' ||
    !/^https:\/\/[a-z0-9.-]+$/i.test(origin)) return null
  const stripe = stripeClient(key)
  const db = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } })
  async function verifyAccount() {
    const merchant = await stripe('account')
    if (merchant?.object !== 'account' || merchant.id !== account) throw new Error('Stripe merchant mismatch')
  }
  return { account, origin, signingSecret, stripe, db, verifyAccount }
}

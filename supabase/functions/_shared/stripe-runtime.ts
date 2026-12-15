import { createClient } from 'npm:@supabase/supabase-js@2.120.0'
import { stripeAccount, stripeClient, stripeLiveClient, stripeSession } from './stripe.ts'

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
  return { account, origin, signingSecret, stripe, db, verifyAccount, livemode:false, checkoutEnabled:true,
    sessionPattern:stripeSession, rpcPrefix:'stripe_' }
}

export function getStripeLiveRuntime() {
  const read = (name: string) => Deno.env.get(name)?.trim() ?? ''
  const account=read('PHS_STRIPE_LIVE_ACCOUNT')
  const key=read('PHS_STRIPE_LIVE_KEY')
  const signingSecret=read('PHS_STRIPE_LIVE_WEBHOOK_SECRET')
  const url=read('SUPABASE_URL')
  const serviceKey=read('SUPABASE_SERVICE_ROLE_KEY')
  const origin=read('PHS_STRIPE_LIVE_SITE_ORIGIN')
  if (read('PHS_STRIPE_LIVE_EVENTS_ENABLED')!=='true' || !stripeAccount.test(account) ||
    !/^(sk|rk)_live_[A-Za-z0-9_]+$/.test(key) || !signingSecret.startsWith('whsec_') || !serviceKey ||
    url.replace(/\/$/,'')!=='https://pidxyvgyetusvseioupp.supabase.co' ||
    origin!=='https://platinum-housing-solutions.vercel.app') return null
  if (key===read('PHS_STRIPE_SANDBOX_KEY') || signingSecret===read('PHS_STRIPE_SANDBOX_WEBHOOK_SECRET')) return null
  const stripe=stripeLiveClient(key)
  const db=createClient(url,serviceKey,{auth:{persistSession:false,autoRefreshToken:false}})
  async function verifyAccount(forCheckout=false) {
    const merchant=await stripe('account')
    if (merchant?.object!=='account' || merchant.id!==account || (forCheckout && merchant.charges_enabled!==true))
      throw new Error('Stripe live merchant unavailable')
  }
  return { account,origin,signingSecret,stripe,db,verifyAccount,livemode:true,
    checkoutEnabled:read('PHS_STRIPE_LIVE_CHECKOUT_ENABLED')==='true',
    sessionPattern:/^cs_live_[A-Za-z0-9]{4,120}$/,rpcPrefix:'stripe_live_' }
}

export type StripeRuntime = NonNullable<ReturnType<typeof getStripeRuntime> | ReturnType<typeof getStripeLiveRuntime>>

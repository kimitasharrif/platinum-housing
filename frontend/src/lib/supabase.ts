import { createClient } from '@supabase/supabase-js'
import type { Database } from '../types/database.types'

const env = import.meta.env
const url = env.VITE_SUPABASE_URL?.trim() ?? ''
const publishableKey = env.VITE_SUPABASE_PUBLISHABLE_KEY?.trim() ?? ''

function safeSupabaseOrigin(input: string) {
  try {
    const address = new URL(input)
    return address.href === address.origin + '/' &&
      (address.protocol === 'https:' || (address.protocol === 'http:' && ['localhost', '127.0.0.1', '[::1]'].includes(address.hostname)))
  } catch {
    return false
  }
}

export const supabase = safeSupabaseOrigin(url) && /^sb_publishable_[A-Za-z0-9_-]+$/.test(publishableKey)
  ? createClient<Database>(url, publishableKey, {
    auth: { flowType: 'pkce', persistSession: true, autoRefreshToken: true, detectSessionInUrl: false },
  })
  : null

const siteKey = env.VITE_CAPTCHA_SITE_KEY?.trim() ?? ''
const noticeVersion = env.VITE_SCREENING_NOTICE_VERSION?.trim() ?? ''
const privacyUrl = env.VITE_SCREENING_PRIVACY_URL?.trim() ?? ''

function usablePrivacyUrl(input: string) {
  try {
    if (input.startsWith('/') && !input.startsWith('//') && !input.includes('\\')) return true
    const parsed = new URL(input)
    return parsed.protocol === 'https:' && !parsed.username && !parsed.password
  } catch {
    return false
  }
}

export const screeningConfig = {
  live: env.VITE_SCREENING_LIVE === 'true' && Boolean(supabase && siteKey && /^[A-Za-z0-9._-]{1,64}$/.test(noticeVersion) && usablePrivacyUrl(privacyUrl)),
  relay: Boolean(supabase && !['localhost', '127.0.0.1', '[::1]'].includes(new URL(url).hostname)),
  siteKey, noticeVersion, privacyUrl,
}

export const rentalApplicationsEnabled = env.VITE_RENTAL_APPLICATIONS === 'true'
export const releaseOperationsEnabled = env.VITE_RELEASE_2_OPERATIONS === 'true'
export const customerInvitationsEnabled = env.VITE_CUSTOMER_INVITATIONS === 'true'
export const staffManagementEnabled = env.VITE_STAFF_MANAGEMENT === 'true'
export const serviceOffersEnabled = env.VITE_SERVICE_OFFERS === 'true'
export const stripeSandboxEnabled = env.VITE_STRIPE_SANDBOX === 'true'
export const stripeLiveEnabled = env.VITE_STRIPE_LIVE === 'true'
export const serviceDocumentsEnabled = env.VITE_SERVICE_DOCUMENTS === 'true'
export const offerInvitationsEnabled = env.VITE_OFFER_INVITATIONS === 'true'
export const stripeAdjustmentsEnabled = env.VITE_STRIPE_ADJUSTMENTS === 'true'
export const automationQueueEnabled = env.VITE_AUTOMATION_QUEUE === 'true'
export const propertyDirectoryEnabled = env.VITE_PROPERTY_DIRECTORY !== 'false'
export const customerInviteResumeEnabled = env.VITE_CUSTOMER_INVITE_RESUME !== 'false'
export const customerOtpEnabled = env.VITE_CUSTOMER_OTP === 'true'
export const expressHousingEnabled = env.VITE_EXPRESS_HOUSING !== 'false'

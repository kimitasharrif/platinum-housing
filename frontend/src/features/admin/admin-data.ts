import { useEffect, useState } from 'react'
import { offerInvitationsEnabled, supabase } from '../../lib/supabase'
import type { Database, Json } from '../../types/database.types'
import { hashOfferToken } from '../../lib/service-offer-link'

type Functions = Database['public']['Functions']
type AdminFunction = Exclude<keyof Functions, 'publish_catalog' | 'submit_screening' | 'screening_rate_limit'>
type Args<K extends AdminFunction> = Functions[K]['Args']

function friendly(code: string, message: string) {
  if (code === '42501') return 'Your current session does not have permission for this operation.'
  if (code === 'P0002') return 'This record is unavailable.'
  if (code === '40001') return 'The record changed. Close this form, reload the record, and try again.'
  if (code === '23505') return message === 'IDEMPOTENCY_CONFLICT' ? 'This request conflicts with an earlier attempt.' : 'A record like this already exists.'
  if (['23502', '23514', '22P02', '22023', '22007', '22008', '23503'].includes(code)) {
    return 'The action does not fit the current state or contains an invalid value.'
  }
  return 'The request could not be completed. Please try again.'
}

export class AdminDataError extends Error {
  readonly permissionDenied: boolean
  constructor(message: string, permissionDenied = false) {
    super(message)
    this.permissionDenied = permissionDenied
  }
}

async function request<K extends AdminFunction>(name: K, args: Args<K>) {
  if (!supabase) throw new AdminDataError('Administration is unavailable.')
  const { data, error } = await supabase.rpc(name, args)
  if (error) throw new AdminDataError(friendly(error.code, error.message), error.code === '42501')
  return data
}

export function useAdminQuery<T, K extends AdminFunction>(name: K, args: Args<K>, enabled = true) {
  const [revision, setRevision] = useState(0)
  const signature = JSON.stringify(args)
  const key = name + ':' + signature + ':' + revision
  const [result, setResult] = useState<{ key: string; data?: T; error?: string; permissionDenied?: boolean }>()
  useEffect(() => {
    if (!enabled) return
    let active = true
    void request(name, JSON.parse(signature) as Args<K>).then(
      (data) => { if (active) setResult({ key, data: data as unknown as T }) },
      (error: unknown) => {
        if (active) setResult({ key, error: error instanceof AdminDataError ? error.message : 'Unable to load this view.',
          permissionDenied: error instanceof AdminDataError && error.permissionDenied })
      },
    )
    return () => { active = false }
  }, [name, signature, key, enabled])
  const current = enabled && result?.key === key ? result : undefined
  return { data: current?.data, error: current?.error, permissionDenied: current?.permissionDenied,
    busy: enabled && !current, reload: () => setRevision((n) => n + 1) }
}

export async function runAdminCommand(action: string, id: string | null, payload: Json, key: string) {
  return await request('admin_command', { p_action: action, p_id: id ?? undefined, p_payload: payload, p_key: key }) as { id?: string; version?: number }
}

export async function runReleaseCommand(action: string, id: string | null, payload: Json, key: string) {
  const domain = /^(landlord|property|match)\./.test(action) ? 'inventory_command' : 'billing_command'
  // PostgreSQL accepts a null UUID for create commands. Generated RPC types omit argument nullability.
  return await request(domain, { p_action: action, p_id: id as string, p_payload: payload, p_key: key }) as { id?: string; version?: number }
}

export async function approveServiceOffer(quote: string, version: number, token: string, requestId: string, confirmed = false) {
  const args = {
    p_quote: quote, p_version: version, p_request: requestId, p_token_hash: await hashOfferToken(token),
  }
  if (offerInvitationsEnabled) await request('approve_service_offer_with_invitation', { ...args, p_confirmed: confirmed })
  else await request('approve_service_offer', args)
  return { id: token }
}

export function runApplicationCommand(staff: boolean, invoice: string, action: string, version: number | null, payload: Json = {}) {
  return request('rental_application_command', { p_staff: staff, p_invoice: invoice, p_action: action,
    p_version: version ?? undefined, p_payload: payload })
}

export async function runStaffCommand(action: string, id: string | null, profile: Json) {
  if (!id) throw new AdminDataError('This staff account is unavailable.')
  await request('staff_account_manage', { p_staff:id,p_action:action,p_profile:profile })
  return {}
}

export function setNotificationEmailPreference(enabled: boolean) {
  return request('notification_email_preference', { p_enabled: enabled })
}

export function sendCaseMessage(staff: boolean, caseId: string, messageId: string, template: string) {
  return request('case_messages_send', { p_staff: staff, p_case: caseId, p_message_id: messageId, p_template: template })
}

export async function prepareCustomerInvite(_action: string, customer: string | null, payload: Json) {
  if (!customer || typeof payload !== 'string' || !uuidPattern.test(payload)) {
    throw new AdminDataError('Enter the verified Auth user UUID.')
  }
  return await request('prepare_customer_invite', { p_customer: customer, p_expected_user: payload }) as { id?: string }
}

export const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

export function useReleasePage() {
  const [cursors, setCursors] = useState<(string | undefined)[]>([undefined])
  return {
    after: cursors.at(-1), number: cursors.length,
    next: (id: string) => setCursors((current) => [...current, id]),
    previous: () => setCursors((current) => current.length > 1 ? current.slice(0, -1) : current),
    reset: () => setCursors([undefined]),
  }
}

export type Page<T> = { items: T[]; nextCursor: string | null }
export type StaffMember = { id: string; name: string; screening: boolean; cases: boolean }
export type ScreeningRow = {
  id: string; reference: string; status: string; submitted_at: string; assigned_to: string | null
  city_or_area: string; budget_cents: number; customer_display: string; assigned_name: string | null
}
export type CustomerRow = {
  id: string; first_name: string; last_name: string; email: string | null; phone: string | null
  preference: string; status: string; updated_at: string
}
export type CaseRow = {
  id: string; reference: string; status: string; assigned_to: string; next_step: string | null
  updated_at: string; customer_display: string; assigned_name: string | null
}
export type Activity = { action: string; created_at: string; details?: { from?: string; to?: string } }
export type Note = { id: string; body: string; created_at: string; author: string | null }
export type ScreeningDetail = {
  id: string; reference: string; status: string; assigned_to: string | null; version: number; submitted_at: string
  city_or_area: string; state: string | null; budget_cents: number; bedrooms: number; housing_type: string | null
  prior_evictions: boolean; verifiable_income: boolean; move_timeframe: string; desired_move_on: string | null
  funds_status: string; notes: string | null; case_id: string | null; has_case: boolean; customer: CustomerRow
  reviews: { id: string; outcome: string; internal_note: string | null; follow_up_at: string | null; created_at: string; author: string | null }[]
  activity: Activity[]
}
export type CustomerDetail = CustomerRow & {
  screenings: { id: string; reference: string; status: string; submitted_at: string }[]
  cases: { id: string; reference: string; status: string; updated_at: string }[]
  notes: Note[]; activity: Activity[]
}
export type CaseDetail = CaseRow & {
  version: number; screening_id: string; screening_reference: string; customer_id: string; notes: Note[]
  history: { id: string; from_state: string | null; to_state: string; reason: string; created_at: string; author: string | null }[]
  activity: Activity[]
}

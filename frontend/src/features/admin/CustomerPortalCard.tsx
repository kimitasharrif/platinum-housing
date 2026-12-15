import { useState } from 'react'
import { useSearchParams } from 'react-router-dom'
import { FunctionsHttpError } from '@supabase/supabase-js'
import { Button } from '../../components/ui/Button'
import { customerInvitationsEnabled, supabase } from '../../lib/supabase'
import type { Json } from '../../types/database.types'
import type { CustomerDetail } from './admin-data'
import { AdminDataError, useAdminQuery } from './admin-data'
import { CommandDialog, Facts, LoadState, Panel, RecordLink } from './AdminUi'
import { InvitationReadiness } from './InvitationReadiness'
import { dateTime, formText } from './admin-format'

export const COMMUNICATION_SENDER = 'platinumhousingsolutions@gmail.com'
type Status = {
  account: string; emailVerified: boolean; state: string; lastInvitation: string | null
  activatedAt: string | null; lastSignIn: string | null; history: { created_at: string; state: string }[]
}
const labels: Record<string, string> = {
  unlinked: 'Awaiting activation', active: 'Active', suspended: 'Suspended', not_invited: 'Not invited',
  sending: 'Sending', pending: 'Pending acceptance', provider_accepted: 'Accepted for sending',
  accepted: 'Accepted by customer', revoked: 'Revoked', expired: 'Expired', delivery_failed: 'Delivery failed',
  submission_unknown: 'Email submission needs review',
}

const invitationErrors: Record<string,string> = {
  already_linked: 'This customer is already linked. Review their portal status, or direct them to password recovery if the account is active.',
  ineligible_status: 'This customer is currently ineligible for a new portal invitation. Refresh and review their account status.',
  case_conflict: 'This case is unavailable for this invitation. Choose another case belonging to this customer or send without a case.',
  identity_review: 'An eligible sign-in account already uses this email. Confirm the account belongs to this customer before using it.',
  identity_conflict: 'This address requires operator review before a customer invitation can be sent. Ask your Super Administrator to review the existing association.',
  pending_invitation: 'There is already an active invitation. Review it before choosing Resend invitation or Revoke invitation.',
  duplicate_request: 'This request conflicts with an earlier invitation attempt. Reopen the form to start a new request.',
  expired_invitation: 'The earlier invitation has expired. Reopen the form and choose Resend invitation.',
  invalid_email: 'Save a valid, verified contact address on the customer profile before inviting them.',
  previous_failure: 'This invitation attempt has already failed. Review the history and reopen the form to start a new request.',
  submission_unknown: 'Email submission could not be confirmed. Verify the outcome before resending. Revoke the outstanding link before sending a replacement.',
  provider_rejected: 'The email provider rejected this submission. Review delivery and reopen the form to retry after correcting it.',
  delivery_failed: 'Account setup or email submission failed. Review the invitation history before starting a new request.',
  cancelled: 'This request was revoked. Review the history and open a new invitation if appropriate.',
}

class CustomerInvitationError extends AdminDataError {
  readonly state: string
  constructor(state: string) { super(invitationErrors[state]); this.state = state }
}

async function manage(action: string, customer: string | null, payload: Json, request: string) {
  if (!supabase || !customer) throw new AdminDataError('Customer portal management is unavailable.')
  if (action === 'send') {
    if (!customerInvitationsEnabled) throw new AdminDataError('Invitation delivery is paused.')
    if (!payload || typeof payload !== 'object' || Array.isArray(payload)) throw new AdminDataError('Confirm the recipient before sending.')
    const { data,error } = await supabase.functions.invoke<{ state: string }>('customer-invitations',{
      body: { customer, request, ...payload }, timeout: 20_000,
    })
    if (error instanceof FunctionsHttpError) {
      const status = error.context.status
      const body: { state?: unknown } | null = await error.context.json().catch(() => null)
      const state = body?.state
      if (typeof state==='string' && Object.hasOwn(invitationErrors,state)) throw new CustomerInvitationError(state)
      if (status===429) throw new AdminDataError('Please wait before resending. This customer may have reached the daily invitation limit.')
      if (status===403) throw new AdminDataError('Your current session cannot send this invitation. Confirm your staff access and MFA.')
      if (status===409) throw new AdminDataError('The invitation could not start. Review the refreshed account and invitation status.')
      if (status===502) throw new AdminDataError('The invitation outcome could not be confirmed. Review the invitation history before retrying.')
      if (status===503) throw new AdminDataError('Customer invitation delivery is unavailable. Ask a Super Administrator to check Auth email under Settings → Integrations.')
    }
    if (error || (data?.state!=='provider_accepted' && data?.state!=='sending')) throw new AdminDataError('Sending could not be confirmed. Review the invitation history.')
    return { id: data.state }
  }
  const { error } = await supabase.rpc('customer_invitation_manage',{ p_customer:customer,p_action:action })
  if (error) throw new AdminDataError('The portal action could not be completed. Reload and check the account status.')
  return {}
}

export function CustomerPortalCard({ customer }: { customer: CustomerDetail }) {
  const status = useAdminQuery<Status,'customer_invitation_manage'>('customer_invitation_manage',{ p_customer:customer.id })
  const [selectedAction,setAction] = useState<'send'|'revoke'|'suspend'|'restore'|null>(null)
  const [identityReview,setIdentityReview] = useState(false)
  const [replacePending,setReplacePending] = useState(false)
  const [feedback,setFeedback] = useState('')
  const [search,setSearch] = useSearchParams()
  const item = status.data
  const plannedCase = search.get('inviteCase')
  const initialCase = customer.cases.find(candidate => candidate.id===plannedCase)?.id
  const plannedInvite = initialCase && item?.account==='unlinked' && customer.status==='provisional' && customer.email
  const action = selectedAction ?? (plannedInvite ? 'send' : null)
  const replacing = selectedAction ? replacePending : item?.state==='pending'
  const name = customer.first_name + ' ' + customer.last_name
  const titles = {send:'Invite customer',revoke:'Revoke invitation',suspend:'Suspend portal access',restore:'Restore portal access'}
  const dates = (date: string | null) => date ? dateTime(date) : 'Unavailable'
  function close() {
    if (plannedCase) setSearch(previous => {const next=new URLSearchParams(previous);next.delete('inviteCase');return next},{replace:true})
    setAction(null); status.reload()
  }

  return <div id="customer-portal"><Panel title="Customer portal">
    {!customerInvitationsEnabled && <div className="mb-4"><InvitationReadiness audience="customer" /></div>}
    <Facts items={[[ 'Customer', name ],[ 'Saved email', customer.email ?? 'No email saved' ]]} />
    <LoadState busy={status.busy} error={status.error} retry={status.reload} />
    {feedback && <p role="status" className="mb-3">{feedback}</p>}
    {item && <div className="mt-4">
      <Facts items={[
        ['Portal account',labels[item.account]],[ 'Verified email', item.emailVerified ? 'Verified' : 'Unverified' ],
        ['Invitation',labels[item.state]],[ 'Last invitation',dates(item.lastInvitation) ],
        ['Activated',dates(item.activatedAt)],[ 'Last successful sign-in',dates(item.lastSignIn) ],
      ]}/>
      {!!customer.cases.length && <ul className="mt-3 flex flex-wrap gap-3 text-sm" aria-label="Associated housing cases">
        {customer.cases.map(item => <li key={item.id}><RecordLink to={'/admin/cases/'+item.id}>{item.reference}</RecordLink></li>)}
      </ul>}
      <div className="mt-4 flex flex-wrap gap-2">
        {customer.status==='provisional' && customer.email && item.account==='unlinked' && !['sending','submission_unknown'].includes(item.state) &&
          <Button variant="navy" onClick={() => {
            setIdentityReview(false); setReplacePending(item.state==='pending'); setAction('send')
          }}>{item.state==='not_invited' ? 'Invite customer' : 'Resend invitation'}</Button>}
        {['pending','sending','submission_unknown'].includes(item.state) && <Button variant="outline" onClick={() => setAction('revoke')}>Revoke invitation</Button>}
        {item.account==='active' && <Button variant="outline" onClick={() => setAction('suspend')}>Suspend portal access</Button>}
        {item.account==='suspended' && <Button variant="outline" onClick={() => setAction('restore')}>Restore portal access</Button>}
      </div>
      {!customer.email && <p className="mt-3 text-sm">Save a verified contact destination before inviting this customer.</p>}
      <details className="mt-4"><summary className="cursor-pointer font-semibold">Invitation history</summary>
        {item.history.length ? <ul className="mt-2 divide-y divide-line text-sm">{item.history.map((entry,index) =>
          <li className="py-2" key={entry.created_at+index}>{dates(entry.created_at)} · {labels[entry.state] ?? entry.state}</li>)}</ul>
          : <p className="mt-2 text-sm">No automated delivery attempts yet.</p>}
      </details>
    </div>}
    {action && <CommandDialog title={titles[action]} action={action} id={customer.id} run={async (...args) => {
      try { return await manage(...args) }
      catch (error) {
        if (error instanceof CustomerInvitationError && error.state==='identity_review') setIdentityReview(true)
        status.reload()
        throw error
      }
    }} onClose={close}
      submitDisabled={action==='send' && (!customerInvitationsEnabled || item?.state==='submission_unknown' || item?.state==='sending')}
      submitLabel={action==='send' ? 'Send invitation' : titles[action]}
      format={form => action==='send' ? { confirmed:form.has('confirmed'),caseId:formText(form,'caseId') || undefined,
        ...(form.has('reuseIdentity') ? {reuseIdentity:true} : {}), ...(replacing ? {replacePending:true} : {}) } : {}}
      onDone={result => {
        setFeedback(action==='send' ? result==='sending' ? 'Invitation processing is in progress.' :
          'Invitation accepted for sending. The customer must verify their email to activate access.' : 'Portal access status updated.')
        close()
      }}>
      {action==='send' ? <>
        {!customerInvitationsEnabled && <InvitationReadiness audience="customer" />}
        <Facts items={[[ 'Customer',name ],[ 'To',customer.email ],[ 'From','Platinum Housing Solutions <'+COMMUNICATION_SENDER+'>' ]]} />
        {replacing && <p className="text-sm text-muted">Sending a replacement revokes the pending invitation.</p>}
        {customer.cases.length>0 && <label className="grid gap-2">Related housing case<select name="caseId" className="admin-input" defaultValue={initialCase??''}>
          <option value="">No case selected</option>{customer.cases.map(item => <option key={item.id} value={item.id}>{item.reference}</option>)}
        </select></label>}
        {customer.cases.length>0 && <p className="text-sm text-muted">Select a case to help the customer resume it after activation. If that case has a current approved offer, the customer can continue to the offer.</p>}
        <div className="overflow-hidden rounded-panel border border-line text-sm">
          <p className="border-b-4 border-gold bg-deep-navy p-3 font-semibold text-white">Platinum Housing Solutions</p>
          <div className="p-3"><p className="font-semibold">Email preview</p>
          <p className="mt-2">You’re invited to the Platinum Housing Solutions portal. Use the secure link to verify this email, create a password, and view your housing updates. The setup link expires in one hour.</p>
          </div>
        </div>
        <p className="text-sm text-muted">Confirm the destination through an established contact channel. An invitation uses the saved email and contains no private screening or payment details.</p>
        <label className="flex items-start gap-3 text-sm leading-5"><input className="mt-0.5 size-4 shrink-0 accent-navy" type="checkbox" name="confirmed" required />
          <span>I confirmed the customer’s identity and email destination.</span></label>
        {identityReview && <label className="flex items-start gap-3 text-sm leading-5"><input className="mt-0.5 size-4 shrink-0 accent-navy" type="checkbox" name="reuseIdentity" required />
          <span>I confirmed that the existing sign-in account belongs to this customer and should be used for portal activation.</span></label>}
      </> : <p>{action==='revoke' ? 'Any outstanding invitation will stop granting portal access.' : action==='suspend' ?
        'This linked account will lose access to customer records immediately.' : 'This will restore access for the same verified linked account.'}</p>}
    </CommandDialog>}
  </Panel></div>
}

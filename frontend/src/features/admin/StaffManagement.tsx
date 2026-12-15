import { useState } from 'react'
import type { FormEvent } from 'react'
import { FunctionsHttpError } from '@supabase/supabase-js'
import { useParams } from 'react-router-dom'
import { Button } from '../../components/ui/Button'
import { staffManagementEnabled, supabase } from '../../lib/supabase'
import type { Json } from '../../types/database.types'
import { AdminDataError, runStaffCommand, useAdminQuery, useReleasePage, uuidPattern } from './admin-data'
import type { Page } from './admin-data'
import { dateTime, formText, statusLabel } from './admin-format'
import { Field } from './AdminReleaseUi'
import { CommandDialog, Facts, LoadState, PageHeading, Panel, RecordLink } from './AdminUi'
import { InvitationReadiness } from './InvitationReadiness'

type StaffRow = { id: string; name: string; email: string | null; status: string; roles: string[]; mfa: boolean }
type StaffRole = { code: string; label: string; permissions: { code: string; description: string }[] }
type StaffDirectory = Page<StaffRow> & { roles: StaffRole[]; counts: { total: number; active: number; pending: number; suspended: number } }
type StaffDetail = StaffRow & {
  editable: boolean; phone: string | null; title: string | null; department: string | null
  last_sign_in_at: string | null; activated_at: string | null
  history: { created_at: string; expires_at: string; state: string }[]
  activity: { action: string; created_at: string }[]
}
type StaffReadiness = {
  authCreated: boolean; emailVerified: boolean; staffProfile: boolean; roleAssigned: boolean
  invitationSubmitted: boolean; activationComplete: boolean; mfaEnrolled: boolean; active: boolean
}

const accountStates = { active: 'Active', pending: 'Pending invitation', suspended: 'Suspended', revoked: 'Invitation revoked' }
const statusName = (state: string) => accountStates[state as keyof typeof accountStates] ?? statusLabel(state)
const invitationStates: Record<string, string> = {
  sending: 'Sending', provider_accepted: 'Accepted for delivery', failed: 'Delivery failed',
  revoked: 'Revoked', accepted: 'Activated by staff member', expired: 'Expired',
}
const activityLabels: Record<string, string> = {
  'staff.invite_requested': 'Invitation requested', 'staff.invite_provider_accepted': 'Email accepted for delivery',
  'staff.invite_existing_identity': 'Existing sign-in account selected for activation',
  'staff.invite_failed': 'Invitation delivery failed', 'staff.activated': 'Account activated',
  'staff.role_changed': 'Role assignment changed', 'staff.role_updated': 'Role assignment changed',
  'staff.edit': 'Profile updated', 'staff.role': 'Role updated', 'staff.suspend': 'Account suspended',
  'staff.restore': 'Account reactivated', 'staff.revoke': 'Invitation revoked', 'staff.revoke_sessions': 'Staff sessions revoked',
}
const roleName = (roles: StaffRole[], role: string) => roles.find(item => item.code === role)?.label ?? statusLabel(role)
const deliveryNotice = 'Staff invitations are paused. The official Gmail SMTP sender and activation emails must be verified before sending or resending.'

async function inviteStaff(_action: string, id: string | null, profile: Json, request: string) {
  if (!staffManagementEnabled) throw new AdminDataError(deliveryNotice)
  if (!supabase) throw new AdminDataError('Staff invitations are unavailable.')
  const { reuseIdentity, ...staffProfile } = profile as { reuseIdentity?: true } & Record<string, Json>
  const { data, error } = await supabase.functions.invoke<{ state: string }>('staff-invitations', {
    body: id ? { request, staff: id } : { request, profile: staffProfile, ...(reuseIdentity ? { reuseIdentity } : {}) }, timeout: 20_000,
  })
  if (error instanceof FunctionsHttpError) {
    const status = error.context.status
    if (status === 401 || status === 403) throw new AdminDataError('A current Super Administrator session with MFA is required.', true)
    if (status === 429) throw new AdminDataError('Wait before sending another invitation. The invitation limit may have been reached.')
    if (status === 409) throw new AdminDataError('Review existing staff and customer records. If this is the intended staff member’s existing sign-in account, confirm that selection before trying again.')
    if (status === 502) throw new AdminDataError('Email delivery could not be confirmed. Check the invitation history and have an operator verify Supabase SMTP before resending.')
    if (status === 503) throw new AdminDataError('Staff invitation delivery is unavailable. Ask an operator to check the staff invitation service and its SMTP configuration.')
  }
  if (error || !data || !['provider_accepted', 'sending'].includes(data.state)) {
    throw new AdminDataError('The invitation could not be confirmed. Review the invitation history before retrying.')
  }
  return { id: data.state }
}

function ProfileFields({ staff }: { staff?: StaffDetail }) {
  return <>
    <Field label="Full name"><input className="admin-input" name="name" autoComplete="name" maxLength={120} defaultValue={staff?.name} required /></Field>
    {!staff && <Field label="Email address"><input className="admin-input" type="email" name="email" autoComplete="email" maxLength={254} required /></Field>}
    <Field label="Phone number (optional)"><input className="admin-input" type="tel" name="phone" autoComplete="tel"
      pattern="\+[1-9][0-9]{7,14}" maxLength={16} title="International format, including + and country code" placeholder="+1…" defaultValue={staff?.phone ?? ''} /></Field>
    <Field label="Job title (optional)"><input className="admin-input" name="title" autoComplete="organization-title" maxLength={100} defaultValue={staff?.title ?? ''} /></Field>
    <Field label="Department (optional)"><input className="admin-input" name="department" maxLength={100} defaultValue={staff?.department ?? ''} /></Field>
  </>
}

function RoleField({ roles, current }: { roles: StaffRole[]; current?: string }) {
  const [selection, setSelection] = useState(current ?? '')
  const selected = roles.find(role => role.code === selection && role.code !== 'super_admin')
  return <>
    <Field label="Role"><select className="admin-input" name="role" value={selection} onChange={event => setSelection(event.target.value)} required>
    <option value="" disabled>Select a staff role</option>
    {roles.filter(role => role.code !== 'super_admin').map(role => <option value={role.code} key={role.code}>{role.label}</option>)}
    </select></Field>
    <div aria-live="polite" className="text-sm text-navy">
      {selection === 'admin' && <p>Administrator access covers assigned screening requests, customers and cases. Only Super Administrators can manage staff.</p>}
      {selection === 'finance_officer' && <p>Finance officers record payments and verify payments recorded by someone else.</p>}
      {selected && <details className="mt-2">
        <summary className="cursor-pointer font-semibold">Review permissions for {selected.label}</summary>
        <ul className="mt-2 list-disc pl-5">{selected.permissions.map(permission =>
          <li key={permission.code}>{permission.description}</li>)}</ul>
      </details>}
    </div>
  </>
}

function profileFrom(form: FormData) {
  const values = { name: formText(form,'name') }
  return { ...values, ...Object.fromEntries(['phone','title','department'].map(field => [field,formText(form,field)]).filter(([,value]) => value)) }
}

function inviteMessage(state?: string) {
  return state === 'sending' ? 'The invitation is being processed. Check the invitation history for delivery status.'
    : 'Supabase accepted the invitation email for delivery. The account remains pending until activation and MFA are complete.'
}

export function StaffManagement() {
  const [filters,setFilters] = useState<{ search?: string; role?: string; status?: string }>({})
  const [dialog,setDialog] = useState(false)
  const [feedback,setFeedback] = useState('')
  const page = useReleasePage()
  const query = useAdminQuery<StaffDirectory,'staff_directory_read'>('staff_directory_read',{
    p_query:filters.search,p_role:filters.role,p_status:filters.status,p_after:page.after,
  })
  const directory = query.data
  const [knownRoles,setKnownRoles] = useState<StaffRole[]>([])
  const roles = directory?.roles ?? knownRoles
  function filter(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const form = new FormData(event.currentTarget)
    setFilters({ search:formText(form,'search') || undefined,role:formText(form,'role') || undefined,status:formText(form,'status') || undefined })
    page.reset()
  }
  function close() { setDialog(false); query.reload() }
  return <>
    <PageHeading title="Staff management" description="Manage staff invitations, roles, and access.">
      {directory && <Button variant="navy" onClick={() => { setKnownRoles(directory.roles); setFeedback(''); setDialog(true) }}>Add staff member</Button>}
    </PageHeading>
    {feedback && <p className="mb-4" role="status">{feedback}</p>}
    {directory && !staffManagementEnabled && <div className="mb-4"><InvitationReadiness audience="staff" /></div>}
    {directory && <div className="mb-4"><Panel><Facts items={[
      ['Total staff',directory.counts.total],['Active staff',directory.counts.active],
      ['Pending invitations',directory.counts.pending],['Suspended staff',directory.counts.suspended],
    ].map(([label,count]) => [String(label),String(count)])} /></Panel></div>}
    <Panel title="Staff directory">
      <form className="mb-4 flex flex-wrap items-end gap-3" onSubmit={filter}>
        <Field label="Name or email"><input className="admin-input" type="search" name="search" maxLength={120} /></Field>
        <Field label="Role"><select className="admin-input" name="role"><option value="">All roles</option>
          {roles.map(role => <option key={role.code} value={role.code}>{role.label}</option>)}</select></Field>
        <Field label="Account status"><select className="admin-input" name="status"><option value="">All statuses</option>
          {Object.entries(accountStates).map(([code,label]) => <option key={code} value={code}>{label}</option>)}</select></Field>
        <Button variant="navy" type="submit">Apply filters</Button>
      </form>
      <LoadState busy={query.busy} error={query.error} retry={query.reload} />
      {directory?.items.length === 0 && <p>No staff match these filters.</p>}
      {!!directory?.items.length && <div className="overflow-x-auto"><table className="w-full text-left text-sm">
        <caption className="sr-only">Staff directory</caption>
        <thead><tr>{['Staff member','Role','Account status','MFA'].map(label => <th key={label} scope="col" className="px-3 py-2">{label}</th>)}</tr></thead>
        <tbody className="divide-y divide-line">{directory.items.map(staff => <tr key={staff.id}>
          <td className="break-all px-3 py-3"><RecordLink to={'/admin/users/'+staff.id}>{staff.name}</RecordLink>
            {staff.email && <div className="text-muted">{staff.email}</div>}</td>
          <td className="px-3 py-3">{staff.roles.map(role => roleName(roles,role)).join(', ') || 'Unassigned'}</td>
          <td className="px-3 py-3">{statusName(staff.status)}</td><td className="px-3 py-3">{staff.mfa ? 'Enrolled' : 'Required'}</td>
        </tr>)}</tbody>
      </table></div>}
      {directory && (page.number > 1 || directory.nextCursor) && <nav aria-label="Staff directory pages" className="mt-4 flex items-center gap-3">
        <Button variant="outline" disabled={page.number <= 1} onClick={page.previous}>Previous</Button>
        <span>Page {page.number}</span>
        <Button variant="outline" disabled={!directory.nextCursor} onClick={() => { if (directory.nextCursor) page.next(directory.nextCursor) }}>Next</Button>
      </nav>}
    </Panel>
    {dialog && <CommandDialog title="Add staff member" action="invite" id={null} submitLabel="Invite staff member"
      submitDisabled={!staffManagementEnabled} run={inviteStaff} format={form => ({ ...profileFrom(form),email:formText(form,'email'),role:formText(form,'role'),
        ...(form.has('reuseIdentity') ? { reuseIdentity: true } : {}) })}
      onDone={state => { setFeedback(inviteMessage(state)); close() }} onClose={close}>
      <ProfileFields /><RoleField roles={roles} />
      <label className="flex items-start gap-2 text-sm text-navy">
        <input name="reuseIdentity" type="checkbox" className="mt-1" />
        I confirmed that any existing sign-in account at this address belongs to this staff member and should be used for activation.
      </label>
      {!staffManagementEnabled && <InvitationReadiness audience="staff" />}
      <p className="text-sm text-muted">The invitation expires after one hour. The staff member must set a password and enroll an authenticator before access is granted.</p>
    </CommandDialog>}
  </>
}

const actions = {
  edit: 'Edit profile', role: 'Change role', invite: 'Resend invitation', revoke: 'Revoke invitation',
  suspend: 'Suspend account', restore: 'Reactivate account', revoke_sessions: 'Revoke staff sessions',
}
type Action = keyof typeof actions
const consequences = {
  invite: 'Send a fresh activation link to the account email. Earlier invitations can no longer activate the account.',
  revoke: 'This invitation will no longer activate the account.',
  suspend: 'Staff access ends immediately, including for existing sessions.',
  restore: 'The saved role will be restored. The staff member must sign in and complete MFA again.',
  revoke_sessions: 'Current sessions will immediately lose staff access. The staff member must sign in and complete MFA again.',
}

export function StaffDetailPage() {
  const { id } = useParams()
  const query = useAdminQuery<StaffDetail,'staff_directory_read'>('staff_directory_read',{ p_staff:id }, Boolean(id && uuidPattern.test(id)))
  const readiness = useAdminQuery<StaffReadiness,'staff_account_readiness'>('staff_account_readiness',{ p_staff:id! }, Boolean(id && uuidPattern.test(id)))
  const roles = useAdminQuery<StaffDirectory,'staff_directory_read'>('staff_directory_read',{})
  const [action,setAction] = useState<Action>()
  const [feedback,setFeedback] = useState('')
  const staff = query.data
  const roleList = roles.data?.roles ?? []
  const timestamp = (value: string | null) => value ? dateTime(value) : 'Unavailable'
  const available: Action[] = ['edit','role']
  if (staff?.status === 'active') available.push('suspend','revoke_sessions')
  if (staff?.status === 'suspended') available.push('restore')
  const canResend = staff?.status === 'revoked' || staff?.status === 'pending'
  if (canResend && staffManagementEnabled) available.push('invite')
  if (staff?.status === 'pending') available.push('revoke')
  function close() { setAction(undefined); query.reload(); readiness.reload() }
  return <>
    <PageHeading title={staff?.name ?? 'Staff profile'}><RecordLink to="/admin/users">Staff directory</RecordLink></PageHeading>
    {feedback && <p className="mb-4" role="status">{feedback}</p>}
    <LoadState busy={query.busy} error={query.error ?? (!id || !uuidPattern.test(id) ? 'Staff profile unavailable.' : undefined)} retry={query.reload} />
    {staff && <div className="grid gap-4">
      <Panel title="Staff account">
        <Facts items={[
          ['Email',staff.email ?? 'Unavailable'],['Status',statusName(staff.status)],['Phone',staff.phone ?? 'Unavailable'],
          ['Job title',staff.title ?? 'Unavailable'],['Department',staff.department ?? 'Unavailable'],
          ['MFA',staff.mfa ? 'Authenticator enrolled' : 'Authenticator required'],
          ['Activated',timestamp(staff.activated_at)],['Last sign-in',timestamp(staff.last_sign_in_at)],
        ]} />
        {staff.editable && <div className="mt-4 flex flex-wrap gap-2">{available.map(item => <Button key={item}
          variant="outline" disabled={item==='role' && !roleList.length} onClick={() => { setFeedback(''); setAction(item) }}>{actions[item]}</Button>)}</div>}
      </Panel>
      {readiness.data && <Panel title="Account readiness"><Facts items={([
        ['Sign-in account exists',readiness.data.authCreated],['Email verified',readiness.data.emailVerified],
        ['Staff profile created',readiness.data.staffProfile],['Role assigned',readiness.data.roleAssigned],
        ['Invitation accepted for delivery',readiness.data.invitationSubmitted],['Activation completed',readiness.data.activationComplete],
        ['Authenticator enrolled',readiness.data.mfaEnrolled],['Account active',readiness.data.active],
      ] as const).map(([label,value]) => [label,value ? 'Yes' : 'No'])} /></Panel>}
      <Panel title="Roles and permissions">
        <LoadState busy={roles.busy} error={roles.error} retry={roles.reload} />
        {roleList.filter(role => staff.roles.includes(role.code)).map(role => <details key={role.code} className="my-2">
          <summary className="cursor-pointer font-semibold">{role.label}</summary>
          <ul className="mt-2 list-disc space-y-1 pl-5 text-sm">{role.permissions.map(permission => <li key={permission.code}>{permission.description}</li>)}</ul>
        </details>)}
        {staff.status !== 'active' && <p className="text-sm text-muted">These permissions apply after the account is active and MFA is verified.</p>}
      </Panel>
      <Panel title="Invitation history">
        {canResend && !staffManagementEnabled && <InvitationReadiness audience="staff" />}
        {!staff.history.length && <p>No invitations have been recorded.</p>}
        <ul className="divide-y divide-line">{staff.history.map(invitation => <li key={invitation.created_at} className="py-2 text-sm">
          <strong>{invitationStates[invitation.state] ?? statusLabel(invitation.state)}</strong>
          <div>{timestamp(invitation.created_at)} · Expires {timestamp(invitation.expires_at)}</div>
        </li>)}</ul>
      </Panel>
      <Panel title="Account activity">
        {!staff.activity.length && <p>No staff activity has been recorded.</p>}
        <ul className="divide-y divide-line">{staff.activity.map((event,index) => <li className="py-2 text-sm" key={event.created_at+index}>
          <strong>{activityLabels[event.action] ?? statusLabel(event.action)}</strong><div>{timestamp(event.created_at)}</div>
        </li>)}</ul>
      </Panel>
    </div>}
    {staff && action && <CommandDialog title={actions[action]} action={action} id={staff.id} submitLabel={actions[action]}
      format={form => action === 'edit' ? profileFrom(form) : action === 'role' ? { role:formText(form,'role') } : {}}
      run={action === 'invite' ? inviteStaff : runStaffCommand}
      onDone={state => { setFeedback(action==='invite' ? inviteMessage(state) : 'Staff account updated.'); close() }} onClose={close}>
      {action === 'edit' ? <ProfileFields staff={staff} /> : action === 'role' ? <RoleField roles={roleList} current={staff.roles[0]} />
        : <p>{consequences[action]}</p>}
    </CommandDialog>}
  </>
}

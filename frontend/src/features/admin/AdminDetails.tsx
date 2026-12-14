import { useState } from 'react'
import type { ReactNode } from 'react'
import { useParams } from 'react-router-dom'
import { Button } from '../../components/ui/Button'
import { customerInvitationsEnabled, releaseOperationsEnabled } from '../../lib/supabase'
import type { Json } from '../../types/database.types'
import { moveTimes, normalizePhone, stateLabels } from '../screening/screening.validation'
import { useAdminAuth } from './admin-auth-context'
import { prepareCustomerInvite, useAdminQuery, uuidPattern } from './admin-data'
import type { CaseDetail, CustomerDetail, ScreeningDetail, StaffMember } from './admin-data'
import { ActivityList, Badge, CommandDialog, Facts, LoadState, Notes, PageHeading, Panel, RecordLink } from './AdminUi'
import { dateTime, dollars, statusLabel } from './admin-format'

import { CustomerPortalCard } from './CustomerPortalCard'
import { InvitationReadiness } from './InvitationReadiness'

const field = (form: FormData, key: string) => String(form.get(key) ?? '').trim()

type DialogOptions = { title: string; action: string; children: ReactNode; format: (form: FormData) => Json; id?: string | null }

function Area({ label, name = 'note', required = true, maxLength = 1500, defaultValue }: {
  label: string; name?: string; required?: boolean; maxLength?: number; defaultValue?: string
}) {
  return <label className="grid gap-2 text-sm font-semibold text-navy">{label}
    <textarea name={name} className="admin-input" rows={3} maxLength={maxLength} required={required} defaultValue={defaultValue} />
  </label>
}

function StaffSelect({ staff, value }: { staff: StaffMember[]; value?: string | null }) {
  return <div className="grid gap-2">
    <label htmlFor="command-assignee" className="text-sm font-semibold text-navy">Assigned staff</label>
    <select id="command-assignee" name="assigneeId" className="admin-input" required defaultValue={value ?? ''}>
      <option value="">Choose a staff member</option>{staff.map((member) => <option key={member.id} value={member.id}>{member.name}</option>)}
    </select>
  </div>
}

function MissingRecord() {
  return <><PageHeading title="Record unavailable" /><p className="text-sm text-muted">The record could not be found in your access scope.</p></>
}

function DialogAction({ config, id, close, done }: { config: DialogOptions | null; id: string; close: () => void; done: () => void }) {
  return config && <CommandDialog title={config.title} action={config.action} id={config.id === undefined ? id : config.id} format={config.format}
    onClose={close} onDone={() => { close(); done() }}>{config.children}</CommandDialog>
}

export function ScreeningDetailPage() {
  const id = useParams().id ?? ''
  const auth = useAdminAuth()
  const valid = uuidPattern.test(id)
  const query = useAdminQuery<ScreeningDetail, 'get_screening'>('get_screening', { p_id: id }, valid)
  const canReview = auth.access?.permissions.includes('screening.review') === true
  const canCreateCase = auth.access?.permissions.includes('cases.manage') === true
  const staff = useAdminQuery<StaffMember[], 'staff_directory'>('staff_directory', {}, canReview || canCreateCase)
  const [dialog, setDialog] = useState<DialogOptions | null>(null)
  if (!valid) return <MissingRecord />
  if (!query.data) return <><PageHeading title="Screening request" /><LoadState busy={query.busy} error={query.error} retry={query.reload} /></>
  const row = query.data
  const customer = row.customer
  const editable = canReview && !['closed', 'withdrawn'].includes(row.status)
  const hasCase = row.has_case
  const open = (title: string, action: string, children: ReactNode, payload: (f: FormData) => Record<string, Json>) =>
    setDialog({ title, action, children, format: (f) => ({ ...payload(f), expectedVersion: row.version }) })

  return <>
    <PageHeading title={row.reference} description={customer.first_name + ' ' + customer.last_name + ' · Submitted ' + dateTime(row.submitted_at)}>
      <Badge status={row.status} />
      {editable && ['submitted', 'needs_clarification'].includes(row.status) && <Button variant="navy" onClick={() => open('Begin manual review', 'screening.begin',
        <p className="text-sm text-muted">Move this request into manual review.</p>, () => ({}))}>Begin review</Button>}
      {editable && row.status === 'in_review' && <Button variant="navy" onClick={() => open('Record review outcome', 'screening.review', <>
        <div className="grid gap-2"><label htmlFor="review-outcome" className="text-sm font-semibold text-navy">Outcome</label><select id="review-outcome" name="outcome" className="admin-input" required>
          <option value="">Choose an outcome</option><option value="case_ready">Ready to open a case</option>
          <option value="needs_clarification">Request clarification</option><option value="close">Close after review</option>
        </select></div>
        <label className="grid gap-2 text-sm font-semibold text-navy">Follow-up date and time (optional)<input className="admin-input" type="datetime-local" name="followUpAt" /></label>
        <Area label="Private review notes (optional)" required={false} />
      </>, (f) => ({ outcome: field(f, 'outcome'), note: field(f, 'note'), followUpAt: field(f, 'followUpAt') ? new Date(field(f, 'followUpAt')).toISOString() : null }))}>Record review</Button>}
      {canCreateCase && row.status === 'reviewed' && !hasCase && !!staff.data?.some((member) => member.cases) &&
        <Button variant="navy" onClick={() => open('Open housing case', 'case.create', <>
          <StaffSelect staff={staff.data?.filter((member) => member.cases) ?? []} value={row.assigned_to} /><Area label="Reason for opening this case" name="reason" maxLength={300} />
        </>, (f) => ({ assigneeId: field(f, 'assigneeId'), reason: field(f, 'reason') }))}>Create housing case</Button>}
      {editable && !!staff.data?.some((member) => member.screening) && <Button variant="outline" onClick={() => open('Assign screening', 'screening.assign', <>
        <StaffSelect staff={staff.data?.filter((member) => member.screening) ?? []} value={row.assigned_to} /><Area label="Assignment reason" name="reason" maxLength={300} />
      </>, (f) => ({ assigneeId: field(f, 'assigneeId'), reason: field(f, 'reason') }))}>Assign</Button>}
      {editable && <Button variant="outline" onClick={() => open('Add screening note', 'screening.note',
        <Area label="Private internal note" />, (f) => ({ note: field(f, 'note') }))}>Add note</Button>}
      {editable && !hasCase && <Button variant="text" onClick={() => open('Withdraw screening request', 'screening.withdraw',
        <Area label="Withdrawal reason" name="reason" maxLength={300} />, (f) => ({ reason: field(f, 'reason') }))}>Withdraw</Button>}
    </PageHeading>
    <div className="grid gap-4 lg:grid-cols-2">
      <Panel title="Original screening answers"><Facts items={[
        ['Previous evictions', row.prior_evictions ? 'Yes' : 'No'], ['Verifiable proof of income', row.verifiable_income ? 'Yes' : 'No'],
        ['Monthly rental budget', dollars(row.budget_cents)], ['Bedrooms', row.bedrooms === 0 ? 'Studio' : row.bedrooms],
        ['Preferred city or area', row.city_or_area], ['Move-in timeframe', moveTimes[row.move_timeframe as keyof typeof moveTimes] ?? row.move_timeframe],
        ['Funds for deposit and move-in', row.funds_status === 'partial' ? 'Partially' : row.funds_status === 'yes' ? 'Yes' : 'No'],
        ['Preferred state', row.state ? stateLabels[row.state] : null], ['Housing type', row.housing_type ? statusLabel(row.housing_type) : null],
        ['Desired date', row.desired_move_on], ['Additional information', row.notes],
      ]} /></Panel>
      <Panel title="Customer contact"><Facts items={[
        ['Name', auth.access?.permissions.includes('customers.manage') ? <RecordLink to={'/admin/customers/' + customer.id}>{customer.first_name} {customer.last_name}</RecordLink> : customer.first_name + ' ' + customer.last_name],
        ['Email', customer.email], ['Phone', customer.phone], ['Contact preference', customer.preference],
        ['Assigned reviewer', row.assigned_to ? staff.data?.find((member) => member.id === row.assigned_to)?.name ?? 'Staff member' : 'Unassigned'],
        ['Housing case', row.case_id ? <RecordLink to={'/admin/cases/' + row.case_id}>Open housing case</RecordLink> : hasCase ? 'Assigned to another staff member' : 'None'],
      ]} /></Panel>
      <Panel title="Private review history">
        {row.reviews.length ? <ul className="divide-y divide-line text-sm">{row.reviews.map((review) => <li key={review.id} className="py-3 first:pt-0">
          <p className="font-semibold text-navy">{statusLabel(review.outcome)} · {review.author ?? 'Staff'}</p>
          <p className="text-xs text-muted">{dateTime(review.created_at)}{review.follow_up_at ? ' · Follow-up ' + dateTime(review.follow_up_at) : ''}</p>
          {review.internal_note && <p className="mt-2 break-words whitespace-pre-wrap">{review.internal_note}</p>}
        </li>)}</ul> : <p className="text-sm text-muted">No reviews recorded.</p>}
      </Panel>
      <Panel title="Status and activity"><ActivityList activity={row.activity} /></Panel>
    </div>
    <DialogAction config={dialog} id={id} close={() => setDialog(null)} done={query.reload} />
  </>
}

export function CustomerDetailPage() {
  const id = useParams().id ?? ''
  const auth = useAdminAuth()
  const valid = uuidPattern.test(id)
  const query = useAdminQuery<CustomerDetail, 'get_customer'>('get_customer', { p_id: id }, valid)
  const [dialog, setDialog] = useState<DialogOptions | null>(null)
  const [invitation, setInvitation] = useState<{ customerId: string; href: string } | null>(null)
  const [preparingInvitation, setPreparingInvitation] = useState(false)
  if (!valid) return <MissingRecord />
  if (!query.data) return <><PageHeading title="Customer profile" /><LoadState busy={query.busy} error={query.error} retry={query.reload} /></>
  const row = query.data

  return <>
    <PageHeading title={row.first_name + ' ' + row.last_name} description="Customer profile">
      <Badge status={row.status} />
      <Button variant="navy" onClick={() => setDialog({ title: 'Edit customer contact', action: 'customer.update',
        format: (f) => ({ firstName: field(f, 'firstName'), lastName: field(f, 'lastName'), email: field(f, 'email'),
          phone: normalizePhone(field(f, 'phone')) || field(f, 'phone'), preference: field(f, 'preference'),
          status: field(f, 'status') || row.status, expectedUpdatedAt: row.updated_at }),
        children: <>
          <div className="grid gap-4 sm:grid-cols-2">
            <label className="grid gap-2 text-sm font-semibold text-navy">First name<input className="admin-input" name="firstName" maxLength={80} defaultValue={row.first_name} required /></label>
            <label className="grid gap-2 text-sm font-semibold text-navy">Last name<input className="admin-input" name="lastName" maxLength={80} defaultValue={row.last_name} required /></label>
          </div>
          <label className="grid gap-2 text-sm font-semibold text-navy">Email address<input className="admin-input" name="email" type="email" maxLength={254} defaultValue={row.email ?? ''} /></label>
          <label className="grid gap-2 text-sm font-semibold text-navy">Phone number<input className="admin-input" name="phone" type="tel" maxLength={30} defaultValue={row.phone ?? ''} /></label>
          <label className="grid gap-2 text-sm font-semibold text-navy">Contact preference<select className="admin-input" name="preference" defaultValue={row.preference}>
            <option value="email">Email</option><option value="phone">Phone</option><option value="sms">Text message</option>
          </select></label>
          <label className="grid gap-2 text-sm font-semibold text-navy">Customer status<select className="admin-input" name="status" defaultValue={row.status} disabled={customerInvitationsEnabled && row.status !== 'provisional'}>
            <option value="provisional">Provisional</option><option value="active">Active</option><option value="inactive">Inactive</option>
          </select></label>
        </>,
      })}>Edit contact</Button>
      <Button variant="outline" onClick={() => setDialog({ title: 'Add customer note', action: 'customer.note',
        children: <Area label="Private internal note" />, format: (f) => ({ note: field(f, 'note') }) })}>Add note</Button>
      {!customerInvitationsEnabled && row.status === 'provisional' && row.email && auth.access?.permissions.includes('customers.invite') &&
        <Button variant="outline" onClick={() => setPreparingInvitation(true)}>Prepare portal invitation</Button>}
    </PageHeading>
    {!customerInvitationsEnabled && row.status === 'provisional' && auth.access?.permissions.includes('customers.invite') &&
      <div className="mb-4"><InvitationReadiness audience="customer" /></div>}
    {!customerInvitationsEnabled && invitation?.customerId === id && <div className="mb-4"><Panel title="Portal invitation ready">
      <p className="mb-3 text-sm text-muted">Send this link through the approved customer channel. The invitation expires after 24 hours.</p>
      <label className="grid gap-1.5 text-sm font-semibold text-navy">Invitation link<input className="admin-input" value={invitation.href}
        readOnly onFocus={(event) => event.currentTarget.select()} /></label>
    </Panel></div>}
    <div className="grid gap-4 lg:grid-cols-2">
      <Panel title="Contact information"><Facts items={[
        ['Email', row.email], ['Phone', row.phone], ['Contact preference', row.preference], ['Last updated', dateTime(row.updated_at)],
      ]} /></Panel>
      {customerInvitationsEnabled && auth.access?.permissions.includes('customers.invite') && <CustomerPortalCard key={id} customer={row} />}
      <Panel title="Private notes"><Notes notes={row.notes} /></Panel>
      <Panel title="Screening history">
        {row.screenings.length ? <ul className="divide-y divide-line text-sm">{row.screenings.map((screening) => <li className="flex flex-wrap justify-between gap-2 py-3" key={screening.id}>
          {auth.access?.permissions.includes('screening.read') ? <RecordLink to={'/admin/screening/' + screening.id}>{screening.reference}</RecordLink> : screening.reference}<Badge status={screening.status} />
        </li>)}</ul> : <p className="text-sm text-muted">No requests in your scope.</p>}
      </Panel>
      <Panel title="Associated housing cases">
        {row.cases.length ? <ul className="divide-y divide-line text-sm">{row.cases.map((item) => <li className="flex flex-wrap justify-between gap-2 py-3" key={item.id}>
          <RecordLink to={'/admin/cases/' + item.id}>{item.reference}</RecordLink><Badge status={item.status} />
        </li>)}</ul> : <p className="text-sm text-muted">No cases in your scope.</p>}
      </Panel>
      <Panel title="Profile activity"><ActivityList activity={row.activity} /></Panel>
    </div>
    <DialogAction config={dialog} id={id} close={() => setDialog(null)} done={query.reload} />
    {!customerInvitationsEnabled && preparingInvitation && <CommandDialog title="Prepare portal invitation" action="customer.invite" id={id} run={prepareCustomerInvite}
      format={(form) => field(form, 'authId')} submitLabel="Prepare invitation" onClose={() => setPreparingInvitation(false)}
      onDone={(invitationId) => {
        if (invitationId) {
          const link = new URL('/portal/accept-invite', location.origin)
          link.searchParams.set('invite', invitationId)
          setInvitation({ customerId: id, href: link.href })
        }
        setPreparingInvitation(false)
      }}>
      <p className="text-sm text-muted">Confirm the applicant’s identity and the verified Auth account before preparing an invitation.</p>
      <label className="grid gap-1.5 text-sm font-semibold text-navy">Verified Auth user UUID<input className="admin-input"
        name="authId" maxLength={36} required /></label>
    </CommandDialog>}
  </>
}

export function CaseDetailPage() {
  const id = useParams().id ?? ''
  const auth = useAdminAuth()
  const valid = uuidPattern.test(id)
  const query = useAdminQuery<CaseDetail, 'get_case'>('get_case', { p_id: id }, valid)
  const canAssign = auth.access?.permissions.includes('cases.assign') === true
  const staff = useAdminQuery<StaffMember[], 'staff_directory'>('staff_directory', {}, canAssign)
  const [dialog, setDialog] = useState<DialogOptions | null>(null)
  if (!valid) return <MissingRecord />
  if (!query.data) return <><PageHeading title="Housing case" /><LoadState busy={query.busy} error={query.error} retry={query.reload} /></>
  const row = query.data
  const active = !['closed', 'completed'].includes(row.status)
  const open = (title: string, action: string, children: ReactNode, payload: (f: FormData) => Record<string, Json>) =>
    setDialog({ title, action, children, format: (f) => ({ ...payload(f), expectedVersion: row.version }) })
  return <>
    <PageHeading title={row.reference} description={row.customer_display}>
      <Badge status={row.status} />
      {auth.access?.permissions.includes('matches.manage') && <RecordLink to={'/admin/matches?case=' + row.id}>Housing matches</RecordLink>}
      {releaseOperationsEnabled && <RecordLink to={'/admin/cases/' + row.id + '/messages'}>Customer messages</RecordLink>}
      {auth.access?.permissions.includes('quotes.manage') && <RecordLink to={'/admin/quotes?case=' + row.id}>Quotations</RecordLink>}
      {row.status === 'open' && <Button variant="navy" onClick={() => open('Begin housing search', 'case.transition',
        <Area label="Reason" name="reason" maxLength={300} />, (f) => ({ to: 'searching', reason: field(f, 'reason') }))}>Begin search</Button>}
      {active && canAssign && staff.data && <Button variant="outline" onClick={() => open('Assign housing case', 'case.assign', <>
        <StaffSelect staff={staff.data?.filter((member) => member.cases) ?? []} value={row.assigned_to} /><Area label="Assignment reason" name="reason" maxLength={300} />
      </>, (f) => ({ assigneeId: field(f, 'assigneeId'), reason: field(f, 'reason') }))}>Reassign</Button>}
      {active && <Button variant="outline" onClick={() => open('Add housing case note', 'case.note',
        <Area label="Private internal note" />, (f) => ({ note: field(f, 'note') }))}>Add note</Button>}
      {active && <Button variant="outline" onClick={() => open('Update customer next step', 'case.next_step',
        <Area label="Customer-facing next step" name="nextStep" maxLength={400} defaultValue={row.next_step ?? ''} />, (f) => ({ nextStep: field(f, 'nextStep') }))}>Update next step</Button>}
      {['open', 'searching'].includes(row.status) && <Button variant="text" onClick={() => open('Close case', 'case.transition',
        <Area label="Reason for closure" name="reason" maxLength={300} />, (f) => ({ to: 'closed', reason: field(f, 'reason') }))}>Close case</Button>}
    </PageHeading>
    <div className="grid gap-4 lg:grid-cols-2">
      <Panel title="Case details"><Facts items={[
        ['Customer', auth.access?.permissions.includes('customers.manage') ? <RecordLink to={'/admin/customers/' + row.customer_id}>{row.customer_display}</RecordLink> : row.customer_display],
        ['Screening request', auth.access?.permissions.includes('screening.read') ? <RecordLink to={'/admin/screening/' + row.screening_id}>{row.screening_reference}</RecordLink> : row.screening_reference],
        ['Assigned staff', staff.data?.find((member) => member.id === row.assigned_to)?.name ?? 'Staff member'],
        ['Last updated', dateTime(row.updated_at)], ['Customer-facing next step', row.next_step],
      ]} /></Panel>
      <Panel title="Private case notes"><Notes notes={row.notes} /></Panel>
      <Panel title="Status history">
        <ul className="divide-y divide-line text-sm">{row.history.map((event) => <li key={event.id} className="py-3 first:pt-0">
          <p className="font-semibold text-navy">{event.from_state ? statusLabel(event.from_state) + ' → ' : ''}{statusLabel(event.to_state)}</p>
          <p className="text-xs text-muted">{dateTime(event.created_at)} · {event.author ?? 'Staff'}</p>
          <p className="mt-1 break-words">{event.reason}</p>
        </li>)}</ul>
      </Panel>
      <Panel title="Case activity"><ActivityList activity={row.activity} /></Panel>
    </div>
    <DialogAction config={dialog} id={id} close={() => setDialog(null)} done={query.reload} />
  </>
}

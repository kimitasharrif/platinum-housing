import { useState } from 'react'
import type { FormEvent } from 'react'
import { useParams } from 'react-router-dom'
import { Button } from '../../components/ui/Button'
import { runApplicationCommand, useAdminQuery, useReleasePage, uuidPattern } from '../admin/admin-data'
import type { Page, StaffMember } from '../admin/admin-data'
import { dateTime, formText, statusLabel } from '../admin/admin-format'
import { Badge, Facts, LoadState, PageHeading, Panel, RecordLink } from '../admin/AdminUi'
import { Field } from '../admin/AdminReleaseUi'
import type { Json } from '../../types/database.types'

type ApplicationRow = {
  invoice_id: string; invoice_number: string; case_id: string; case_reference: string
  opportunity: string; application_id: string | null; status: string; assigned_to: string | null
}
type Application = ApplicationRow & {
  version: number | null; eligible: boolean; match_id: string; landlord_verification: boolean | null
  details: { legal_name?: string | null; email?: string | null; phone?: string | null } | null
  policy_version: string | null; acknowledgement: string | null; landlord_decision: string | null
  history: { status: string; at: string }[]
  requirements: { code: 'identity' | 'income'; state: string; completed_at: string | null
    history: { status: string; at: string; reference: string | null }[] }[]
}

const states = ['awaiting_information','draft','submitted','staff_review','additional_information_required','awaiting_landlord',
  'approved_by_landlord','declined_by_landlord','completed','withdrawn','suspended']
const applicationStatus = (status: string) => status.replaceAll('_', ' ').replace(/^./, first => first.toUpperCase())

export function ApplicationList({ staff = false, verification = false }: { staff?: boolean; verification?: boolean }) {
  const [search, setSearch] = useState('')
  const [state, setState] = useState('')
  const page = useReleasePage()
  const query = useAdminQuery<Page<ApplicationRow>, 'rental_application_read'>('rental_application_read',
    { p_staff: staff, p_after: page.after, p_query: search.trim() || undefined, p_state: verification ? 'verification_pending' : state || undefined })
  const route = staff ? '/admin/applications/' : '/portal/applications/'
  return <><PageHeading title={verification ? 'Verification requirements' : staff ? 'Rental applications' : 'My rental applications'} />
    <Panel>
      {staff && <div className="mb-4 grid gap-3 sm:grid-cols-2">
        <Field label="Search cases, invoices or opportunities"><input className="admin-input" type="search" maxLength={100} value={search}
          onChange={event => { setSearch(event.target.value); page.reset() }} /></Field>
        {!verification && <Field label="Application status"><select className="admin-input" value={state} onChange={event => { setState(event.target.value); page.reset() }}>
          <option value="">All statuses</option>{states.map(value => <option key={value} value={value}>{applicationStatus(value)}</option>)}
        </select></Field>}
      </div>}
      <LoadState busy={query.busy} error={query.error} retry={query.reload} />
      {query.data && (query.data.items.length ? <>
        <ul className="divide-y divide-line">{query.data.items.map(item => <li key={item.invoice_id} className="flex flex-wrap items-center justify-between gap-3 py-3">
          <div><RecordLink to={route + item.invoice_id}>{item.case_reference} · {item.opportunity}</RecordLink>
            <p className="text-sm text-muted">{item.invoice_number}</p></div><Badge status={item.status} label={applicationStatus(item.status)} />
        </li>)}</ul>
        <div className="mt-4 flex gap-2">
          {page.number > 1 && <Button variant="outline" onClick={page.previous}>Previous</Button>}
          {query.data.nextCursor && <Button variant="outline" onClick={() => page.next(query.data!.nextCursor!)}>Next</Button>}
        </div>
      </> : <p>{verification ? 'There are no pending verification requirements.' : staff ? 'No applications match these filters.' : 'No rental applications are available yet.'}</p>)}
    </Panel>
  </>
}

const messages: Record<string, string> = {
  locked: 'Application access opens after the service terms are accepted, payment is verified, and the rental opportunity is current.',
  suspended: 'Application access is paused. Contact the housing team to review your eligibility.',
  awaiting_information: 'Complete the requested information and review the acknowledgement before submitting.',
  draft: 'Review your saved information, then submit your application when it is ready.',
  submitted: 'The housing team will review your application.',
  staff_review: 'The housing team is reviewing your information.',
  additional_information_required: 'Review your information and verification requirements, then submit your updated application.',
  awaiting_landlord: 'The landlord is reviewing your application.',
  approved_by_landlord: 'The landlord recorded an approval. Contact the housing team for details.',
  declined_by_landlord: 'The landlord recorded a decline. Contact the housing team if you have questions.',
  completed: 'The housing team has completed this application.',
  withdrawn: 'This application was withdrawn.',
}

export function ApplicationOverview() {
  const query = useAdminQuery<Page<ApplicationRow>, 'rental_application_read'>('rental_application_read', { p_staff: false })
  const current = query.data?.items.find(item => item.application_id && item.status !== 'completed' && item.status !== 'withdrawn')
    ?? query.data?.items.find(item => item.status !== 'locked')
  return <Panel title="Application and next steps">
    <LoadState busy={query.busy} error={query.error} retry={query.reload} />
    {current && <div className="grid gap-3"><div className="flex flex-wrap gap-2"><span>{current.case_reference}</span><Badge status={current.status} label={applicationStatus(current.status)} /></div>
      <p>{messages[current.status]}</p><RecordLink to={'/portal/applications/' + current.invoice_id}>View application progress</RecordLink>
      <RecordLink to={'/portal/invoices/' + current.invoice_id}>View service invoice</RecordLink></div>}
    {query.data && !current && <p>Your application will appear after payment is verified and the rental opportunity is current.</p>}
  </Panel>
}

export function ApplicationDetail({ staff = false }: { staff?: boolean }) {
  const { id } = useParams()
  const valid = Boolean(id && uuidPattern.test(id))
  const query = useAdminQuery<Application, 'rental_application_read'>('rental_application_read', { p_staff: staff, p_invoice: id }, valid)
  const [saving, setSaving] = useState(false)
  const [error, setError] = useState('')
  const [feedback, setFeedback] = useState('')
  const item = query.data
  const directory = useAdminQuery<StaffMember[], 'staff_directory'>('staff_directory', {}, Boolean(staff && item?.application_id && item.eligible))
  const editable = Boolean(item?.eligible && item.application_id && ['awaiting_information','draft','additional_information_required'].includes(item.status))
  const unsettled = item && !['completed','withdrawn','approved_by_landlord','declined_by_landlord'].includes(item.status)

  async function command(action: string, payload?: Json) {
    if (!id || !item || saving) return
    setSaving(true); setError(''); setFeedback('')
    try {
      await runApplicationCommand(staff, id, action, item.version, payload)
      setFeedback(action === 'save' ? 'Draft saved.' : 'Application updated.')
      query.reload()
    } catch (failure) { setError(failure instanceof Error ? failure.message : 'Unable to update the application.') }
    finally { setSaving(false) }
  }

  function submitForm(event: FormEvent<HTMLFormElement>, action: string, build: (form: FormData) => Json) {
    event.preventDefault()
    void command(action, build(new FormData(event.currentTarget)))
  }

  return <><PageHeading title={item ? item.case_reference + ' rental application' : 'Rental application'} />
    <LoadState busy={query.busy} error={valid ? query.error : 'This application is unavailable.'} retry={query.reload} />
    {error && <p role="alert" className="mb-4 text-error">{error}</p>}
    {feedback && <p role="status" className="mb-4">{feedback}</p>}
    {item && <div className="grid gap-4">
      <Panel title="Application progress">
        <Facts items={[[ 'Status', applicationStatus(item.status) ], ['Opportunity', item.opportunity], ['Opportunity reference', item.match_id],
          ['Service invoice', item.invoice_number], ['Landlord decision', item.landlord_decision ? applicationStatus(item.landlord_decision) : 'Pending']]} />
        <p className="my-4">{messages[item.status]} The landlord makes the rental decision.</p>
        <div className="flex flex-wrap gap-4"><RecordLink to={(staff ? '/admin/cases/' : '/portal/cases/') + item.case_id}>View housing case</RecordLink>
          {!staff && <RecordLink to={'/portal/invoices/' + item.invoice_id}>View service invoice</RecordLink>}</div>
        {!staff && item.eligible && !item.application_id && <Button className="mt-4" variant="navy" disabled={saving} onClick={() => void command('start')}>Start application</Button>}
      </Panel>

      {editable && !staff && <Panel title="Your information">
        <form key={item.version} className="grid gap-4" onSubmit={event => submitForm(event,'save',form => ({
          legalName: formText(form,'legalName'), phone: formText(form,'phone'),
        }))}>
          <Field label="Full legal name"><input name="legalName" autoComplete="name" className="admin-input" maxLength={120} defaultValue={item.details?.legal_name ?? ''} /></Field>
          <Field label="Verified account email"><input readOnly className="admin-input" value={item.details?.email ?? ''} /></Field>
          <Field label="Phone number"><input name="phone" type="tel" pattern="\+[1-9][0-9]{9,14}" title="Include the country code, for example +1 for the United States"
            autoComplete="tel" className="admin-input" maxLength={16} defaultValue={item.details?.phone ?? ''} /></Field>
          <Button variant="outline" type="submit" disabled={saving}>Save draft</Button>
        </form>
        {item.acknowledgement && ['draft','additional_information_required'].includes(item.status) && <form className="mt-5 grid gap-3 border-t border-line pt-4"
          onSubmit={event => submitForm(event,'submit',form => ({ policyVersion: item.policy_version, acknowledged: form.has('acknowledged') }))}>
          <p className="whitespace-pre-wrap">{item.acknowledgement}</p>
          <label className="flex gap-2"><input type="checkbox" name="acknowledged" required />I acknowledge the application terms (version {item.policy_version}).</label>
          <Button variant="navy" type="submit" disabled={saving}>Submit application</Button>
        </form>}
      </Panel>}
      {staff && item.details && <Panel title="Applicant information"><Facts items={[
        ['Legal name', item.details.legal_name ?? 'Pending'], ['Verified email', item.details.email ?? 'Unavailable'], ['Phone', item.details.phone ?? 'Pending'],
      ]} /></Panel>}

      {item.application_id && <Panel title="Verification requirements">
        {!item.requirements.length && <p>No verification requirements have been added.</p>}
        {Boolean(item.requirements.length) && <ul className="grid gap-3">
          {item.requirements.map(requirement => <li key={requirement.code} className="border-t border-line pt-3">
            <div className="flex flex-wrap items-center gap-3"><span>{statusLabel(requirement.code)} verification</span><Badge status={requirement.state} /></div>
            {requirement.history.length > 0 && <ul className="mt-2 grid gap-2 text-sm text-muted">{requirement.history.map((result, index) =>
              <li key={result.at + index}>{statusLabel(result.status)} · <time dateTime={result.at}>{dateTime(result.at)}</time>
                {result.reference && <> · {result.reference}</>}</li>)}</ul>}
            {!staff && requirement.state === 'pending' && <p className="mt-2">Contact the housing team for the verified landlord’s instructions. Leave identity and financial documents out of the portal.</p>}
            {staff && item.eligible && unsettled && item.landlord_verification && requirement.state === 'pending' && <form className="mt-3 flex flex-wrap items-end gap-3"
              onSubmit={event => submitForm(event,'verify',form => ({ code: requirement.code, result: formText(form,'result'), reference: formText(form,'reference') }))}>
              <Field label="Landlord verification result"><select name="result" required className="admin-input"><option value="verified">Verified</option><option value="failed">Unable to verify</option></select></Field>
              <Field label="Non-secret evidence reference"><input name="reference" required maxLength={100} className="admin-input" /></Field>
              <Button type="submit" variant="outline" disabled={saving}>Record result</Button>
            </form>}
          </li>)}
        </ul>}
      </Panel>}

      {staff && item.application_id && <Panel title="Review actions"><div className="grid gap-4">
        {item.eligible && unsettled && <>
          {directory.data && <form className="flex flex-wrap items-end gap-3" onSubmit={event => submitForm(event,'assign',form => ({ assignee: formText(form,'assignee') }))}>
            <Field label="Assign reviewer"><select name="assignee" className="admin-input" defaultValue={item.assigned_to ?? ''} required>
              <option value="">Choose a reviewer</option>{directory.data.filter(member => member.cases).map(member => <option key={member.id} value={member.id}>{member.name}</option>)}
            </select></Field><Button type="submit" variant="outline" disabled={saving}>Assign</Button>
          </form>}
          {item.landlord_verification && item.status !== 'awaiting_landlord' && <div className="flex flex-wrap gap-2">
            {(['identity','income'] as const).filter(code => !item.requirements.some(requirement => requirement.code === code)).map(code =>
              <Button key={code} variant="outline" disabled={saving} onClick={() => void command('require_verification',{ code })}>Request {code} verification</Button>)}
          </div>}
          <div className="flex flex-wrap gap-2">
            {item.status === 'submitted' && <Button variant="navy" disabled={saving} onClick={() => void command('review')}>Begin review</Button>}
            {['submitted','staff_review'].includes(item.status) && <Button variant="outline" disabled={saving} onClick={() => void command('clarify')}>Request additional information</Button>}
            {item.status === 'staff_review' && <Button variant="navy" disabled={saving} onClick={() => void command('refer')}>Mark awaiting landlord decision</Button>}
          </div>
          {item.status === 'awaiting_landlord' && <form className="flex flex-wrap items-end gap-3"
            onSubmit={event => submitForm(event,'decision',form => ({ decision: formText(form,'decision'), reference: formText(form,'reference') }))}>
            <Field label="Landlord decision"><select name="decision" required className="admin-input"><option value="">Select a decision</option>
              <option value="approved_by_landlord">Approved by landlord</option><option value="declined_by_landlord">Declined by landlord</option></select></Field>
            <Field label="Non-secret decision reference"><input name="reference" required maxLength={100} className="admin-input" /></Field>
            <Button type="submit" variant="navy" disabled={saving}>Record decision</Button>
          </form>}
        </>}
        {item.landlord_decision && item.status !== 'completed' && <Button variant="outline" disabled={saving} onClick={() => void command('complete')}>Complete application</Button>}
      </div></Panel>}
      {Boolean(item.history.length) && <Panel title="Application history"><ol className="grid gap-2">
        {item.history.map((entry, index) => <li key={entry.at + index}><Badge status={entry.status} label={applicationStatus(entry.status)} /> <time dateTime={entry.at}>{dateTime(entry.at)}</time></li>)}
      </ol></Panel>}
      {!staff && item.application_id && unsettled && <Panel title="Withdraw application">
        <form className="grid gap-3" onSubmit={event => submitForm(event,'withdraw',() => ({}))}>
          <label className="flex gap-2"><input type="checkbox" required />I want to withdraw this application.</label>
          <Button variant="outline" type="submit" disabled={saving}>Withdraw application</Button>
        </form>
      </Panel>}
    </div>}
  </>
}

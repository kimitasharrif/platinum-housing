import { useState } from 'react'
import type { FormEvent } from 'react'
import { Button } from '../../components/ui/Button'
import { changeStaffRole, useAdminQuery, useReleasePage, uuidPattern } from './admin-data'
import type { Page } from './admin-data'
import { dollars, formText, statusLabel } from './admin-format'
import { Facts, LoadState, PageHeading, Panel, RecordLink } from './AdminUi'
import { Field } from './AdminReleaseUi'

const metrics = [
  ['screenings','Screening requests'],['customers','Customers'],['cases','Housing cases'],['landlords','Landlords'],
  ['properties','Properties'],['applications','Rental applications'],['quotes','Quotations'],['invoices','Invoices'],
  ['verified_payments','Verified payments'],['outstanding_cents','Outstanding invoice balance'],['service_revenue_cents','Verified service revenue'],
] as const
type Report = Record<(typeof metrics)[number][0], number>
const defaultRange = () => {
  const today = new Date(), from = new Date(today)
  from.setUTCDate(from.getUTCDate() - 29)
  return { from: from.toISOString().slice(0, 10), through: today.toISOString().slice(0, 10) }
}

export function AdminReports() {
  const [range,setRange] = useState(defaultRange)
  const [failed,setFailed] = useState(false)
  const [busy,setBusy] = useState(false)
  const query = useAdminQuery<Report,'operations_report'>('operations_report', { p_from: range.from, p_through: range.through })
  const rows = query.data ? metrics.map(([field,label]) => ({ label,
    value: field.endsWith('_cents') ? dollars(query.data![field]) : new Intl.NumberFormat('en-US').format(query.data![field]),
  })) : null
  const basis = 'UTC dates are inclusive. Verified service revenue excludes pending, rejected and reversed payments. Outstanding balances are current balances on invoices issued in the selected range.'
  const filename = 'PHS-operations-' + range.from + '-' + range.through
  function filter(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const form = new FormData(event.currentTarget)
    setRange({ from: formText(form,'from'), through: formText(form,'through') })
    setFailed(false)
  }
  return <><PageHeading title="Operations reports" />
    <Panel>
      <form className="flex flex-wrap items-end gap-3" onSubmit={filter}>
        <Field label="From date"><input className="admin-input" type="date" name="from" required defaultValue={range.from} /></Field>
        <Field label="Through date"><input className="admin-input" type="date" name="through" required defaultValue={range.through} /></Field>
        <Button variant="navy" type="submit">Apply dates</Button>
      </form>
      <p className="my-4 text-sm text-muted">{basis}</p>
      <LoadState busy={query.busy} error={query.error} retry={query.reload} />
      {rows && <><Facts items={rows.map(({label,value}) => [label,value])} />
        <div className="mt-5 flex flex-wrap gap-2">
          <Button variant="outline" disabled={busy} onClick={async () => {
            setBusy(true); setFailed(false)
            try {
              const { createA4Document } = await import('../../lib/pdf')
              createA4Document({ title:'Operations report', subtitle:range.from + ' through ' + range.through,
                rows: rows.slice(0,-2),totals:rows.slice(-2),note:basis }).save(filename + '.pdf')
            } catch { setFailed(true) }
            finally { setBusy(false) }
          }}>Download report PDF</Button>
          <Button variant="outline" onClick={() => {
            const csv = ['Metric,Value',...metrics.map(([field,label]) =>
              label + (field.endsWith('_cents') ? ' (USD cents)' : '') + ',' + query.data![field])].join('\r\n')
            const href = URL.createObjectURL(new Blob([csv],{ type:'text/csv;charset=utf-8' }))
            const link = document.createElement('a')
            link.href=href
            link.download=filename + '.csv'
            link.click()
            setTimeout(() => URL.revokeObjectURL(href),1000)
          }}>Export CSV</Button>
        </div>
        {failed && <p role="alert" className="mt-2 text-error">Unable to create the report PDF.</p>}
      </>}
    </Panel>
  </>
}

type StaffRow = { id: string; name: string; roles: string[] }
type StaffDirectory = Page<StaffRow> & { roles: Record<string,string[]>; viewerId: string }

export function AdminUsers() {
  const page = useReleasePage()
  const query = useAdminQuery<StaffDirectory,'staff_management_read'>('staff_management_read',{p_after:page.after})
  const [busy,setBusy] = useState(false)
  const [error,setError] = useState('')
  const [message,setMessage] = useState('')
  async function change(id: string, role: string, grant: boolean, name?: string) {
    if (!uuidPattern.test(id) || busy) return
    setBusy(true); setError(''); setMessage('')
    try {
      if (!await changeStaffRole(id,role,grant,name)) throw new Error('The role change was not confirmed.')
      query.reload()
      setMessage(grant ? 'Staff role assigned.' : role === 'all_staff_roles' ? 'Staff access deactivated.' : 'Staff role revoked.')
    } catch (failure) { setError(failure instanceof Error ? failure.message : 'Unable to update the staff role.') }
    finally { setBusy(false) }
  }
  return <><PageHeading title="Staff access" />
    <div className="grid gap-4">
      <Panel title="Role assignments">
        <LoadState busy={query.busy} error={query.error} retry={query.reload} />
        {message && <p role="status">{message}</p>}
        {error && <p role="alert" className="text-error">{error}</p>}
        {query.data && <><ul className="divide-y divide-line">{query.data.items.map(staff =>
          <li key={staff.id} className="grid gap-2 py-3">
            <p className="font-semibold">{staff.name}</p>
            {staff.roles.map(role => <div key={role} className="flex flex-wrap items-center gap-3">
              <span>{statusLabel(role)}</span>
              {staff.id !== query.data?.viewerId && !staff.roles.includes('super_admin') && <Button variant="outline" disabled={busy}
                onClick={() => { if (window.confirm('Revoke this staff role? The change takes effect immediately.')) void change(staff.id,role,false) }}>
                Revoke {statusLabel(role)}
              </Button>}
            </div>)}
            {staff.roles.length > 1 && staff.id !== query.data?.viewerId && !staff.roles.includes('super_admin') &&
              <Button variant="outline" disabled={busy} onClick={() => {
                if (window.confirm('Deactivate staff access by revoking every staff role?')) void change(staff.id,'all_staff_roles',false)
              }}>Deactivate staff access</Button>}
          </li>)}</ul>
          {!query.data.items.length && <p>No staff assignments were found.</p>}
          <div className="flex gap-2">
            {page.number>1 && <Button variant="outline" onClick={page.previous}>Previous</Button>}
            {query.data.nextCursor && <Button variant="outline" onClick={() => page.next(query.data!.nextCursor!)}>Next</Button>}
          </div>
          <form className="mt-5 grid gap-3 border-t border-line pt-4" onSubmit={event => {
            event.preventDefault()
            const form = new FormData(event.currentTarget)
            const id = formText(form,'userId')
            if (!uuidPattern.test(id)) { setError('Enter the verified Auth account UUID.'); return }
            void change(id,formText(form,'role'),true,formText(form,'name'))
          }}>
            <Field label="Verified Auth user UUID"><input name="userId" className="admin-input" required maxLength={36} /></Field>
            <Field label="Display name"><input name="name" className="admin-input" required maxLength={120} /></Field>
            <Field label="Role"><select name="role" className="admin-input" required>
              <option value="">Select a role</option>{Object.keys(query.data.roles).filter(role=>role!=='super_admin').map(role=>
                <option key={role} value={role}>{statusLabel(role)}</option>)}
            </select></Field>
            <Button type="submit" variant="navy" disabled={busy}>Assign staff role</Button>
          </form>
        </>}
      </Panel>
      {query.data && <Panel title="Role permissions">
        <div className="grid gap-3">{Object.entries(query.data.roles).map(([role,permissions]) =>
          <details key={role} className="rounded-panel border border-line p-3"><summary>{statusLabel(role)}</summary>
            <ul className="mt-2 grid gap-1 text-sm text-muted">{permissions.map(permission => <li key={permission}>{permission}</li>)}</ul>
          </details>)}</div>
        <div className="mt-4"><RecordLink to="/admin/audit">View audit history</RecordLink></div>
      </Panel>}
    </div>
  </>
}

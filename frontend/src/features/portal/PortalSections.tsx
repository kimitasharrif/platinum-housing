import { useState } from 'react'
import { Button } from '../../components/ui/Button'
import { releaseOperationsEnabled } from '../../lib/supabase'
import { setNotificationEmailPreference, useAdminQuery } from '../admin/admin-data'
import { Badge, Facts, LoadState, PageHeading, Panel, RecordLink } from '../admin/AdminUi'
import { dateTime, dollars } from '../admin/admin-format'

type BillingSection = 'quotes' | 'invoices' | 'payments'
type BillingItem = { id: string; invoice_id?: string; reference?: string; amount_cents: number; balance_cents?: number; status: string; occurred_at: string }
const titles = { quotes: 'Quotations', invoices: 'Invoices', payments: 'Payments' }

export function PortalBillingSection({ section }: { section: BillingSection }) {
  const query = useAdminQuery<BillingItem[], 'rental_portal_section'>('rental_portal_section', { p_section: section })
  return <><PageHeading title={titles[section]} /><Panel>
    <LoadState busy={query.busy} error={query.error} retry={query.reload} />
    {query.data && (query.data.length ? <ul className="divide-y divide-line">{query.data.map(item =>
      <li key={item.id} className="flex flex-wrap items-center justify-between gap-3 py-3">
        <div><RecordLink to={section === 'quotes' ? '/portal/quotes/' + item.id : '/portal/invoices/' + (item.invoice_id ?? item.id)}>
          {item.reference ?? 'Service quotation'}</RecordLink>
          <p className="text-sm text-muted">{dateTime(item.occurred_at)}</p></div>
        <div className="flex flex-wrap gap-2"><span>{dollars(item.amount_cents)}</span><Badge status={item.status} />
          {item.balance_cents !== undefined && <span className="text-sm text-muted">{dollars(item.balance_cents)} outstanding</span>}</div>
      </li>)}</ul> : <p>No {titles[section].toLowerCase()} yet.</p>)}
  </Panel></>
}

export function PortalProfile({ email }: { email?: string }) {
  const query = useAdminQuery<{ name: string; phone: string | null }, 'rental_portal_section'>('rental_portal_section', { p_section: 'profile' })
  return <><PageHeading title="My profile" /><Panel>
    <LoadState busy={query.busy} error={query.error} retry={query.reload} />
    {query.data && <><Facts items={[[ 'Name', query.data.name ], [ 'Verified account email', email ?? 'Unavailable' ],
      [ 'Contact phone', query.data.phone ?? 'Unavailable' ]]} /><p className="mt-4">Contact the housing team to update your customer profile.</p></>}
    {releaseOperationsEnabled && <EmailPreference />}
  </Panel></>
}

function EmailPreference() {
  const query = useAdminQuery<boolean, 'notification_email_preference'>('notification_email_preference', {})
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useState('')
  const [error, setError] = useState('')
  return <div className="mt-5 border-t border-line pt-4">
    <h2 className="font-semibold">Email notifications</h2>
    <p className="my-3">Receive account updates by email when delivery is available.</p>
    <LoadState busy={query.busy} error={query.error} retry={query.reload} />
    {query.data !== undefined && <form key={String(query.data)} className="flex flex-wrap items-center gap-3" onSubmit={async event => {
      event.preventDefault()
      const enabled = new FormData(event.currentTarget).has('enabled')
      setBusy(true); setMessage(''); setError('')
      try {
        await setNotificationEmailPreference(enabled)
        setMessage('Email preference saved.')
        query.reload()
      } catch { setError('Unable to save your email preference.') }
      finally { setBusy(false) }
    }}>
      <label className="flex gap-2"><input type="checkbox" name="enabled" defaultChecked={query.data} />Email me updates</label>
      <Button type="submit" variant="outline" disabled={busy}>Save preference</Button>
    </form>}
    {message && <p role="status" className="mt-3">{message}</p>}
    {error && <p role="alert" className="mt-3 text-error">{error}</p>}
  </div>
}

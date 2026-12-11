import { useState } from 'react'
import { Button } from '../../components/ui/Button'
import { useAdminAuth } from './admin-auth-context'
import { useAdminQuery } from './admin-data'
import { Badge, CommandDialog, DataTable, LoadState, PageHeading, Panel, RecordLink } from './AdminUi'
import { dollars } from './admin-format'
import { customerInvitationsEnabled } from '../../lib/supabase'
import { CommunicationsPanel } from './CommunicationsPanel'

type Setting = { code: string; value: number; version: number }
type CatalogItem = { id: string; code: string; label: string; kind: string; unit_cents: number; active: boolean }
const settingLabels: Record<string, string> = { screening_follow_up_days: 'Screening follow-up window', quote_valid_days: 'Default quotation validity' }

export function SettingsPage() {
  const auth = useAdminAuth()
  const query = useAdminQuery<{ settings: Setting[]; catalog: CatalogItem[] }, 'read_admin_settings'>('read_admin_settings', {})
  const [editing, setEditing] = useState<Setting | null>(null)
  return <>
    <PageHeading title="Settings" description="Operational defaults and service catalog." />
    <LoadState busy={query.busy} error={query.error} retry={query.reload} />
    {query.data && <div className="grid gap-4 lg:grid-cols-2">
      {auth.access?.permissions.includes('settings.manage') && <Panel title="Business settings">
        <ul className="divide-y divide-line">{query.data.settings.filter((item) => item.code in settingLabels).map((item) => <li key={item.code} className="flex flex-wrap items-center justify-between gap-2 py-3">
          <div><p className="text-sm font-semibold text-navy">{settingLabels[item.code] ?? item.code}</p>
            <p className="text-xs text-muted">{item.value} days</p></div>
          <Button variant="outline" onClick={() => setEditing(item)}>Edit</Button>
        </li>)}</ul>
      </Panel>}
      {auth.access?.permissions.includes('catalog.manage') && <Panel title="Service fees">
        {auth.access.permissions.includes('quotes.manage') && <p className="mb-4 text-sm"><RecordLink to="/admin/catalog">Manage catalog prices</RecordLink></p>}
        <DataTable items={query.data.catalog} identify={(row) => row.id} empty="No service prices are configured." columns={[
          { label: 'Service', cell: (row) => row.label }, { label: 'Fee', cell: (row) => dollars(row.unit_cents) },
          { label: 'Status', cell: (row) => <Badge status={row.active ? 'active' : 'inactive'} /> },
        ]} />
      </Panel>}
      {customerInvitationsEnabled && auth.access?.permissions.includes('settings.manage') &&
        auth.access.permissions.includes('customers.invite') && <CommunicationsPanel />}
    </div>}
    {editing && <CommandDialog title={settingLabels[editing.code] ?? editing.code} id={null} action="settings.update"
      onClose={() => setEditing(null)} onDone={() => { setEditing(null); query.reload() }}
      format={(form) => ({ code: editing.code, value: Number(form.get('value')), expectedVersion: editing.version })}>
      <label className="grid gap-2 text-sm font-semibold text-navy">Days<input name="value" type="number" className="admin-input" min={1}
        max={editing.code === 'screening_follow_up_days' ? 14 : 30} defaultValue={editing.value} step={1} required /></label>
    </CommandDialog>}
  </>
}

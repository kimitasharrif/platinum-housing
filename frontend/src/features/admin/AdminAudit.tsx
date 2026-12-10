import { useAdminQuery, useReleasePage } from './admin-data'
import type { Page } from './admin-data'
import { dateTime, statusLabel } from './admin-format'
import { ReleasePager } from './AdminReleaseUi'
import { DataTable, LoadState, PageHeading, Panel } from './AdminUi'

type AuditEvent = { id: string; created_at: string; actor_kind: string; action: string; entity_type: string; outcome: string }

export function AuditPage() {
  const page = useReleasePage()
  const query = useAdminQuery<Page<AuditEvent>, 'audit_list'>('audit_list', { p_after: page.after })
  return <>
    <PageHeading title="Audit history" />
    <LoadState busy={query.busy} error={query.error} retry={query.reload} />
    {query.data && <Panel><DataTable items={query.data.items} identify={(row) => row.id} empty="No events to display." columns={[
      { label: 'Time', cell: (row) => dateTime(row.created_at) },
      { label: 'Action', cell: (row) => statusLabel(row.action) },
      { label: 'Performed by', cell: (row) => statusLabel(row.actor_kind) },
      { label: 'Record type', cell: (row) => statusLabel(row.entity_type) },
      { label: 'Outcome', cell: (row) => statusLabel(row.outcome) },
    ]} /><ReleasePager page={page} cursor={query.data.nextCursor} /></Panel>}
  </>
}

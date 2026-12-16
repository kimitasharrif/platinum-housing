import { useState } from 'react'
import type { FormEvent } from 'react'
import { Search } from 'lucide-react'
import { Button } from '../../components/ui/Button'
import { useAdminAuth } from './admin-auth-context'
import { useAdminQuery } from './admin-data'
import type { CaseRow, CustomerRow, Page, ScreeningRow, StaffMember } from './admin-data'
import { Badge, DataTable, LoadState, PageHeading, PageSteps, RecordLink } from './AdminUi'
import { dateTime, dollars, statusLabel } from './admin-format'
import { expressHousingEnabled } from '../../lib/supabase'
import { expressStages, housingTypeLabels, reviewPaymentLabel } from '../../lib/express-housing'
import type { ExpressCustomerReview } from '../../lib/express-housing'
import { ExpressCustomerMore } from './ExpressCustomerRecord'

function useListFilters() {
  const [search, setSearch] = useState('')
  const [status, setStatus] = useState('')
  const [assignee, setAssignee] = useState('')
  const [sort, setSort] = useState('newest')
  const [cursors, setCursors] = useState<string[]>([])
  return {
    search, status, sort, assignee, page: cursors.length + 1, cursor: cursors.at(-1),
    onSearch(value: string) { setSearch(value); setCursors([]) },
    onStatus(value: string) { setStatus(value); setCursors([]) },
    onSort(value: string) { setSort(value); setCursors([]) },
    onAssignee(value: string) { setAssignee(value); setCursors([]) },
    next(value: string) { setCursors((current) => [...current, value]) },
    previous() { setCursors((current) => current.slice(0, -1)) },
    clear() { setSearch(''); setStatus(''); setAssignee(''); setSort('newest'); setCursors([]) },
  }
}

type Filters = ReturnType<typeof useListFilters>
function FilterBar({ filters, statuses, members, sorting, placeholder }: {
  filters: Filters; statuses: string[]; members?: StaffMember[]; sorting?: boolean; placeholder: string
}) {
  const [draft, setDraft] = useState('')
  function search(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    filters.onSearch(draft.trim())
  }
  return <div className="flex flex-wrap items-end gap-3 border-b border-line p-4">
    <form onSubmit={search} className="flex min-w-0 flex-1 items-end gap-2 sm:min-w-64">
      <label className="grid min-w-0 flex-1 gap-1.5 text-xs font-semibold text-navy">Search
        <input className="admin-input" placeholder={placeholder} value={draft} onChange={(e) => setDraft(e.target.value)} maxLength={80} />
      </label>
      <Button variant="navy" type="submit"><Search size={15} aria-hidden="true" />Search</Button>
    </form>
    <label className="grid flex-1 gap-1.5 text-xs font-semibold text-navy sm:flex-none">Status
      <select className="admin-input" value={filters.status} onChange={(e) => filters.onStatus(e.target.value)}>
        <option value="">All statuses</option>{statuses.map((status) => <option value={status} key={status}>{statusLabel(status)}</option>)}
      </select>
    </label>
    {members && <label className="grid flex-1 gap-1.5 text-xs font-semibold text-navy sm:flex-none">Assigned staff
      <select className="admin-input" value={filters.assignee} onChange={(e) => filters.onAssignee(e.target.value)}>
        <option value="">All staff</option>{members.map((member) => <option key={member.id} value={member.id}>{member.name}</option>)}
      </select>
    </label>}
    {sorting && <label className="grid gap-1.5 text-xs font-semibold text-navy">Submission order
      <select className="admin-input" value={filters.sort} onChange={(e) => filters.onSort(e.target.value)}><option value="newest">Newest first</option><option value="oldest">Oldest first</option></select>
    </label>}
    {(filters.search || filters.status || filters.assignee || filters.sort !== 'newest' || draft) &&
      <Button variant="text" onClick={() => { setDraft(''); filters.clear() }}>Clear filters</Button>}
  </div>
}

function Pagination({ filters, cursor }: { filters: Filters; cursor: string | null }) {
  return <PageSteps number={filters.page} canNext={Boolean(cursor)} previous={filters.previous} next={() => { if (cursor) filters.next(cursor) }} />
}

export function ScreeningListPage() {
  const filters = useListFilters()
  const auth = useAdminAuth()
  const query = useAdminQuery<Page<ScreeningRow>, 'list_screenings'>('list_screenings', {
    p_query: filters.search || undefined, p_status: filters.status || undefined, p_assigned: filters.assignee || undefined,
    p_sort: filters.sort, p_cursor: filters.cursor,
  })
  const staff = useAdminQuery<StaffMember[], 'staff_directory'>('staff_directory', {}, auth.access?.permissions.includes('screening.review') === true)
  return <>
    <PageHeading title="Screening inbox" description="Review and manage preliminary housing requests." />
    <section className="rounded-photo border border-line bg-white shadow-card" aria-label="Screening results">
      <FilterBar filters={filters} statuses={['submitted', 'in_review', 'needs_clarification', 'reviewed', 'closed', 'withdrawn']}
        members={staff.data?.filter((member) => member.screening)} sorting placeholder="Reference, name, or contact" />
      <LoadState busy={query.busy} error={query.error} retry={query.reload} />
      {query.data && <>
        <DataTable items={query.data.items} identify={(row) => row.id} empty="No screening requests match this view." columns={[
          { label: 'Reference', cell: (row) => <RecordLink to={'/admin/screening/' + row.id}>{row.reference}</RecordLink> },
          { label: 'Customer', cell: (row) => row.customer_display },
          { label: 'Status', cell: (row) => <Badge status={row.status} /> },
          { label: 'Area', cell: (row) => row.city_or_area },
          { label: 'Budget', cell: (row) => dollars(row.budget_cents) },
          { label: 'Assigned', cell: (row) => row.assigned_name ?? 'Unassigned' },
          { label: 'Submitted', cell: (row) => dateTime(row.submitted_at) },
        ]} /><Pagination filters={filters} cursor={query.data.nextCursor} />
      </>}
    </section>
  </>
}

export function CustomerListPage() {
  const filters = useListFilters()
  const auth = useAdminAuth()
  const canApprove = ['screening.review','cases.manage','quotes.manage']
    .every(permission => auth.access?.permissions.includes(permission))
  const query = useAdminQuery<Page<CustomerRow & { express?: ExpressCustomerReview | null }>, 'list_customers' | 'list_express_customers'>(
    expressHousingEnabled?'list_express_customers':'list_customers', {
    p_query: filters.search || undefined, p_status: filters.status || undefined, p_cursor: filters.cursor,
  })
  return <>
    <PageHeading title="Customers" description="Find scoped customer profiles and engagement history." />
    <section className="rounded-photo border border-line bg-white shadow-card" aria-label="Customer results">
      <FilterBar filters={filters} statuses={['provisional', 'active', 'inactive']} placeholder="Customer name, email, or phone" />
      <LoadState busy={query.busy} error={query.error} retry={query.reload} />
      {query.data && <>
        {expressHousingEnabled ? <ul className="divide-y divide-line">
          {query.data.items.map(customer => {
            const review = customer.express
            return <li key={customer.id} className="p-4">
              <dl className="grid grid-cols-2 gap-3 text-sm lg:grid-cols-6">
                <div className="col-span-2 min-w-0 lg:col-span-1"><dt className="sr-only">Customer</dt><dd><RecordLink to={'/admin/customers/'+customer.id}>{customer.first_name} {customer.last_name}</RecordLink></dd></div>
                <div><dt className="font-semibold">Housing service type</dt><dd>{review?.approved_housing_type??housingTypeLabels[review?.housing_type??'']??'Unspecified'}</dd></div>
                <div><dt className="font-semibold">Final service fee</dt><dd>{review?.total_cents==null?'—':dollars(review.total_cents)}</dd></div>
                <div><dt className="font-semibold">Service availability</dt><dd>{review ? expressStages[review.availability] : 'Pending'}</dd></div>
                <div><dt className="font-semibold">Payment</dt><dd>{reviewPaymentLabel(review?.stage)}</dd></div>
                <div><dt className="font-semibold">Actions</dt><dd><RecordLink to={'/admin/customers/'+customer.id+(review && canApprove?'#service-approval':'')}>
                  {review && canApprove?'Review service':'View customer'}</RecordLink></dd></div>
              </dl>
              {review && <ExpressCustomerMore review={review}/>}
            </li>
          })}
          {query.data.items.length===0 && <li className="p-4 text-sm">No customers match this view.</li>}
        </ul> : <DataTable items={query.data.items} identify={(row) => row.id} empty="No customers match this view." columns={[
          { label: 'Customer', cell: (row) => <RecordLink to={'/admin/customers/' + row.id}>{row.first_name} {row.last_name}</RecordLink> },
          { label: 'Contact', cell: (row) => <span className="break-all">{row.email ?? row.phone ?? '—'}</span> },
          { label: 'Preference', cell: (row) => row.preference },
          { label: 'Status', cell: (row) => <Badge status={row.status} /> },
          { label: 'Updated', cell: (row) => dateTime(row.updated_at) },
        ]} />}<Pagination filters={filters} cursor={query.data.nextCursor} />
      </>}
    </section>
  </>
}

export function CaseListPage() {
  const filters = useListFilters()
  const auth = useAdminAuth()
  const staff = useAdminQuery<StaffMember[], 'staff_directory'>('staff_directory', {}, auth.access?.permissions.includes('cases.assign') === true)
  const query = useAdminQuery<Page<CaseRow>, 'list_cases'>('list_cases', {
    p_query: filters.search || undefined, p_status: filters.status || undefined,
    p_assigned: filters.assignee || undefined, p_cursor: filters.cursor,
  })
  return <>
    <PageHeading title="Housing cases" description="Track active work, assignments, and case outcomes." />
    <section className="rounded-photo border border-line bg-white shadow-card" aria-label="Case results">
      <FilterBar filters={filters} statuses={['open', 'searching', 'matched', 'assisting', 'completed', 'closed']}
        members={staff.data?.filter((member) => member.cases)} placeholder="Case reference or customer name" />
      <LoadState busy={query.busy} error={query.error} retry={query.reload} />
      {query.data && <>
        <DataTable items={query.data.items} identify={(row) => row.id} empty="No housing cases match this view." columns={[
          { label: 'Case', cell: (row) => <RecordLink to={'/admin/cases/' + row.id}>{row.reference}</RecordLink> },
          { label: 'Customer', cell: (row) => row.customer_display },
          { label: 'Status', cell: (row) => <Badge status={row.status} /> },
          { label: 'Assigned', cell: (row) => row.assigned_name ?? 'Staff member' },
          { label: 'Next step', cell: (row) => <span className="block max-w-56 break-words">{row.next_step ?? '—'}</span> },
          { label: 'Updated', cell: (row) => dateTime(row.updated_at) },
        ]} /><Pagination filters={filters} cursor={query.data.nextCursor} />
      </>}
    </section>
  </>
}

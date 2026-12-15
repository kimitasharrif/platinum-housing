import { ClipboardList, ContactRound, FolderOpen, Hourglass, ListChecks, Timer } from 'lucide-react'
import { useAdminQuery } from './admin-data'
import type { Activity } from './admin-data'
import { ActivityList, Badge, DataTable, Facts, LoadState, PageHeading, Panel, RecordLink } from './AdminUi'
import { dateTime, dollars } from './admin-format'
import { automationQueueEnabled, expressHousingEnabled, offerInvitationsEnabled, serviceOffersEnabled } from '../../lib/supabase'
import { AutomationQueue } from './AutomationQueue'
import { useAdminAuth } from './admin-auth-context'
import { ExpressOperations } from './ExpressHousing'

type Dashboard = {
  screening: { total: number; submitted: number; inReview: number; clarification: number }
  cases: { active: number; completed: number }
  pendingFollowUps: number
  recent: { id: string; reference: string; status: string; submitted_at: string }[]
  activity: Activity[]
}

export function DashboardPage() {
  const { access } = useAdminAuth()
  const query = useAdminQuery<Dashboard, 'admin_dashboard'>('admin_dashboard', {})
  const showOffers = serviceOffersEnabled && Boolean(access?.permissions.includes('quotes.manage'))
  const offers = useAdminQuery<Record<string, number>, 'service_offer_operations'>('service_offer_operations', {}, showOffers)
  const showInvites = showOffers && offerInvitationsEnabled && Boolean(access?.permissions.includes('customers.invite'))
  const invitations = useAdminQuery<{quote_id: string; reference: string; attempts: number; next_attempt_at: string | null; state: string}[],
    'offer_invitation_queue'>('offer_invitation_queue', {}, showInvites)
  if (!query.data) return <><PageHeading title="Operations dashboard" /><LoadState busy={query.busy} error={query.error} retry={query.reload} /></>
  const { screening, cases, pendingFollowUps, recent, activity } = query.data
  const cards = [
    { label: 'Screening requests', value: screening.total, icon: ClipboardList },
    { label: 'New requests', value: screening.submitted, icon: ContactRound },
    { label: 'Under review', value: screening.inReview, icon: ListChecks },
    { label: 'Awaiting clarification', value: screening.clarification, icon: Hourglass },
    { label: 'Active housing cases', value: cases.active, icon: FolderOpen },
    { label: 'Completed cases', value: cases.completed, icon: ListChecks },
    { label: 'Follow-ups due', value: pendingFollowUps, icon: Timer },
  ]
  return <>
    <PageHeading title="Operations dashboard" description="Screening and case activity within your access scope." />
    {expressHousingEnabled && ['screening.read','cases.manage','quotes.manage'].every(permission => access?.permissions.includes(permission)) &&
      <div className="mb-4"><ExpressOperations /></div>}
    <dl className="grid grid-cols-2 gap-3 lg:grid-cols-4">
      {cards.map(({ label, value, icon: Icon }) => <div key={label} className="rounded-photo border border-line bg-white p-4 shadow-card">
        <Icon size={20} className="mb-3 text-bronze" aria-hidden="true" /><dt className="text-xs font-semibold text-muted">{label}</dt>
        <dd className="mt-1 font-heading text-2xl font-bold text-navy">{value}</dd>
      </div>)}
    </dl>
    {showOffers && <div className="mt-6"><Panel title="Service offers and bookings">
      <LoadState busy={offers.busy} error={offers.error} retry={offers.reload} />
      {offers.data && <Facts items={[
        ['Approved offers', offers.data.approved], ['Awaiting payment', offers.data.awaitingPayment],
        ['Payment processing', offers.data.processing], ['Booked services', offers.data.booked],
        ['Fully paid', offers.data.fullyPaid], ['Expired', offers.data.expired],
        ['Payment exceptions', offers.data.paymentExceptions], ['Failed automation', offers.data.failedAutomation],
        ['Verified service payments', dollars(offers.data.verifiedCents)], ['Outstanding service balances', dollars(offers.data.outstandingCents)],
      ]} />}
    </Panel></div>}
    {showInvites && <div className="mt-6"><Panel title="Offer invitation queue">
      <LoadState busy={invitations.busy} error={invitations.error} retry={invitations.reload} />
      {invitations.data && <DataTable items={invitations.data} identify={row => row.quote_id} empty="No offer invitations in your scope." columns={[
        { label: 'Case', cell: row => row.reference }, { label: 'State', cell: row => <Badge status={row.state} /> },
        { label: 'Attempts', cell: row => row.attempts },
        { label: 'Next check', cell: row => row.next_attempt_at && ['queued','sending'].includes(row.state) ? dateTime(row.next_attempt_at) : '—' },
      ]} />}
    </Panel></div>}
    {automationQueueEnabled && access?.permissions.includes('quotes.manage') && <div className="mt-6"><AutomationQueue /></div>}
    <div className="mt-6 grid gap-4 xl:grid-cols-2">
      <Panel title="Recent submissions">
        <DataTable items={recent} identify={(row) => row.id} empty="New submissions will appear here once requests are received." columns={[
          { label: 'Reference', cell: (row) => <RecordLink to={'/admin/screening/' + row.id}>{row.reference}</RecordLink> },
          { label: 'Status', cell: (row) => <Badge status={row.status} /> },
          { label: 'Submitted', cell: (row) => dateTime(row.submitted_at) },
        ]} />
      </Panel>
      <Panel title="Recent activity"><ActivityList activity={activity} /></Panel>
    </div>
  </>
}

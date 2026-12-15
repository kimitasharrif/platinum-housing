import { useRef, useState } from 'react'
import { Bell, Building2, ChevronDown, ClipboardList, ContactRound, CreditCard, FolderOpen, House, LayoutDashboard, ListChecks, Menu, Receipt, Settings2, Tags, X } from 'lucide-react'
import { Link, NavLink, Outlet, useLocation } from 'react-router-dom'
import { Button } from '../../components/ui/Button'
import { AdminSignOut } from './AdminAuthPages'
import { adminHome } from './admin-landing'
import { useAdminAuth } from './admin-auth-context'
import { runAdminCommand, useAdminQuery } from './admin-data'
import { RecordLink } from './AdminUi'
import { dateTime } from './admin-format'
import { rentalApplicationsEnabled, releaseOperationsEnabled } from '../../lib/supabase'

const navigation = [
  { label: 'Dashboard', path: '/admin/dashboard', icon: LayoutDashboard, permissions: ['dashboard.read'] },
  { label: 'Screening', path: '/admin/screening', icon: ClipboardList, permissions: ['screening.read'] },
  { label: 'Customers', path: '/admin/customers', icon: ContactRound, permissions: ['customers.manage'] },
  { label: 'Housing cases', path: '/admin/cases', icon: FolderOpen, permissions: ['cases.manage'] },
  { label: 'Landlords', path: '/admin/landlords', icon: ContactRound, permissions: ['inventory.manage'] },
  { label: 'Properties', path: '/admin/properties', icon: Building2, permissions: ['inventory.manage'] },
  { label: 'Housing matches', path: '/admin/matches', icon: House, permissions: ['matches.manage'] },
  ...(rentalApplicationsEnabled ? [
    { label: 'Rental applications', path: '/admin/applications', icon: ListChecks, permissions: ['applications.manage'] },
    { label: 'Verification', path: '/admin/verification', icon: ClipboardList, permissions: ['applications.manage'] },
  ] : []),
  { label: 'Service catalog', path: '/admin/catalog', icon: Tags, permissions: ['catalog.manage'] },
  { label: 'Quotations', path: '/admin/quotes', icon: ListChecks, permissions: ['quotes.manage'] },
  { label: 'Invoices', path: '/admin/invoices', icon: Receipt, permissions: ['quotes.manage', 'payments.record', 'payments.verify'] },
  { label: 'Payments', path: '/admin/payments', icon: CreditCard, permissions: ['payments.record', 'payments.verify'] },
  ...(releaseOperationsEnabled ? [
    { label: 'Operations reports', path: '/admin/reports', icon: ListChecks, permissions: ['reports.read'] },
  ] : []),
  { label: 'Staff Management', path: '/admin/users', icon: ContactRound, permissions: ['staff.manage'] },
  { label: 'Settings', path: '/admin/settings', icon: Settings2, permissions: ['settings.manage', 'catalog.manage'] },
  { label: 'Audit history', path: '/admin/audit', icon: ClipboardList, permissions: ['audit.read'] },
]
type Notice = { id: string; kind: string; created_at: string; read_at: string | null; entity_id: string | null }
const automationNotices: Record<string, { label: string; to: string; action: string }> = {
  service_job_failed: { label: 'Service automation job needs review', to: '/admin/dashboard', action: 'Open dashboard' },
  offer_invitation_failed: { label: 'Automatic customer invitation needs review', to: '/admin/dashboard', action: 'Open dashboard' },
  business_email_failed: { label: 'Business email delivery needs review', to: '/admin/settings', action: 'Open settings' },
}

function Notifications() {
  const query = useAdminQuery<{ unread: number; items: Notice[] }, 'read_notifications'>('read_notifications', {})
  const [failure, setFailure] = useState('')
  const [pending, setPending] = useState<string | null>(null)
  return <details className="relative" onToggle={(event) => { if (event.currentTarget.open) query.reload() }}>
    <summary className="admin-summary" aria-label={'Notifications' + (query.data?.unread ? ', ' + query.data.unread + ' unread' : '')}>
      <Bell size={18} aria-hidden="true" />
      {!!query.data?.unread && <span className="rounded-full bg-gold px-1.5 text-[0.65rem] font-bold text-navy">{query.data.unread > 99 ? '99+' : query.data.unread}</span>}
    </summary>
    <div className="admin-popover w-[min(22rem,calc(100vw-2rem))]">
      <h2 className="font-heading text-sm font-bold text-navy">Notifications</h2>
      {query.busy && <p className="mt-3 text-sm text-muted" role="status">Loading notices…</p>}
      {query.error && <p className="mt-3 text-sm text-error" role="alert">{query.error}</p>}
      {failure && <p className="mt-3 text-sm text-error" role="alert">{failure}</p>}
      {query.data?.items.length === 0 && <p className="mt-3 text-sm text-muted">You have no notices.</p>}
      <ul className="mt-2 max-h-96 divide-y divide-line overflow-y-auto">{query.data?.items.map((notice) => {
        const automation = Object.hasOwn(automationNotices, notice.kind) ? automationNotices[notice.kind] : undefined
        return <li key={notice.id} className="py-3 text-sm">
          <p className="font-semibold">{automation?.label ?? (notice.kind === 'screening_assigned' ? 'Screening assigned' : 'New screening request')}</p>
          <p className="my-1 text-xs text-muted">{dateTime(notice.created_at)}</p>
          {automation && <RecordLink to={automation.to}>{automation.action}</RecordLink>}
          {notice.entity_id && <RecordLink to={'/admin/screening/' + notice.entity_id}>View request</RecordLink>}
          {!notice.read_at && <Button variant="text" disabled={Boolean(pending)} onClick={async () => {
            setPending(notice.id); setFailure('')
            try { await runAdminCommand('notifications.read', notice.id, {}, crypto.randomUUID()); query.reload() }
            catch { setFailure('Unable to mark the notice as read.') }
            finally { setPending(null) }
          }}>Mark read</Button>}
        </li>
      })}</ul>
    </div>
  </details>
}

export function AdminLayout() {
  const auth = useAdminAuth()
  const current = useLocation()
  const mobileToggle = useRef<HTMLButtonElement>(null)
  const [expandedAt, setExpandedAt] = useState<string | null>(null)
  const expanded = expandedAt === current.pathname
  const allowed = navigation.filter((item) => item.permissions.some((permission) => auth.access?.permissions.includes(permission)))
  const section = allowed.find((item) => current.pathname.startsWith(item.path))
  const home = adminHome(auth.access)

  const links = allowed.map(({ path, label, icon: Icon }) => <NavLink key={path} to={path} onClick={() => setExpandedAt(null)}
    className={({ isActive }) => 'flex min-h-11 items-center gap-3 rounded-panel px-3 text-sm font-semibold ' + (isActive ? 'bg-white text-navy' : 'text-white/85 hover:bg-white/10 hover:text-white')}>
    <Icon size={18} aria-hidden="true" />{label}
  </NavLink>)
  return <div className="min-h-dvh bg-cream text-ink">
    <a href="#admin-main" className="skip-link">Skip to content</a>
    <div className="lg:grid lg:min-h-dvh lg:grid-cols-[15rem_minmax(0,1fr)]">
      <aside className="hidden bg-deep-navy px-5 py-6 text-white lg:block">
        <Link to={home}><img src="/brand/logo-light.svg" width="197" height="44" alt="Platinum Housing Solutions" /></Link>
        <nav aria-label="Administration" className="mt-9 grid gap-2">{links}</nav>
        <Link to="/" className="mt-8 inline-block px-3 text-sm text-white/80 underline underline-offset-4">Public website</Link>
      </aside>
      <div className="min-w-0">
        <header className="relative z-10 flex min-h-16 items-center justify-between gap-3 border-b border-line bg-white px-4 sm:px-7">
          <div className="flex min-w-0 items-center gap-3">
            <button type="button" ref={mobileToggle} className="menu-toggle lg:hidden" aria-label={expanded ? 'Close administration menu' : 'Open administration menu'}
              aria-expanded={expanded} aria-controls="mobile-admin-menu" onClick={() => setExpandedAt(expanded ? null : current.pathname)}>
              {expanded ? <X size={20} aria-hidden="true" /> : <Menu size={20} aria-hidden="true" />}
            </button>
            <nav aria-label="Breadcrumb" className="min-w-0 text-xs font-semibold text-muted">
              <Link to={home} className="hover:underline">Administration</Link>
              {section && <><span aria-hidden="true"> / </span><Link to={section.path} className="text-navy hover:underline">{section.label}</Link></>}
            </nav>
          </div>
          <div key={current.key} className="flex shrink-0 items-center gap-2">
            {auth.access?.permissions.includes('screening.read') && <Notifications />}
            <details className="relative">
              <summary className="admin-summary"><span className="hidden sm:inline">{auth.access?.displayName ?? 'Account'}</span><span className="sm:hidden">Account</span><ChevronDown size={14} aria-hidden="true" /></summary>
              <div className="admin-popover w-60"><p className="mb-3 break-all text-sm text-muted">{auth.email}</p><AdminSignOut /></div>
            </details>
          </div>
          <nav id="mobile-admin-menu" hidden={!expanded} className="absolute inset-x-0 top-full grid max-h-[75dvh] gap-2 overflow-y-auto bg-deep-navy p-4 text-white shadow-lg lg:hidden" aria-label="Mobile administration"
            onKeyDown={(event) => { if (event.key === 'Escape') { setExpandedAt(null); mobileToggle.current?.focus() } }}>
            {links}
          </nav>
        </header>
        <main id="admin-main" tabIndex={-1} className="mx-auto max-w-7xl px-4 py-6 sm:px-7 sm:py-8">
          <Outlet />
        </main>
      </div>
    </div>
  </div>
}

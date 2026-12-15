import { Navigate, Route, Routes } from 'react-router-dom'
import { AdminAuth } from './AdminAuth'
import { AdminAccountNotice, AdminGuard, ForgotPasswordPage, LoginPage, MfaPage, ResetPasswordPage } from './AdminAuthPages'
import { adminHome } from './admin-landing'
import { DashboardPage } from './AdminDashboard'
import { CaseDetailPage, CustomerDetailPage, ScreeningDetailPage } from './AdminDetails'
import { AdminLayout } from './AdminLayout'
import { CaseListPage, CustomerListPage, ScreeningListPage } from './AdminLists'
import { SettingsPage } from './AdminSettings'
import { PageHeading, RecordLink } from './AdminUi'
import { useAdminAuth } from './admin-auth-context'
import { InventoryPage } from './AdminInventory'
import { BillingPage } from './AdminBilling'
import { AuditPage } from './AdminAudit'
import { ApplicationDetail, ApplicationList } from '../applications/ApplicationPages'
import { rentalApplicationsEnabled, releaseOperationsEnabled, staffManagementEnabled } from '../../lib/supabase'
import { AdminReports } from './AdminOperations'
import { StaffManagement, StaffDetailPage } from './StaffManagement'
import { StaffActivation } from './StaffActivation'
import { CaseMessages } from '../portal/CaseMessages'

function SettingsAccess() {
  const { access } = useAdminAuth()
  const permission = access?.permissions.includes('catalog.manage') ? 'catalog.manage' : 'settings.manage'
  return <AdminGuard permission={permission}><SettingsPage /></AdminGuard>
}

function FinanceAccess({ kind }: { kind: 'invoices' | 'payments' }) {
  const { access } = useAdminAuth()
  const permissions = kind === 'invoices' ? ['quotes.manage', 'payments.record', 'payments.verify'] : ['payments.record', 'payments.verify']
  const permission = permissions.find((value) => access?.permissions.includes(value)) ?? permissions[0]
  return <AdminGuard permission={permission}><BillingPage key={kind} kind={kind} /></AdminGuard>
}

function AdminHome() {
  const { access } = useAdminAuth()
  return <Navigate to={adminHome(access)} replace />
}

export default function AdminRoutes() {
  return <AdminAuth><Routes>
    <Route index element={<AdminGuard><AdminHome /></AdminGuard>} />
    <Route path="login" element={<LoginPage />} />
    <Route path="account" element={<AdminGuard><AdminAccountNotice /></AdminGuard>} />
    <Route path="forgot-password" element={<ForgotPasswordPage />} />
    <Route path="reset-password" element={<ResetPasswordPage />} />
    <Route path="mfa" element={<MfaPage />} />
    <Route path="activate" element={<StaffActivation />} />
    <Route path="activate/mfa" element={staffManagementEnabled ? <MfaPage activation /> : <Navigate to="/admin/activate" replace />} />
    <Route element={<AdminGuard><AdminLayout /></AdminGuard>}>
      <Route path="dashboard" element={<AdminGuard permission="dashboard.read"><DashboardPage /></AdminGuard>} />
      <Route path="screening" element={<AdminGuard permission="screening.read"><ScreeningListPage /></AdminGuard>} />
      <Route path="screening/:id" element={<AdminGuard permission="screening.read"><ScreeningDetailPage /></AdminGuard>} />
      <Route path="customers" element={<AdminGuard permission="customers.manage"><CustomerListPage /></AdminGuard>} />
      <Route path="customers/:id" element={<AdminGuard permission="customers.manage"><CustomerDetailPage /></AdminGuard>} />
      <Route path="cases" element={<AdminGuard permission="cases.manage"><CaseListPage /></AdminGuard>} />
      <Route path="cases/:id" element={<AdminGuard permission="cases.manage"><CaseDetailPage /></AdminGuard>} />
      <Route path="settings" element={<SettingsAccess />} />
      <Route path="landlords" element={<AdminGuard permission="inventory.manage"><InventoryPage key="landlords" kind="landlords" /></AdminGuard>} />
      <Route path="properties" element={<AdminGuard permission="inventory.manage"><InventoryPage key="properties" kind="properties" /></AdminGuard>} />
      <Route path="matches" element={<AdminGuard permission="matches.manage"><InventoryPage key="matches" kind="matches" /></AdminGuard>} />
      <Route path="catalog" element={<AdminGuard permission="catalog.manage"><BillingPage key="catalog" kind="catalog" /></AdminGuard>} />
      <Route path="quotes" element={<AdminGuard permission="quotes.manage"><BillingPage key="quotes" kind="quotes" /></AdminGuard>} />
      <Route path="invoices" element={<FinanceAccess kind="invoices" />} />
      <Route path="payments" element={<FinanceAccess kind="payments" />} />
      <Route path="audit" element={<AdminGuard permission="audit.read"><AuditPage /></AdminGuard>} />
      {rentalApplicationsEnabled && <Route path="applications" element={<AdminGuard permission="applications.manage"><ApplicationList staff /></AdminGuard>} />}
      {rentalApplicationsEnabled && <Route path="applications/:id" element={<AdminGuard permission="applications.manage"><ApplicationDetail key="staff" staff /></AdminGuard>} />}
      {rentalApplicationsEnabled && <Route path="verification" element={<AdminGuard permission="applications.manage"><ApplicationList key="verification" staff verification /></AdminGuard>} />}
      {releaseOperationsEnabled && <Route path="reports" element={<AdminGuard permission="reports.read"><AdminReports /></AdminGuard>} />}
      <Route path="users" element={<AdminGuard permission="staff.manage"><StaffManagement /></AdminGuard>} />
      <Route path="users/:id" element={<AdminGuard permission="staff.manage"><StaffDetailPage /></AdminGuard>} />
      {releaseOperationsEnabled && <Route path="cases/:id/messages" element={<AdminGuard permission="cases.manage"><CaseMessages staff /></AdminGuard>} />}
      <Route path="*" element={<><PageHeading title="Administration page unavailable" /><RecordLink to="/admin">Return to administration</RecordLink></>} />
    </Route>
  </Routes></AdminAuth>
}

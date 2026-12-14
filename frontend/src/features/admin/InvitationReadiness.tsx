import { useAdminAuth } from './admin-auth-context'
import { RecordLink } from './AdminUi'

export function InvitationReadiness({ audience }: { audience: 'staff' | 'customer' }) {
  const { access } = useAdminAuth()
  return <p role="status" className="text-sm">
    {audience === 'staff'
      ? 'Staff invitations are paused. Verify the official Gmail SMTP sender and staff activation before sending.'
      : 'Automated customer invitations are paused. Verify the official Gmail SMTP sender and customer activation before sending.'}
    {' '}{access?.permissions.includes('staff.manage') && access.permissions.includes('settings.manage') &&
      <RecordLink to="/admin/settings#integrations">Open integration settings</RecordLink>}
  </p>
}

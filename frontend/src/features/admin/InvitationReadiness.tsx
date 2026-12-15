import { useAdminAuth } from './admin-auth-context'
import { RecordLink } from './AdminUi'

export function InvitationReadiness({ audience }: { audience: 'staff' | 'customer' }) {
  const { access } = useAdminAuth()
  return <p role="status" className="text-sm">
    {audience === 'staff'
      ? 'Staff invitations are paused. Verify the official Gmail SMTP sender and staff activation before sending.'
      : 'Customer invitation delivery is paused. You can review the saved recipient and preview the email. Sending requires the official Gmail SMTP sender and hosted activation to be verified.'}
    {' '}{access?.permissions.includes('staff.manage') && access.permissions.includes('settings.manage') &&
      <RecordLink to="/admin/settings#integrations">Open integration settings</RecordLink>}
  </p>
}

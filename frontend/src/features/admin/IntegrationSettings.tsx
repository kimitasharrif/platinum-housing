import { customerInvitationsEnabled, staffManagementEnabled } from '../../lib/supabase'
import { CommunicationsPanel } from './CommunicationsPanel'
import { Facts, Panel } from './AdminUi'
import { useAdminAuth } from './admin-auth-context'

const authDashboard = 'https://supabase.com/dashboard/project/pidxyvgyetusvseioupp/auth'
const providerReadiness = (enabled: boolean) => enabled ? 'Verification required' : 'Disabled'

export function IntegrationSettings() {
  const { access } = useAdminAuth()
  if (!access?.permissions.includes('staff.manage') || !access.permissions.includes('settings.manage')) return null

  return <section id="integrations" aria-labelledby="integrations-heading" className="mt-6 scroll-mt-6">
    <h2 id="integrations-heading" className="mb-3 font-heading text-xl font-bold text-navy">Integrations</h2>
    <div className="grid gap-4 lg:grid-cols-2">
      <Panel title="Authentication email">
        <Facts items={[
          ['Staff invitation website switch', providerReadiness(staffManagementEnabled)],
          ['Customer invitation website switch', providerReadiness(customerInvitationsEnabled)],
          ['SMTP and hosted activation', 'Verify in Supabase'],
        ]} />
        <ul className="mt-4 space-y-2 text-sm">
          <li><a className="text-navy underline" href={authDashboard + '/smtp'}>Open Supabase SMTP settings</a></li>
          <li><a className="text-navy underline" href={authDashboard + '/templates'}>Open Auth email templates</a></li>
          <li><a className="text-navy underline" href={authDashboard + '/url-configuration'}>Open Auth redirect settings</a></li>
        </ul>
      </Panel>
      {access.permissions.includes('customers.invite') && <CommunicationsPanel />}
      <Panel title="Credential rotation">
        <p className="text-sm">Revoke a compromised Gmail app password in the Google account, then enter the replacement directly in Supabase SMTP settings. Verify receipt and activation in an approved test inbox before enabling invitations.</p>
        <a className="mt-3 inline-block text-sm text-navy underline" href="https://myaccount.google.com/apppasswords">Manage Google app passwords</a>
      </Panel>
      <Panel title="Production rollout">
        <Facts items={[
          ['Stripe Checkout and signed webhooks', 'Separate sandbox and live runtimes. Verify readiness in Stripe.'],
          ['Twilio SMS and callbacks', 'Not implemented'],
          ['Offer reminders and expiration automation', 'Worker available. Verify the schedule in Supabase.'],
        ]} />
        <p className="mt-3 text-sm">The existing business email queue and its delivery history are shown above. Provider acceptance and confirmed delivery are separate checks.</p>
      </Panel>
    </div>
  </section>
}

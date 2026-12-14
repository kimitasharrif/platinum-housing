import { useState } from 'react'
import { Button } from '../../components/ui/Button'
import { supabase } from '../../lib/supabase'
import { COMMUNICATION_SENDER } from './CustomerPortalCard'
import { useAdminQuery } from './admin-data'
import { Facts, LoadState, Panel } from './AdminUi'
import { dateTime, statusLabel } from './admin-format'

type Delivery = { kind: string; state: string; created_at: string; attempt: number; provider_id: string | null
  customer_id: string | null; record_id: string | null; failure_code: string | null }
type Settings = { enabled: boolean; testAvailable: boolean; history: Delivery[] }

export function CommunicationsPanel() {
  const query = useAdminQuery<Settings,'communication_settings'>('communication_settings',{})
  const [pending,setPending] = useState(false)
  const [result,setResult] = useState('')
  const [error,setError] = useState('')
  const categories = ['Screening and case updates','Housing opportunities','Quotations and invoices','Payment updates','Rental applications and landlord decisions']
  return <Panel title="Email and communications">
    <Facts items={[[ 'Sender name','Platinum Housing Solutions' ],[ 'Auth sender',COMMUNICATION_SENDER ],
      ['Auth transport','Supabase Auth with Gmail custom SMTP'],['Business transport','Resend HTTPS'],
      ['Business email',query.data ? query.data.enabled ? 'Queue enabled' : 'Disabled' : 'Status unavailable'],
      ['Delivery', 'Check submission results in delivery history']]} />
    <LoadState busy={query.busy} error={query.error} retry={query.reload} />
    <details className="mt-4"><summary className="cursor-pointer font-semibold">Email template previews</summary>
      <div className="grid gap-3 pt-3 text-sm">
        <p><strong>Invitation and activation</strong> · Verify the email, create a password, and open your housing workspace.</p>
        <p><strong>Password recovery</strong> · Use the secure link to reset your password.</p>
        <p><strong>Email confirmation</strong> · Confirm this address for your account.</p>
        <p><strong>Security notifications</strong> · Your account security settings changed. Contact support if you did not request this.</p>
        <p><strong>Business update</strong> · Sign in to view an update securely.</p>
      </div>
    </details>
    <p className="mt-4 text-sm">{query.data?.enabled ? 'Enabled business categories for opted-in customers' : 'Configured business categories'}</p>
    <ul className="mt-2 list-disc ps-5 text-sm">{categories.map(category => <li key={category}>{category}</li>)}</ul>
    {query.data?.testAvailable && <div className="mt-4"><Button variant="outline" disabled={pending} onClick={async () => {
      if (!supabase || pending) return
      setPending(true);setResult('');setError('')
      try {
        const {error}=await supabase.rpc('communication_settings',{p_test:true})
        if (error) throw error
        setResult('Test email queued for the approved test inbox.')
        query.reload()
      } catch { setError('The test email could not be queued. Check the configured test inbox or wait before retrying.') }
      finally {setPending(false)}
    }}>Queue test email</Button></div>}
    {result && <p role="status" className="mt-3">{result}</p>}
    {error && <p role="alert" className="mt-3 text-error">{error}</p>}
    {query.data && <div className="mt-5"><h3 className="font-semibold">Recent delivery history</h3>
      {query.data.history.length ? <ul className="mt-2 divide-y divide-line text-sm">{query.data.history.map((item,index) =>
        <li className="py-2" key={item.created_at+index}>
          <p>{statusLabel(item.kind)} · {statusLabel(item.state)}</p>
          <p className="text-muted">{dateTime(item.created_at)} · Attempts {item.attempt}</p>
          {item.provider_id && <p className="break-all">Provider reference {item.provider_id}</p>}
          {item.failure_code && <p>{statusLabel(item.failure_code)}</p>}
        </li>)}</ul> : <p className="mt-2 text-sm">No queued or submitted business emails yet.</p>}</div>}
  </Panel>
}

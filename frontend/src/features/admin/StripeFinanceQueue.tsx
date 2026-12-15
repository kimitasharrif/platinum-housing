import { useState } from 'react'
import { Button } from '../../components/ui/Button'
import { supabase } from '../../lib/supabase'
import { AdminDataError, useAdminQuery } from './admin-data'
import { dateTime, dollars, formText, statusLabel } from './admin-format'
import { Badge, CommandDialog, DataTable, LoadState, Panel } from './AdminUi'

type Exception = { id: string; reference: string | null; category: string; state: string; review: string | null
  amount_cents: number | null; recorded_at: string }

export function StripeFinanceQueue() {
  const queue = useAdminQuery<Exception[],'stripe_finance_exceptions'>('stripe_finance_exceptions',{})
  const [selected,setSelected] = useState<Exception | null>(null)
  const [category,setCategory] = useState('')
  const [search,setSearch] = useState('')
  const [exportError,setExportError] = useState(false)
  const rows = (queue.data ?? []).filter(row => (!category || row.category === category) &&
    (row.reference ?? row.id).toLowerCase().includes(search.trim().toLowerCase()))
  function exportCsv() {
    const cell = (value: string | number | null) => {
      const text = String(value ?? '')
      return '"' + (/^[\s=+@-]/.test(text) ? "'" : '') + text.replaceAll('"','""') + '"'
    }
    const csv = [['Invoice','Category','Provider status','Amount (USD cents)','Recorded','Review status'],
      ...rows.map(row => [row.reference,row.category,row.state,row.amount_cents,row.recorded_at,row.review])].
      map(row => row.map(cell).join(',')).join('\r\n')
    const url = URL.createObjectURL(new Blob([csv],{type:'text/csv;charset=utf-8'}))
    const link = document.createElement('a')
    link.href=url
    link.download='PHS-stripe-finance-review.csv'
    link.click()
    window.setTimeout(() => URL.revokeObjectURL(url),1000)
  }
  return <Panel title="Stripe refund and dispute review">
    <LoadState busy={queue.busy} error={queue.error} retry={queue.reload} />
    {queue.data && <div className="mb-4 flex flex-wrap items-end gap-3">
      <label className="grid gap-1 text-sm">Invoice reference<input className="admin-input" type="search"
        value={search} onChange={event => setSearch(event.target.value)} /></label>
      <label className="grid gap-1 text-sm">Category<select className="admin-input" value={category}
        onChange={event => setCategory(event.target.value)}>
        <option value="">All categories</option>
        {[...new Set(queue.data.map(row => row.category))].map(value => <option key={value} value={value}>{statusLabel(value)}</option>)}
      </select></label>
      <Button variant="outline" disabled={!rows.length} onClick={exportCsv}>Export CSV</Button>
      <Button variant="outline" disabled={!rows.length} onClick={async () => {
        setExportError(false)
        try {
          const {createA4Document} = await import('../../lib/pdf')
          createA4Document({
            title:'Stripe finance review',subtitle:'Filtered recent provider events',
            rows:rows.map(row => ({label:[row.reference ?? 'Unmatched',statusLabel(row.category),statusLabel(row.state),
              statusLabel(row.review ?? 'unreviewed'),dateTime(row.recorded_at)].join(' / '),
            value:row.amount_cents === null ? '—' : dollars(row.amount_cents)})),
          }).save('PHS-stripe-finance-review.pdf')
        } catch {setExportError(true)}
      }}>Export PDF</Button>
      {exportError && <p role="alert" className="text-sm text-error">The PDF could not be generated.</p>}
    </div>}
    {queue.data && <p className="mb-3 text-sm text-muted">Search and exports cover the 100 most recent events.</p>}
    {queue.data && <DataTable items={rows} identify={row => row.id} empty="No Stripe adjustments or exceptions match this view." columns={[
      { label:'Invoice',cell:row => row.reference ?? 'Unmatched' },
      { label:'Category',cell:row => statusLabel(row.category) },
      { label:'Provider status',cell:row => <Badge status={row.state} /> },
      { label:'Amount',cell:row => row.amount_cents === null ? '—' : dollars(row.amount_cents) },
      { label:'Recorded',cell:row => dateTime(row.recorded_at) },
      { label:'Review status',cell:row => statusLabel(row.review ?? 'unreviewed') },
      { label:'Action',cell:row => <Button variant="text" onClick={() => setSelected(row)}>Review</Button> },
    ]} />}
    {selected && <CommandDialog title="Review Stripe event" id={selected.id} action="stripe.review" submitLabel="Save review"
      format={form => ({ decision:formText(form,'decision') })}
      run={async (_action,event,payload,key) => {
        if (!event || !supabase || !payload || typeof payload!=='object' || Array.isArray(payload) || typeof payload.decision!=='string')
          throw new AdminDataError('Review request is unavailable.')
        const {data,error} = await supabase.rpc('stripe_review_exception',{p_event:event,p_decision:payload.decision,p_request:key})
        if (error || !data) throw new AdminDataError('Unable to record review. Reload the queue and try again.')
        return {}
      }}
      onClose={() => setSelected(null)} onDone={() => { setSelected(null);queue.reload() }}>
      <p className="text-sm">Reviewing this event records an audit decision. Stripe determines the payment and adjustment outcome.</p>
      <label className="grid gap-2 text-sm">Decision<select name="decision" className="admin-input" required defaultValue="">
        <option value="" disabled>Select a decision</option>
        <option value="reviewed">Reviewed</option>
        <option value="needs_follow_up">Needs follow-up</option>
        <option value="resolved">Resolved</option>
      </select></label>
    </CommandDialog>}
  </Panel>
}

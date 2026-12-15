import { useState } from 'react'
import { Button } from '../../components/ui/Button'
import { supabase } from '../../lib/supabase'
import { AdminDataError, useAdminQuery } from './admin-data'
import { dateTime, formText, statusLabel } from './admin-format'
import { Badge, CommandDialog, DataTable, LoadState, Panel, RecordLink } from './AdminUi'

type Job = {
  quote_id: string; case_id: string; reference: string; kind: string; state: string; due_at: string;
  attempts: number; overdue: boolean; retryable: boolean
  history: {id: number; state: string; attempts: number; created_at: string; operator_retry: boolean}[]
}
type Queue = {items: Job[]; nextOffset: number | null; failed: number; overdue: number}

export function AutomationQueue() {
  const [filter,setFilter] = useState({state:'all',reference:'',offset:0})
  const [selected,setSelected] = useState<Job | null>(null)
  const [feedback,setFeedback] = useState('')
  const query = useAdminQuery<Queue,'service_automation_queue'>('service_automation_queue',{
    p_filter:filter.state,p_reference:filter.reference,p_offset:filter.offset,
  })
  const result = query.data
  return <Panel title="Service automation queue">
    <form className="mb-4 flex flex-wrap items-end gap-3" onSubmit={event => {
      event.preventDefault()
      const form = new FormData(event.currentTarget)
      setFilter({state:formText(form,'state'),reference:formText(form,'reference'),offset:0})
      setFeedback('')
    }}>
      <label className="grid gap-1 text-sm">Housing case reference
        <input className="admin-input" name="reference" type="search" maxLength={64} />
      </label>
      <label className="grid gap-1 text-sm">Job status
        <select className="admin-input" name="state" defaultValue="all">
          <option value="all">All jobs</option>
          {['overdue','failed','queued','completed','skipped'].map(state =>
            <option key={state} value={state}>{statusLabel(state)}</option>)}
        </select>
      </label>
      <Button type="submit" variant="outline">Apply filters</Button>
    </form>
    <LoadState busy={query.busy} error={query.error} retry={query.reload} />
    {feedback && <p className="mb-3 text-sm" role="status">{feedback}</p>}
    {result && <>
      {(result.failed > 0 || result.overdue > 0) && <p className="mb-3 text-sm font-semibold" role="status">
        {result.failed} failed · {result.overdue} overdue in the selected case scope
      </p>}
      <DataTable items={result.items} identify={row => row.quote_id+row.kind} empty="No scheduled jobs match this view." columns={[
        {label:'Case',cell:row => <RecordLink to={'/admin/cases/'+row.case_id}>{row.reference}</RecordLink>},
        {label:'Job',cell:row => statusLabel(row.kind)},
        {label:'Status',cell:row => <Badge status={row.overdue ? 'overdue' : row.state} />},
        {label:'Due',cell:row => dateTime(row.due_at)},
        {label:'Attempts',cell:row => row.attempts},
        {label:'History and action',cell:row => <div className="grid gap-2">
          {!!row.history.length && <details><summary>Recent history</summary><ul className="text-xs">
            {row.history.map(item => <li key={item.id}>{dateTime(item.created_at)} · {item.operator_retry ? 'Operator retry' : statusLabel(item.state)} · {item.attempts}</li>)}
          </ul></details>}
          {row.retryable && <Button variant="text" onClick={() => setSelected(row)}>Retry job</Button>}
        </div>},
      ]} />
      <div className="mt-4 flex gap-2">
        <Button variant="outline" disabled={!filter.offset}
          onClick={() => setFilter({...filter,offset:Math.max(0,filter.offset-25)})}>Previous</Button>
        <Button variant="outline" disabled={result.nextOffset===null}
          onClick={() => setFilter({...filter,offset:result.nextOffset ?? filter.offset})}>Next</Button>
      </div>
    </>}
    {selected && <CommandDialog title="Retry failed automation job" id={selected.quote_id} action="automation.retry"
      submitLabel="Confirm retry" format={() => ({})}
      run={async () => {
        const response = await supabase?.rpc('retry_service_automation_job',{p_quote:selected.quote_id,p_kind:selected.kind})
        if (response?.error || response?.data!==true) throw new AdminDataError('This job is no longer eligible to retry. Refresh the queue.')
        return {}
      }}
      onClose={() => setSelected(null)} onDone={() => {setSelected(null);query.reload();setFeedback('The job was requeued.')}}>
      <p>The worker will recheck eligibility before processing this job. One staff retry is available per failed job.</p>
    </CommandDialog>}
  </Panel>
}

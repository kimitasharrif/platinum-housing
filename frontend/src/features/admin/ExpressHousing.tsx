import { useRef, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { Button } from '../../components/ui/Button'
import { supabase } from '../../lib/supabase'
import { createOfferToken, hashOfferToken } from '../../lib/service-offer-link'
import { expressStages } from '../../lib/express-housing'
import type { ExpressProgress } from '../../lib/express-housing'
import { useAdminAuth } from './admin-auth-context'
import { AdminDataError, useAdminQuery } from './admin-data'
import type { ScreeningDetail } from './admin-data'
import { dateTime, dollars, formText, statusLabel } from './admin-format'
import { CommandDialog, Facts, LoadState, Panel, RecordLink } from './AdminUi'
import { Field } from './AdminReleaseUi'

type Service = { id: string; label: string; kind: 'base' | 'addon'; cents: number }
type Property = { id: string; label: string; city: string; region: string; rent_cents: number; eligible: boolean }
type Detail = { row: ExpressProgress | null; approvalReady: boolean; services: Service[] }

const invitationLabel = (state: string) => ({ provider_accepted:'Accepted for delivery', submission_unknown:'Delivery needs review',
  activated:'Portal active', cancelled:'Revoked', failed:'Delivery failed', not_invited:'Not invited' }[state] ?? statusLabel(state))

export function ExpressScreeningPanel({ screening, refresh }: { screening: ScreeningDetail; refresh: () => void }) {
  const navigate = useNavigate()
  const { access } = useAdminAuth()
  const canInvite = access?.permissions.includes('customers.invite') && access.permissions.includes('customers.manage')
  const query = useAdminQuery<Detail,'express_operations'>('express_operations',{p_screening:screening.id})
  const [dialog,setDialog] = useState(false)
  const [action,setAction] = useState('approve')
  const [propertyQuery,setPropertyQuery] = useState('')
  const [notice,setNotice] = useState('')
  const [selection,setSelection] = useState<string[]>([])
  const offerHash = useRef<{request:string; hash:string} | null>(null)
  const properties = useAdminQuery<{items:Property[]},'property_directory'>('property_directory',
    {p_filters:{state:'verified',query:propertyQuery}}, dialog && ['approve','available'].includes(action))
  const data = query.data
  const row = data?.row
  const closed = ['closed','withdrawn'].includes(screening.status)
  const locked = row && ['approved','awaiting_payment','partially_paid','paid'].includes(row.stage)
  const confirm = action==='approve'||action==='available'
  const approvalLabel = canInvite ? 'Approve & Invite Customer' : 'Approve service offer'
  const label = action==='approve' ? approvalLabel : 'Save availability'
  return <Panel title="Express housing approval">
    <LoadState busy={query.busy} error={query.error} retry={query.reload} />
    {row && data && <>
      <Facts items={[
        ['Workflow status',expressStages[row.stage]],['Housing availability',expressStages[row.availability]],
        ['Customer invitation',invitationLabel(row.invitation)],['Service fee',row.total_cents===null ? null : dollars(row.total_cents)],
        ['Verified amount paid',row.invoice_id ? dollars(row.verified_cents) : null],['Offer expires',row.expires_at ? dateTime(row.expires_at) : null],
      ]} />
      {notice && <p className="my-3 text-sm" role="status">{notice}</p>}
      {!data.approvalReady && <p className="my-3 text-sm text-muted">Service approvals are paused until an approved offer policy is enabled.</p>}
      {!closed && !locked && <Button className="mt-3" variant="navy" onClick={() => {
        setSelection([]); setPropertyQuery(''); setAction(data.approvalReady ? 'approve' : 'awaiting_availability'); setDialog(true)
      }}>{data.approvalReady ? approvalLabel : 'Review housing availability'}</Button>}
      {canInvite && row.case_id && row.quote_id && !['cancelled','expired'].includes(row.stage) && row.invitation!=='activated' &&
        <div className="mt-3"><RecordLink to={`/admin/customers/${screening.customer.id}?inviteCase=${row.case_id}#customer-portal`}>Review customer invitation</RecordLink></div>}
      {row.invoice_id && <div className="mt-3"><RecordLink to="/admin/invoices">Open invoices</RecordLink></div>}
    </>}
    {dialog && data && <CommandDialog id={screening.id} title="Review housing availability and service" action={action}
      submitLabel={label} submitDisabled={action==='approve' && !data.approvalReady}
      format={form => ({ property:formText(form,'property'), services:[formText(form,'base'),...form.getAll('addon').map(String)].filter(Boolean),
        confirmed:form.has('confirmed'), note:formText(form,'note') })}
      run={async (_action,_id,payload,request) => {
        if (!supabase) throw new AdminDataError('Express housing is unavailable.')
        const fields=payload as {property:string;services:string[];confirmed:boolean;note:string}
        // The invitation resumes the owned case. This hash keeps compatibility with the existing offer link model.
        if (action==='approve' && offerHash.current?.request!==request) {
          offerHash.current={request,hash:await hashOfferToken(createOfferToken())}
        }
        const {error,data:result}=await supabase.rpc('express_screening_command',{p_screening:screening.id,p_version:screening.version,
          p_request:request,p_action:action,p_property:fields.property||undefined,p_services:fields.services,
          p_confirmed:fields.confirmed,p_note:fields.note||undefined,p_token_hash:action==='approve' ? offerHash.current?.hash : undefined})
        if (error) {
          if (error.code==='40001') { refresh(); throw new AdminDataError('The screening changed. Reopen the review with the latest details.') }
          if (error.code==='23505') { query.reload(); throw new AdminDataError('This case already has a current offer or invoice.') }
          if (error.code==='42501') throw new AdminDataError('Your current staff session cannot perform this action.',true)
          throw new AdminDataError('The review could not be saved. Check housing availability, the selected services and the approved offer policy.')
        }
        return {id:(result as { caseId?: string })?.caseId}
      }} onClose={() => setDialog(false)} onDone={caseId => {
        setDialog(false); query.reload(); refresh()
        if (action==='approve' && canInvite && caseId) navigate(`/admin/customers/${screening.customer.id}?inviteCase=${caseId}#customer-portal`)
        else setNotice(action==='approve' ? 'Service offer approved. An authorized staff member can review the customer invitation.' : 'Housing availability updated.')
      }}>
      <Field label="Decision"><select className="admin-input" value={action} onChange={event => setAction(event.target.value)}>
        <option value="pending_review">Pending review</option><option value="awaiting_availability">Awaiting availability confirmation</option>
        <option value="unavailable">Housing unavailable</option><option value="available">Housing available</option>
        {data.approvalReady && <option value="approve">Approve service offer</option>}
      </select></Field>
      {confirm && <>
        <Field label="Search verified properties"><input type="search" className="admin-input" maxLength={80} value={propertyQuery}
          onChange={event => setPropertyQuery(event.target.value)} /></Field>
        <LoadState busy={properties.busy} error={properties.error} retry={properties.reload} />
        <Field label="Verified housing opportunity"><select name="property" className="admin-input" required>
          <option value="">Select an opportunity</option>{properties.data?.items.filter(item => item.eligible).map(item =>
            <option key={item.id} value={item.id}>{item.label} · {item.city}, {item.region} · {dollars(item.rent_cents)} rent</option>)}
        </select></Field>
        <Field label="How did you confirm availability?"><input name="note" className="admin-input" required maxLength={300} /></Field>
        <label className="flex items-start gap-3 text-sm"><input type="checkbox" name="confirmed" required className="mt-0.5 size-4 shrink-0 accent-navy" />
          <span>I confirmed current availability directly through an authorized contact.</span></label>
      </>}
      {action==='approve' && <>
        <Field label="Base service"><select className="admin-input" name="base" required value={selection[0]??''}
          onChange={event => setSelection([event.target.value,...selection.slice(1)])}>
          <option value="">Select one service</option>{data.services.filter(s=>s.kind==='base').map(s=><option key={s.id} value={s.id}>{s.label} · {dollars(s.cents)}</option>)}
        </select></Field>
        <fieldset className="grid gap-2"><legend className="field-label">Agreed additional services</legend>
          {data.services.filter(s=>s.kind==='addon').map(s=><label key={s.id} className="flex items-start gap-3 text-sm">
            <input className="mt-0.5 size-4 shrink-0 accent-navy" name="addon" value={s.id} type="checkbox" checked={selection.slice(1).includes(s.id)}
              disabled={selection.length>=3 && !selection.includes(s.id)} onChange={event => setSelection(current => event.target.checked ? [current[0]??'',...current.slice(1),s.id] : current.filter(id=>id!==s.id))} />
            {s.label} · {dollars(s.cents)}</label>)}
        </fieldset>
        <p className="text-sm text-muted">Estimated service fee {dollars(data.services.reduce((total,item)=>selection.includes(item.id)?total+item.cents:total,0))}. The approved fee is calculated from the current catalog. The landlord decides rental approval.</p>
      </>}
    </CommandDialog>}
  </Panel>
}

export function ExpressOperations() {
  const [stage,setStage] = useState('')
  const [offset,setOffset] = useState(0)
  const query = useAdminQuery<{items:ExpressProgress[];counts:Record<string,number>;nextOffset:number|null},'express_operations'>('express_operations',
    {p_stage:stage||undefined,p_offset:offset})
  return <Panel title="Express housing operations">
    <LoadState busy={query.busy} error={query.error} retry={query.reload} />
    <Field label="Filter by workflow status"><select className="admin-input" value={stage} onChange={event=>{setStage(event.target.value);setOffset(0)}}>
      <option value="">All statuses</option>{Object.entries(expressStages).map(([value,name])=>
        <option key={value} value={value}>{name} ({query.data?.counts[value]??0})</option>)}
    </select></Field>
    {query.data?.items.length===0 && <p className="my-3 text-sm">No screening requests match this status.</p>}
    {!!query.data?.items.length && <ul className="mt-3 divide-y divide-line">{query.data.items.map(item=><li key={item.screening_id} className="flex flex-wrap justify-between gap-2 py-3 text-sm">
      <RecordLink to={'/admin/screening/'+item.screening_id}>{item.reference}</RecordLink>
      <span>{expressStages[item.stage]} · {invitationLabel(item.invitation)}{item.checkout_state==='expired'?' · Checkout expired':''}</span>
    </li>)}</ul>}
    <div className="mt-3 flex gap-2"><Button variant="outline" disabled={!offset} onClick={()=>setOffset(value=>Math.max(0,value-25))}>Previous</Button>
      <Button variant="outline" disabled={query.data?.nextOffset==null} onClick={()=>setOffset(query.data?.nextOffset??0)}>Next</Button></div>
  </Panel>
}

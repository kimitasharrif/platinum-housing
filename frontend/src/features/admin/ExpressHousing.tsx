import { useRef, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { Button } from '../../components/ui/Button'
import { supabase } from '../../lib/supabase'
import { createOfferToken, hashOfferToken } from '../../lib/service-offer-link'
import { expressStages, housingTypeLabels } from '../../lib/express-housing'
import type { ExpressCustomerReview, ExpressProgress } from '../../lib/express-housing'
import { useAdminAuth } from './admin-auth-context'
import { AdminDataError, useAdminQuery } from './admin-data'
import type { ScreeningDetail } from './admin-data'
import { dateTime, dollars, formText, statusLabel } from './admin-format'
import { parseMoney } from '../screening/screening.validation'
import { CommandDialog, Facts, LoadState, Panel, RecordLink } from './AdminUi'
import { Field } from './AdminReleaseUi'

type Service = { id: string; label: string; code: string; kind: 'base' | 'addon'; cents: number }
type Property = { id: string; label: string; city: string; region: string; rent_cents: number; eligible: boolean }
type Detail = { row: ExpressCustomerReview | null; approvalReady: boolean; services: Service[] }
type ReviewScreening = Pick<ScreeningDetail, 'id' | 'version' | 'status'> & { customer: { id: string } }
type DiscountKind = 'none' | 'fixed' | 'percent'

const invitationLabel = (state: string) => ({ provider_accepted:'Accepted for delivery', submission_unknown:'Delivery needs review',
  activated:'Portal active', cancelled:'Revoked', failed:'Delivery failed', not_invited:'Not invited' }[state] ?? statusLabel(state))

export function ExpressScreeningPanel({ screening, refresh }: { screening: ReviewScreening; refresh: () => void }) {
  const navigate = useNavigate()
  const { access } = useAdminAuth()
  const canInvite = access?.permissions.includes('customers.invite') && access.permissions.includes('customers.manage')
  const query = useAdminQuery<Detail,'express_price_review'>('express_price_review',{p_screening:screening.id})
  const [dialog,setDialog] = useState(false)
  const [action,setAction] = useState('approve')
  const [propertyQuery,setPropertyQuery] = useState('')
  const [notice,setNotice] = useState('')
  const [selection,setSelection] = useState<string[]>([])
  const [discountKind,setDiscountKind] = useState<DiscountKind>('none')
  const [discountInput,setDiscountInput] = useState('')
  const offerHash = useRef<{request:string; hash:string} | null>(null)
  const properties = useAdminQuery<{items:Property[]},'property_directory'>('property_directory',
    {p_filters:{state:'verified',query:propertyQuery}}, dialog && ['approve','available'].includes(action))
  const data = query.data
  const row = data?.row
  const closed = ['closed','withdrawn'].includes(screening.status)
  const locked = Boolean(row?.invoice_id || row?.quote_status==='accepted')
  const canApprove = Boolean(data?.approvalReady && !locked)
  const revising = row?.quote_status==='published' && Boolean(row.quote_id)
  const confirm = action==='approve'||action==='available'
  const mapped = data?.services.find(service => service.code===row?.base_code)
  const baseUnavailable = Boolean(row?.base_code && !mapped)
  const selectedBase = mapped?.id ?? selection[0] ?? ''
  const selectedAddons = selection.slice(1)
  const total = data?.services.reduce((sum,service) => selectedBase===service.id || selectedAddons.includes(service.id) ? sum+service.cents : sum,0) ?? 0
  const discountValue = discountKind==='none' ? 0 : parseMoney(discountInput)
  const discountEstimate = !Number.isSafeInteger(discountValue) ? null : discountKind==='percent'
    ? Math.floor((total*discountValue+5000)/10000) : discountValue
  const approvalLabel = canInvite ? 'Approve & Invite Customer' : 'Approve service offer'
  const label = action==='approve' ? revising ? 'Publish revised offer' : approvalLabel : 'Save availability'
  return <Panel title="Express housing approval">
    <LoadState busy={query.busy} error={query.error} retry={query.reload} />
    {row && data && <>
      <Facts items={[
        ['Workflow status',expressStages[row.stage]],['Housing availability',expressStages[row.availability]],
        ['Customer invitation',invitationLabel(row.invitation)],['Monthly rental budget',dollars(row.budget_cents)],
        ['Original service fee',row.original_cents!==undefined ? dollars(row.original_cents) : null],
        ['Discount',row.discount_cents ? dollars(row.discount_cents) : null],['Final service fee',row.total_cents===null ? null : dollars(row.total_cents)],
        ['Verified amount paid',row.invoice_id ? dollars(row.verified_cents) : null],['Offer expires',row.expires_at ? dateTime(row.expires_at) : null],
      ]} />
      {notice && <p className="my-3 text-sm" role="status">{notice}</p>}
      {!data.approvalReady && <p className="my-3 text-sm text-muted">Service approvals are paused until an approved offer policy is enabled.</p>}
      {!closed && <Button className="mt-3" variant="navy" onClick={() => {
        setSelection([mapped?.id ?? row.services.find(service=>service.kind==='base')?.id ?? '',
          ...row.services.filter(service=>service.kind==='addon').map(service=>service.id)])
        setDiscountKind(row.discount_kind??'none'); setDiscountInput(row.discount_value ? (row.discount_value/100).toFixed(2) : '')
        setPropertyQuery('')
        setAction(canApprove ? 'approve' : row.availability==='available' ? 'available' : revising ? 'pending_review' : 'awaiting_availability')
        setDialog(true)
      }}>{revising ? 'Revise offer or availability' : canApprove ? approvalLabel : 'Review housing availability'}</Button>}
      {canInvite && row.case_id && row.quote_id && !['cancelled','expired'].includes(row.stage) && row.invitation!=='activated' &&
        <div className="mt-3"><RecordLink to={`/admin/customers/${screening.customer.id}?inviteCase=${row.case_id}#customer-portal`}>Review customer invitation</RecordLink></div>}
      {row.invoice_id && <div className="mt-3"><RecordLink to="/admin/invoices">Open invoices</RecordLink></div>}
    </>}
    {dialog && data && <CommandDialog id={screening.id} title="Review housing availability and service" action={action}
      submitLabel={label} submitDisabled={action==='approve' && (!canApprove || baseUnavailable)}
      format={form => {
        if (action==='approve' && discountKind!=='none' && (!Number.isSafeInteger(discountValue) || discountValue<=0 || (discountKind==='percent' && discountValue>=10000))) {
          throw new AdminDataError('Enter a positive discount with up to two decimal places. Percentage discounts must be below 100%.')
        }
        return { property:formText(form,'property'), services:[selectedBase,...selectedAddons].filter(Boolean),
          confirmed:form.has('confirmed'), note:formText(form,'note'), serviceConfirmed:form.has('baseConfirmed'),
          discountKind:action==='approve'?discountKind:'none', discountValue:action==='approve'?discountValue:0,
          discountReason:action==='approve'&&discountKind!=='none'?formText(form,'discountReason'):'' }
      }}
      run={async (_action,_id,payload,request) => {
        if (!supabase) throw new AdminDataError('Express housing is unavailable.')
        const fields=payload as {property:string;services:string[];confirmed:boolean;note:string;serviceConfirmed:boolean;
          discountKind:DiscountKind;discountValue:number;discountReason:string}
        // The invitation resumes the owned case. This hash keeps compatibility with the existing offer link model.
        if (action==='approve' && offerHash.current?.request!==request) {
          offerHash.current={request,hash:await hashOfferToken(createOfferToken())}
        }
        const {error,data:result}=await supabase.rpc('express_price_command',{p_screening:screening.id,p_version:screening.version,
          p_request:request,p_action:action,p_property:fields.property||undefined,p_services:fields.services,
          p_confirmed:fields.confirmed,p_note:fields.note||undefined,p_token_hash:action==='approve' ? offerHash.current?.hash : undefined,
          p_service_confirmed:fields.serviceConfirmed,p_discount_kind:fields.discountKind,p_discount_value:fields.discountValue,
          p_discount_reason:fields.discountReason||undefined,p_revision:revising?row?.quote_id??undefined:undefined,
          p_revision_version:revising?row?.quote_version??undefined:undefined})
        if (error) {
          if (error.code==='40001') { refresh(); throw new AdminDataError('The screening changed. Reopen the review with the latest details.') }
          if (error.code==='23505') { query.reload(); throw new AdminDataError('This case already has a current offer or accepted invoice. Reload to check its status.') }
          if (error.code==='42501') throw new AdminDataError('Your current staff session cannot perform this action.',true)
          if (error.code==='22023' && error.message.startsWith('Discount must leave')) throw new AdminDataError(error.message)
          throw new AdminDataError('The review could not be saved. Check housing availability, the selected services and the approved offer policy.')
        }
        return {id:(result as { caseId?: string })?.caseId}
      }} onClose={() => setDialog(false)} onDone={caseId => {
        setDialog(false); query.reload(); refresh()
        if (action==='approve' && canInvite && caseId) navigate(`/admin/customers/${screening.customer.id}?inviteCase=${caseId}#customer-portal`)
        else setNotice(action==='approve' ? 'Service offer approved. An authorized staff member can review the customer invitation.' : 'Housing availability updated.')
      }}>
      <Field label="Decision"><select className="admin-input" value={action} onChange={event => setAction(event.target.value)}>
        <option value={revising ? 'pending_review' : 'awaiting_availability'}>Pending</option>
        <option value="unavailable">Unavailable</option><option value={canApprove ? 'approve' : 'available'}>Available</option>
      </select></Field>
      {revising && <p className="text-sm text-muted">Publishing a revision replaces the current offer. The customer must accept the revised offer before paying.</p>}
      {confirm && <>
        <Facts items={[
          ['Screening housing type',housingTypeLabels[row?.housing_type??'']??'Needs confirmation'],
          ['Bedrooms',row?.bedrooms],['Monthly rental budget',row ? dollars(row.budget_cents) : null],
          ['Preferred area',row?.city_or_area],['Desired move-in date',row?.desired_move_on],
        ]}/>
        <Field label="Search verified properties"><input type="search" className="admin-input" maxLength={80} value={propertyQuery}
          onChange={event => setPropertyQuery(event.target.value)} /></Field>
        <LoadState busy={properties.busy} error={properties.error} retry={properties.reload} />
        <Field label="Verified housing opportunity"><select name="property" className="admin-input" defaultValue={row?.property_id??''} required>
          <option value="">Select an opportunity</option>{row?.property_id && !properties.data?.items.some(item=>item.id===row.property_id&&item.eligible) &&
            <option value={row.property_id}>Previously selected opportunity</option>}{properties.data?.items.filter(item => item.eligible).map(item =>
            <option key={item.id} value={item.id}>{item.label} · {item.city}, {item.region} · {dollars(item.rent_cents)} rent</option>)}
        </select></Field>
        <Field label="How did you confirm availability?"><input name="note" className="admin-input" required maxLength={300} /></Field>
        <label className="flex items-start gap-3 text-sm"><input type="checkbox" name="confirmed" required className="mt-0.5 size-4 shrink-0 accent-navy" />
          <span>I confirmed current availability directly through an authorized contact.</span></label>
      </>}
      {confirm && <>
        {mapped ? <Facts items={[[ 'Base service',mapped.label ],['Catalog base fee',dollars(mapped.cents)]]} /> :
          baseUnavailable ? <p className="text-sm text-error">The catalog service for this screening is inactive or unavailable.</p> :
          <Field label="Confirm base service"><select className="admin-input" name="base" required={action==='approve'} value={selection[0]??''}
          onChange={event => setSelection([event.target.value,...selectedAddons])}>
          <option value="">Select one service</option>{data.services.filter(s=>s.kind==='base').map(s=><option key={s.id} value={s.id}>{s.label} · {dollars(s.cents)}</option>)}
        </select></Field>}
      </>}
      {action==='approve' && <>
        {!mapped && !baseUnavailable && <label className="flex items-start gap-3 text-sm"><input type="checkbox" name="baseConfirmed" required className="mt-0.5 size-4 shrink-0 accent-navy" />
          I confirmed the base service for these screening answers.</label>}
        <fieldset className="grid gap-2"><legend className="field-label">Agreed additional services</legend>
          {data.services.filter(s=>s.kind==='addon').map(s=><label key={s.id} className="flex items-start gap-3 text-sm">
            <input className="mt-0.5 size-4 shrink-0 accent-navy" name="addon" value={s.id} type="checkbox" checked={selection.slice(1).includes(s.id)}
              disabled={selection.length>=3 && !selection.includes(s.id)} onChange={event => setSelection(current => event.target.checked ? [current[0]??'',...current.slice(1),s.id] : current.filter(id=>id!==s.id))} />
            {s.label} · {dollars(s.cents)}</label>)}
        </fieldset>
        <Field label="Discount"><select className="admin-input" value={discountKind} onChange={event => {setDiscountKind(event.target.value as DiscountKind);setDiscountInput('')}}>
          <option value="none">No discount</option><option value="fixed">Fixed amount in USD</option><option value="percent">Percentage</option>
        </select></Field>
        {discountKind!=='none' && <div className="grid gap-3 sm:grid-cols-2">
          <Field label={discountKind==='fixed'?'Discount amount in USD':'Discount percentage'}><input className="admin-input" value={discountInput}
            onChange={event=>setDiscountInput(event.target.value)} inputMode="decimal" maxLength={12} required /></Field>
          <Field label="Discount reason"><input className="admin-input" name="discountReason" defaultValue={row?.discount_reason??''} maxLength={300} required /></Field>
        </div>}
        <Facts items={[
          ['Catalog service total',dollars(total)],['Estimated discount',discountEstimate==null?null:dollars(discountEstimate)],
          ['Estimated payable fee',discountEstimate==null?null:dollars(Math.max(0,total-discountEstimate))],
        ]}/>
        <p className="text-sm text-muted">The approved fee is calculated from the current catalog. The landlord decides rental approval.</p>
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

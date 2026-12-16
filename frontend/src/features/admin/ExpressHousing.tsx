import { useRef, useState } from 'react'
import { useLocation, useNavigate } from 'react-router-dom'
import { Button } from '../../components/ui/Button'
import { supabase } from '../../lib/supabase'
import { expressStages, housingTypeLabels, offerApprovalReasons, serviceOfferSettingsPath } from '../../lib/express-housing'
import type { ExpressCustomerReview, ExpressProgress } from '../../lib/express-housing'
import { useAdminAuth } from './admin-auth-context'
import { AdminDataError, useAdminQuery } from './admin-data'
import type { ScreeningDetail } from './admin-data'
import { dateTime, dollars, formText, statusLabel } from './admin-format'
import { parseMoney } from '../screening/screening.validation'
import { CommandDialog, Facts, LoadState, Panel, RecordLink } from './AdminUi'
import { Field } from './AdminReleaseUi'

type Service = { id: string; label: string; code: string; kind: 'base' | 'addon'; cents: number }
type Detail = { row: ExpressCustomerReview | null; approvalReady: boolean; approvalBlockers?: string[]; services: Service[] }
type ReviewScreening = Pick<ScreeningDetail, 'id' | 'version' | 'status'> & { customer: { id: string } }
type DiscountKind = 'none' | 'fixed' | 'percent'
type Decision = 'pending_review' | 'available' | 'unavailable'
type ApprovalAction = 'save' | 'payment' | 'invite'
type ApprovalFields = { operation: ApprovalAction; availability: Decision; services?: string[]; overrideReason?: string;
  discountKind?: DiscountKind; discountValue?: number; discountReason?: string }

const invitationLabel = (state: string) => ({ provider_accepted:'Accepted for delivery', submission_unknown:'Delivery needs review',
  activated:'Portal active', cancelled:'Revoked', failed:'Delivery failed', not_invited:'Not invited' }[state] ?? statusLabel(state))

export function ExpressScreeningPanel({ screening, refresh }: { screening: ReviewScreening; refresh: () => void }) {
  const navigate = useNavigate()
  const location = useLocation()
  const { access } = useAdminAuth()
  const canInvite = access?.permissions.includes('customers.invite') && access.permissions.includes('customers.manage')
  const canPublish = ['screening.review','cases.manage','quotes.manage'].every(permission => access?.permissions.includes(permission))
  const canManagePolicy = access?.permissions.includes('settings.manage') && access.permissions.includes('staff.manage')
  const query = useAdminQuery<Detail,'express_price_review'>('express_price_review',{p_screening:screening.id})
  const [dialog,setDialog] = useState(false)
  const [decision,setDecision] = useState<Decision>('pending_review')
  const [selection,setSelection] = useState<string[]>([])
  const [discountKind,setDiscountKind] = useState<DiscountKind>('none')
  const [discountInput,setDiscountInput] = useState('')
  const [overrideReason,setOverrideReason] = useState('')
  const [discountReason,setDiscountReason] = useState('')
  const requestedAction = useRef<ApprovalAction>('save')
  const data = query.data
  const row = data?.row
  const notice = location.state?.expressScreening===screening.id ? location.state.expressNotice as string : ''
  const closed = ['closed','withdrawn'].includes(screening.status)
  const locked = row?.quote_status==='accepted' || Boolean(row?.invoice_id)
  const linked = row?.offer_kind==='property_linked' && ['accepted','published','quotation_published'].includes(row.quote_status??'')
  const revising = row?.offer_kind==='catalog' && ['draft','published','quotation_published'].includes(row.quote_status??'')
  const available = decision==='available'
  const recommended = data?.services.find(service => service.kind==='base' && service.code===row?.base_code)
  const selectedBase = data?.services.find(service => service.kind==='base' && service.id===selection[0])
  const selectedAddons = selection.slice(1)
  const needsReason = selectedBase && selectedBase.code!==row?.base_code
  const total = data?.services.reduce((sum,service) => selection.includes(service.id) ? sum+service.cents : sum,0) ?? 0
  const discountValue = discountKind==='none' ? 0 : parseMoney(discountInput)
  const discountEstimate = !Number.isSafeInteger(discountValue) ? null : discountKind==='percent'
    ? Math.floor((total*discountValue+5000)/10000) : discountValue
  const discountInvalid = discountKind!=='none' &&
    (discountEstimate==null || discountEstimate<=0 || total-discountEstimate<50 || (discountKind==='percent' && discountValue>=10000))
  const policyReasons = data && !data.approvalReady ? offerApprovalReasons(data.approvalBlockers) : []
  const approvalReasons = [
    ...(!available ? ['Set service availability to Available.'] : []),
    ...(available && !selectedBase && !locked ? ['Select an active base service.'] : []),
    ...(!canPublish ? ['Your staff role needs screening review, case management and quotation permissions.'] : []),
    ...(locked ? ['The customer has accepted this offer and its price is locked.'] : []),
    ...(available && !locked && needsReason && !overrideReason.trim() ? ['Enter the reason for the base service selection.'] : []),
    ...(available && selectedBase && !locked && discountInvalid ? ['Enter a valid positive discount that leaves at least $0.50.'] : []),
    ...(available && !locked && discountKind!=='none' && !discountReason.trim() ? ['Enter the discount reason.'] : []),
  ]
  const canApprove = !closed && !linked && !query.busy && !query.error && approvalReasons.length===0
  const inviteTo = (caseId: string) => '/admin/customers/'+screening.customer.id+'?inviteCase='+caseId+'#customer-portal'

  return <Panel title="Express service approval">
    <LoadState busy={query.busy} error={query.error} retry={query.reload} />
    {row && data && <>
      <Facts items={[
        ['Workflow status',expressStages[row.stage]],['Service availability',expressStages[row.availability]],
        ['Customer invitation',invitationLabel(row.invitation)],['Monthly rental budget',dollars(row.budget_cents)],
        ['Original service fee',row.original_cents!==undefined ? dollars(row.original_cents) : null],
        ['Discount',row.discount_cents ? dollars(row.discount_cents) : null],['Final service fee',row.total_cents===null ? null : dollars(row.total_cents)],
        ['Verified amount paid',row.invoice_id ? dollars(row.verified_cents) : null],['Offer expires',row.expires_at ? dateTime(row.expires_at) : null],
      ]} />
      {notice && <p className="my-3 text-sm" role="status">{notice}</p>}
      {!!policyReasons.length && <div className="my-3 rounded-panel bg-cream p-3 text-sm">
        <p className="font-semibold text-navy">Payment activation is paused. Screening approval and quotation publication are available.</p>
        <ul className="list-disc space-y-1 pl-5">{policyReasons.map(reason => <li key={reason}>{reason}</li>)}</ul>
        <div className="mt-2 flex flex-wrap items-center gap-3">
          {canManagePolicy ? <RecordLink to={serviceOfferSettingsPath}>Open service offer settings</RecordLink> :
            <span>Ask a Super Administrator to review Settings → Service offer approval.</span>}
          <Button variant="text" onClick={query.reload}>Refresh payment readiness</Button>
        </div>
      </div>}
      {linked && <p className="my-3 text-sm">This case has a property-linked quotation. <RecordLink to="/admin/quotes">Open quotations</RecordLink></p>}
      {!closed && !linked && <Button className="mt-3" variant="navy" onClick={() => {
        const existing = data.services.find(service => service.id===row.services.find(item=>item.kind==='base')?.id)
        setSelection([existing?.id ?? recommended?.id ?? '', ...row.services.filter(service=>service.kind==='addon')
          .map(service=>service.id).filter(id=>data.services.some(service=>service.id===id))])
        setDiscountKind(row.discount_kind??'none')
        setDiscountInput(row.discount_value ? (row.discount_value/100).toFixed(2) : '')
        setOverrideReason(row.service_override_reason??'')
        setDiscountReason(row.discount_reason??'')
        setDecision(row.availability==='available'||row.availability==='unavailable' ? row.availability : 'pending_review')
        setDialog(true)
      }}>{revising ? 'Review quotation' : 'Review service availability'}</Button>}
      {row.case_id && ['draft','quotation_published'].includes(row.quote_status??'') && <div className="mt-3">
        <RecordLink to={'/admin/quotes?case='+row.case_id}>Open quotation</RecordLink>
      </div>}
      {canInvite && row.case_id && row.quote_id && (['draft','quotation_published'].includes(row.quote_status??'') || row.payment_open) && row.invitation!=='activated' &&
        <div className="mt-3"><RecordLink to={inviteTo(row.case_id)}>Review customer invitation</RecordLink></div>}
      {row.invoice_id && <div className="mt-3"><RecordLink to="/admin/invoices">Open invoices</RecordLink></div>}
    </>}
    {dialog && data && row && <CommandDialog id={screening.id} title="Review housing assistance service" action={decision}
      submitActions={[
        {value:'save',label:'Save Decision',skipValidation:true},
        {value:'payment',label:'Approve & Proceed to Payment',disabled:!canApprove},
        ...(canInvite ? [{value:'invite',label:'Approve & Invite Customer',disabled:!canApprove}] : []),
      ]}
      format={form => {
        const operation = formText(form,'operation') as ApprovalAction || 'save'
        if (operation==='save') return {operation,availability:decision}
        if (!canApprove) throw new AdminDataError(approvalReasons[0] ?? 'This case is unavailable for approval.')
        return {operation,availability:decision,services:selection.filter(Boolean),overrideReason:needsReason?formText(form,'overrideReason'):'',
          discountKind,discountValue,discountReason:discountKind!=='none'?formText(form,'discountReason'):''}
      }}
      run={async (_action,_id,payload,request) => {
        if (!supabase) throw new AdminDataError('Express service approval is unavailable.')
        const fields=payload as ApprovalFields
        const {error,data:result}=await supabase.rpc('express_prepare_catalog',{
          p_screening:screening.id,p_version:row.screening_version??screening.version,p_request:request,
          p_availability:fields.availability,p_prepare:fields.operation!=='save',p_services:fields.services,
          p_override_reason:fields.overrideReason||undefined,
          p_discount_kind:fields.discountKind,p_discount_value:fields.discountValue,p_discount_reason:fields.discountReason||undefined,
          p_revision:revising?row.quote_id??undefined:undefined,p_revision_version:revising?row.quote_version??undefined:undefined,
        })
        if (error) {
          if (error.code==='40001') { query.reload(); refresh(); throw new AdminDataError('The screening or offer changed. Reopen the review with the latest details.') }
          if (error.code==='23505') { query.reload(); throw new AdminDataError('This case has an accepted invoice or a property-linked quotation. Review it from Quotations.') }
          if (error.code==='42501') throw new AdminDataError('Your current staff session cannot perform this action.',true)
          if (error.code==='22023') throw new AdminDataError(error.message)
          throw new AdminDataError('Unable to prepare this quotation. Check the current case status and active services.')
        }
        requestedAction.current=fields.operation
        return {id:(result as {caseId?: string})?.caseId}
      }}
      onClose={() => setDialog(false)}
      onDone={caseId => {
        setDialog(false); query.reload(); refresh()
        if (requestedAction.current==='invite' && caseId) navigate(inviteTo(caseId))
        else if (requestedAction.current==='payment' && caseId) navigate('/admin/quotes?case='+caseId,{state:{expressPrepared:true}})
        else navigate(location.pathname+location.search+location.hash,{replace:true,state:{
          expressScreening:screening.id,
          expressNotice:'Service availability updated.',
        }})
      }}>
      <Field label="Service availability"><select className="admin-input" value={decision} onChange={event => setDecision(event.target.value as Decision)}>
        <option value="pending_review">Pending</option><option value="available">Available</option><option value="unavailable">Unavailable</option>
      </select></Field>
      <Facts items={[
        ['Screening housing type',housingTypeLabels[row.housing_type??'']??'Needs confirmation'],
        ['Bedrooms',row.bedrooms],['Monthly rental budget',dollars(row.budget_cents)],
        ['Preferred area',row.city_or_area],['Desired move-in date',row.desired_move_on],
      ]}/>
      {revising && <p className="text-sm text-muted">{available?'Preparing a revision leaves any current payable offer in place until the revision is published.':'Changing availability pauses payment and withdraws any current payable offer.'}</p>}
      {available && locked && <p className="text-sm text-muted">Pricing is locked on the accepted invoice.</p>}
      {available && !locked && <>
        <Field label="Base service"><select className="admin-input" name="base" required value={selection[0]??''}
          onChange={event => setSelection([event.target.value,...selectedAddons])}>
          <option value="">Select one service</option>{data.services.filter(s=>s.kind==='base').map(s=>
            <option key={s.id} value={s.id}>{s.label} · {dollars(s.cents)}</option>)}
        </select></Field>
        {needsReason && <Field label={recommended?'Service override reason':'Reason for service selection'}>
          <input className="admin-input" name="overrideReason" value={overrideReason} onChange={event => setOverrideReason(event.target.value)} maxLength={300} required />
        </Field>}
        <fieldset className="grid gap-2"><legend className="field-label">Agreed additional services</legend>
          {data.services.filter(s=>s.kind==='addon').map(s=><label key={s.id} className="flex items-start gap-3 text-sm">
            <input className="mt-0.5 size-4 shrink-0 accent-navy" value={s.id} type="checkbox" checked={selectedAddons.includes(s.id)}
              disabled={selectedAddons.length>=2 && !selectedAddons.includes(s.id)}
              onChange={event => setSelection(current => event.target.checked ? [...current,s.id] : current.filter(id=>id!==s.id))} />
            {s.label} · {dollars(s.cents)}</label>)}
        </fieldset>
        <Field label="Discount"><select className="admin-input" value={discountKind} onChange={event => {setDiscountKind(event.target.value as DiscountKind);setDiscountInput('')}}>
          <option value="none">No discount</option><option value="fixed">Fixed amount in USD</option><option value="percent">Percentage</option>
        </select></Field>
        {discountKind!=='none' && <div className="grid gap-3 sm:grid-cols-2">
          <Field label={discountKind==='fixed'?'Discount amount in USD':'Discount percentage'}><input className="admin-input" value={discountInput}
            onChange={event=>setDiscountInput(event.target.value)} inputMode="decimal" maxLength={12} required /></Field>
          <Field label="Discount reason"><input className="admin-input" name="discountReason" value={discountReason} onChange={event => setDiscountReason(event.target.value)} maxLength={300} required /></Field>
        </div>}
        <Facts items={[
          ['Original service fee',selectedBase ? dollars(total) : null],
          ['Discount',discountEstimate==null?null:dollars(discountEstimate)],
          ['Final quoted amount',selectedBase && discountEstimate!=null?dollars(Math.max(0,total-discountEstimate)):null],
        ]}/>
        <p className="text-sm text-muted">The service fee covers housing assistance. Rent and rental decisions are handled separately.</p>
      </>}
      {(approvalReasons.length>0 || policyReasons.length>0) && <div role="status" className="rounded-panel bg-cream p-3 text-sm">
        {approvalReasons.length>0 && <>
          <p className="font-semibold text-navy">Before you can approve the screening</p>
          <ul className="mt-1 list-disc space-y-1 pl-5">{approvalReasons.map(reason => <li key={reason}>{reason}</li>)}</ul>
        </>}
        {policyReasons.length>0 && <div className="mt-2">
          <p className="font-semibold text-navy">Payment activation is paused. Both approval actions can still prepare a draft.</p>
          <ul className="mt-1 list-disc space-y-1 pl-5">{policyReasons.map(reason => <li key={reason}>{reason}</li>)}</ul>
          <div className="mt-2 flex flex-wrap items-center gap-3">
            {canManagePolicy ? <RecordLink to={serviceOfferSettingsPath}>Open payment configuration</RecordLink> :
              <span>Ask a Super Administrator to review Settings → Service offer approval.</span>}
            <Button variant="text" onClick={query.reload}>Refresh payment readiness</Button>
          </div>
        </div>}
      </div>}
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

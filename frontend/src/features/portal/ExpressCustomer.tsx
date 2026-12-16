import { Link } from 'react-router-dom'
import { expressStages, paymentStates } from '../../lib/express-housing'
import type { ExpressPrice, ExpressProgress } from '../../lib/express-housing'
import { serviceDocumentsEnabled } from '../../lib/supabase'
import { useAdminQuery } from '../admin/admin-data'
import { dateTime, dollars, statusLabel } from '../admin/admin-format'
import { Facts, LoadState, PageHeading, Panel, RecordLink } from '../admin/AdminUi'
import { ServiceDocumentButton } from './ServiceDocumentButton'

type CustomerSummary = Omit<ExpressProgress,'invitation'> & ExpressPrice & {
  services: {label:string; kind:string; cents:number}[]
  receipts: {id:string; cents:number; received:string; source?:string}[]
}

export function ExpressCustomer() {
  const query = useAdminQuery<CustomerSummary|null,'express_customer_summary'>('express_customer_summary',{})
  const item = query.data
  const balance = item?.total_cents==null ? null : Math.max(0,item.total_cents-item.verified_cents)
  const draft = item?.stage==='prepared'
  const publishedQuote = item?.stage==='quotation_published'
  const quotationOnly = draft || publishedQuote
  const payment = !quotationOnly && item?.payment_open && item.availability==='available' && balance!==null && balance>0 &&
    (item.invoice_id ? `/portal/invoices/${item.invoice_id}` : item.quote_id ? `/portal/quotes/${item.quote_id}` : null)
  const paymentState = item?.payment_status ?? (item && ['approved','awaiting_payment'].includes(item.stage) ? 'unpaid' : item?.stage ?? 'pending')
  return <><PageHeading title="My housing assistance" />
    <LoadState busy={query.busy} error={query.permissionDenied ? 'Contact the housing team to check your invitation and portal access.' : query.error} retry={query.reload} />
    {item===null && <Panel><p>No screening requests are available for your account.</p></Panel>}
    {item && <div className="grid gap-4">
      <Panel title="Your request">
        <Facts items={[
          ['Screening', item.reference],['Screening status',item.screening_status==='submitted'?'Pending review':statusLabel(item.screening_status)],
          ['Service availability',expressStages[item.availability]],['Service status',expressStages[item.stage]],
          ['Payment status',paymentStates[paymentState]??paymentStates.pending],
        ]} />
        <p className="mt-3 text-sm text-muted">Service availability refers to housing assistance. The landlord makes the final rental decision.</p>
      </Panel>
      {item.quote_id && <Panel title="Approved service and payment">
        <Facts items={[
          ['Approved housing type',item.approved_housing_type??item.services.find(service=>service.kind==='base')?.label],
          ...item.services.filter(service=>service.kind==='addon').map(service => ['Additional service',`${service.label} · ${dollars(service.cents)}`] as [string,string]),
          ['Original service fee',item.original_cents==null?(item.total_cents==null?null:dollars(item.total_cents)):dollars(item.original_cents)],
          ['Discount',dollars(item.discount_cents??0)],[quotationOnly?'Final quoted amount':'Total payable',item.total_cents===null?null:dollars(item.total_cents)],
          ['Amount paid',quotationOnly?null:dollars(item.verified_cents)],['Outstanding balance',quotationOnly||balance===null?null:dollars(balance)],
          ['Offer expiration',item.expires_at?dateTime(item.expires_at):null],
        ]} />
        {draft && <p className="mt-3 text-sm">Your service quotation is ready for review. Payment is not yet available.</p>}
        {publishedQuote && <div className="mt-3"><RecordLink to={'/portal/quotes/'+item.quote_id}>View published quotation</RecordLink></div>}
        {item.checkout_state==='expired' && item.payment_open && <p className="mt-3 text-sm">The previous checkout expired. Your offer and payment balance are unchanged.</p>}
        {payment && <Link className="mt-4 inline-flex min-h-11 items-center rounded-panel bg-navy px-4 py-2 font-semibold text-white" to={payment}>Pay Now</Link>}
        {!payment && item.invoice_id && <div className="mt-3"><RecordLink to={'/portal/invoices/'+item.invoice_id}>View invoice</RecordLink></div>}
        {payment && !item.invoice_id && <p className="mt-2 text-sm text-muted">Review and accept the service terms before paying.</p>}
        <p className="mt-3 text-sm text-muted">Payment covers housing assistance services only. Rent, property deposits and reservations are separate, and rental approval is at the landlord’s discretion.</p>
      </Panel>}
      {!!item.receipts.length && <Panel title="Verified payment receipts"><ul className="divide-y divide-line">
        {item.receipts.map(receipt => <li key={receipt.id} className="flex flex-wrap items-center justify-between gap-2 py-2 text-sm">
          <span>{dollars(receipt.cents)} · {dateTime(receipt.received)}</span>
          {(serviceDocumentsEnabled || receipt.source==='manual') && item.invoice_id && <ServiceDocumentButton invoice={item.invoice_id} payment={receipt.id} />}
        </li>)}
      </ul></Panel>}
      <div className="flex flex-wrap gap-4"><RecordLink to="/portal/activity">Screening history and notifications</RecordLink>
        {item.case_id && <RecordLink to={'/portal/cases/'+item.case_id}>Housing case details</RecordLink>}</div>
    </div>}
  </>
}

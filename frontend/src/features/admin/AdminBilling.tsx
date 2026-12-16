import { useState } from 'react'
import type { ReactNode } from 'react'
import { useLocation, useSearchParams } from 'react-router-dom'
import { Button } from '../../components/ui/Button'
import type { Json } from '../../types/database.types'
import { createOfferToken } from '../../lib/service-offer-link'
import { offerApprovalReasons, serviceOfferSettingsPath } from '../../lib/express-housing'
import { offerInvitationsEnabled, serviceDocumentsEnabled, stripeAdjustmentsEnabled, supabase } from '../../lib/supabase'
import { StripeFinanceQueue } from './StripeFinanceQueue'
import { ManualPaymentEvidence } from './ManualPaymentEvidence'
import { ServiceDocumentButton } from '../portal/ServiceDocumentButton'
import { useAdminAuth } from './admin-auth-context'
import { AdminDataError, approveServiceOffer, runReleaseCommand, useAdminQuery, useReleasePage, uuidPattern } from './admin-data'
import type { Page } from './admin-data'
import { dateTime, dollars, formText, usdCents } from './admin-format'
import { Field, ReleasePager } from './AdminReleaseUi'
import { Badge, CommandDialog, DataTable, LoadState, PageHeading, Panel, RecordLink } from './AdminUi'

type Quote = { id: string; case_id: string; case_reference: string; opportunity: string; status: string; version: number; total_cents: number; expires_at: string | null; eligible: boolean
  offer_kind?: 'catalog' | 'property_linked'; publication_eligible: boolean; approval_blockers?: string[] }
type Invoice = { id: string; case_id: string; invoice_number: string; status: string; total_cents: number; verified_cents: number; issued_at: string; manual_method: string | null }
type Payment = { id: string; invoice_id: string; invoice_number: string; evidence_ref: string; amount_cents: number; received_at: string; status: string; recorded_by_you: boolean; source?: string }
type Service = { id: string; code: string; label: string; kind: string; unit_cents: number; active: boolean; updated_at: string }
type Edit = { title: string; action: string; id: string | null; content: ReactNode; payload: (form: FormData) => Json; run?: typeof runReleaseCommand }

function QuoteServices({ services }: { services: Service[] }) {
  const [base, setBase] = useState('')
  const [addOns, setAddOns] = useState<string[]>([])
  const total = services.filter(item => item.id === base || addOns.includes(item.id))
    .reduce((cents, item) => cents + item.unit_cents, 0)

  return <>
    <Field label="Base service">
      <select name="base" className="admin-input" value={base} onChange={event => setBase(event.target.value)} required>
        <option value="">Select one service</option>
        {services.filter(item => item.kind === 'base').map(item =>
          <option key={item.id} value={item.id}>{item.label} · {dollars(item.unit_cents)}</option>)}
      </select>
    </Field>
    <fieldset>
      <legend className="mb-2 text-sm font-semibold text-navy">Agreed optional services</legend>
      {services.filter(item => item.kind === 'addon').map(item => <label key={item.id} className="flex gap-2 py-1 text-sm">
        <input name="addon" type="checkbox" value={item.id} checked={addOns.includes(item.id)}
          onChange={event => {
            const checked = event.target.checked
            setAddOns(current => checked ? [...current, item.id] : current.filter(id => id !== item.id))
          }} />
        {item.label} · {dollars(item.unit_cents)}
      </label>)}
    </fieldset>
    <output className="text-sm font-semibold text-navy">{base ? 'Estimated service total ' + dollars(total) : 'Select a base service to estimate the total.'}</output>
    <p className="text-sm text-muted">The server confirms current prices and approved terms when the quotation is published. These charges cover housing assistance services.</p>
  </>
}

export function BillingPage({ kind }: { kind: 'quotes' | 'invoices' | 'payments' | 'catalog' }) {
  const { access } = useAdminAuth()
  const location = useLocation()
  const [params] = useSearchParams()
  const linkedCase = params.get('case') ?? ''
  const linkedMatch = params.get('match') ?? ''
  const linkedInvoice = params.get('invoice') ?? ''
  const selectedMatch = uuidPattern.test(linkedCase) && uuidPattern.test(linkedMatch)
  const page = useReleasePage()
  const [edit, setEdit] = useState<Edit | null>(null)
  const [offerLink, setOfferLink] = useState('')
  const [publishedQuote, setPublishedQuote] = useState<string | null>(null)
  const id = kind === 'payments' ? linkedInvoice : linkedCase
  const query = useAdminQuery<Page<Quote | Invoice | Payment | Service>, 'billing_list'>('billing_list', {
    p_kind: kind, p_id: uuidPattern.test(id) ? id : undefined, p_after: page.after,
  })
  const catalog = useAdminQuery<Page<Service>, 'billing_list'>('billing_list', { p_kind: 'catalog', p_limit: 50 }, kind === 'quotes' && selectedMatch)
  const canRecord = access?.permissions.includes('payments.record')
  const canReview = access?.permissions.includes('payments.verify')
  const canConfigurePayment = access?.permissions.includes('staff.manage') && access.permissions.includes('settings.manage')
  const rows = query.data?.items ?? []
  const title = { quotes: 'Quotations', invoices: 'Invoices', payments: 'Payments', catalog: 'Service catalog' }[kind]
  function draft() {
    const services = catalog.data?.items.filter((item) => item.active) ?? []
    setEdit({ title: 'Create draft quotation', action: 'quote.draft', id: null,
      payload: (f) => ({ caseId: linkedCase, matchId: linkedMatch, serviceIds: [formText(f, 'base'), ...f.getAll('addon').map(String)] }),
      content: <QuoteServices services={services} />,
    })
  }
  function publish(row: Quote) {
    setPublishedQuote(null)
    setEdit({
      title: 'Publish Quotation', action: 'quotation.publish', id: row.id, payload: () => ({}),
      run: async (_action, _id, _payload, key) => {
        if (!supabase) throw new AdminDataError('Quotation publication is unavailable.')
        const {error}=await supabase.rpc('publish_quotation',{p_quote:row.id,p_version:row.version,p_request:key})
        if (error?.code==='40001') throw new AdminDataError('This quotation changed. Close the form and refresh before publishing.')
        if (error?.code==='42501') throw new AdminDataError('Quotation permission and staff MFA are required.',true)
        if (error) throw new AdminDataError('Publication requires a valid draft on an open customer case.')
        return {id:row.id}
      },
      content: <p className="text-sm">Publish case {row.case_reference} to the customer portal using its saved pricing. Payment stays unavailable until it is activated separately.</p>,
    })
  }
  function approve(row: Quote) {
    const token = createOfferToken()
    const catalogOffer = row.offer_kind === 'catalog'
    setOfferLink('')
    setEdit({
      title: 'Activate payments', action: 'offer.approve', id: row.id,
      payload: form => ({ invite: form.has('invite') }),
      run: (_action, _id, payload, key) => approveServiceOffer(row.id, row.version, token, key,
        Boolean(payload && typeof payload === 'object' && !Array.isArray(payload) && payload.invite === true)),
      content: <>
        <p className="text-sm">Case {row.case_reference} · {row.opportunity}</p>
        <p className="text-sm">Apply the approved billing terms to the published amount. The customer must accept the terms before paying.</p>
        <label className="flex gap-2 text-sm"><input type="checkbox" required />{catalogOffer
          ? 'I confirm the customer and agreed service charges for payment activation.'
          : 'I confirmed the customer, opportunity and agreed service charges.'}</label>
        {!catalogOffer && offerInvitationsEnabled && access?.permissions.includes('customers.invite') && <label className="flex gap-2 text-sm">
          <input name="invite" type="checkbox" />I verified the customer’s identity and saved email through an established channel. Queue an invitation if the account still needs activation.
        </label>}
      </>,
    })
  }
  function record(invoice: Invoice) {
    setEdit({ title: 'Record manual payment', action: 'payment.record', id: invoice.id,
      payload: (f) => ({ amountCents: usdCents(formText(f, 'amount')), evidenceRef: formText(f, 'reference'), receivedAt: new Date(formText(f, 'date')).toISOString() }),
      content: <>
        <p className="text-sm text-muted">Invoice {invoice.invoice_number} · Remaining {dollars(invoice.total_cents - invoice.verified_cents)}</p>
        <Field label="Payment amount in USD"><input name="amount" type="number" step=".01" min=".01" max={(invoice.total_cents - invoice.verified_cents) / 100} className="admin-input" required /></Field>
        <Field label="Receipt reference"><input name="reference" className="admin-input" pattern="[A-Za-z0-9._\-]{3,100}" required /></Field>
        <Field label="Received at"><input name="date" type="datetime-local" step="1" className="admin-input" required /></Field>
      </>,
    })
  }
  function review(row: Payment, decision: string) {
    setEdit({ title: { verified: 'Verify payment', rejected: 'Reject payment', reversed: 'Reverse payment' }[decision] ?? 'Review payment',
      action: 'payment.review', id: row.id, payload: (f) => ({ decision, expectedStatus: row.status, reason: formText(f, 'reason') }),
      content: <>
        {row.status==='pending' && row.source==='manual' && <ManualPaymentEvidence payment={row.id} />}
        <Field label="Review reason"><textarea name="reason" className="admin-input" maxLength={300} required /></Field>
      </>,
    })
  }
  return <>
    <PageHeading title={title}>
      {kind === 'quotes' && selectedMatch && <Button variant="navy" disabled={!catalog.data?.items.length} onClick={draft}>Create draft</Button>}
    </PageHeading>
    {kind === 'payments' && canReview && stripeAdjustmentsEnabled && <div className="mb-4"><StripeFinanceQueue /></div>}
    {offerLink && <div className="mb-4"><Panel title="Customer offer link">
      <p className="mb-3 text-sm">Copy the link and share it through the approved customer channel. The customer must sign in with their verified account.</p>
      <input aria-label="Customer offer link" className="admin-input w-full" value={offerLink} readOnly onFocus={event => event.currentTarget.select()} />
    </Panel></div>}
    {kind === 'quotes' && publishedQuote && <p role="status" className="mb-4 rounded-panel bg-cream p-3 text-sm">
      Quotation published to the customer portal. You can activate payment separately.
    </p>}
    {kind === 'quotes' && !publishedQuote && location.state?.expressPrepared && <p role="status" className="mb-4 rounded-panel bg-cream p-3 text-sm">Screening approved and non-payable quotation prepared. Publish it here for the customer to review.</p>}
    {kind === 'quotes' && !uuidPattern.test(linkedCase) && <p className="mb-4 text-sm">Prepare catalog quotations from Express. For property-linked quotations, start from <RecordLink to="/admin/matches">a verified housing match</RecordLink>.</p>}
    <LoadState busy={query.busy} error={query.error} retry={query.reload} />
    {query.data && <Panel>
      {kind === 'quotes' && <DataTable items={rows as Quote[]} identify={(row) => row.id} empty="No quotations found." columns={[
        { label: 'Case', cell: (row) => <RecordLink to={'/admin/cases/' + row.case_id}>{row.case_reference}</RecordLink> },
        { label: 'Opportunity', cell: (row) => row.opportunity },
        { label: 'Status', cell: (row) => row.status==='published' ? <span className="text-sm font-semibold text-navy">Payments active</span> : <Badge status={row.status} /> },
        { label: 'Total', cell: (row) => row.status === 'draft' && row.offer_kind!=='catalog' ? 'Set on publication' : dollars(row.total_cents) },
        { label: 'Expires', cell: (row) => row.expires_at ? dateTime(row.expires_at) : '—' },
        { label: 'Actions', cell: (row) => {
          if (row.status === 'draft') {
            return <div className="grid gap-2 text-sm">
              {!row.publication_eligible && <p>Publication needs an open customer case, an eligible service and a valid draft.</p>}
              <Button variant="text" disabled={!row.publication_eligible} onClick={() => publish(row)}>Publish Quotation</Button>
            </div>
          }
          if (row.status === 'quotation_published') {
            const blocked = !row.eligible || (row.approval_blockers?.length??0)>0
            return <div className="grid gap-2 text-sm">
              {blocked && <div>
                <p className="font-semibold">Payment activation is pending</p>
                {!row.eligible && <p>The case or service is currently ineligible for payment activation.</p>}
                {Boolean(row.approval_blockers?.length) && <>
                  <ul className="list-disc pl-4">{offerApprovalReasons(row.approval_blockers).map(reason => <li key={reason}>{reason}</li>)}</ul>
                  {canConfigurePayment ? <RecordLink to={serviceOfferSettingsPath}>Open payment configuration</RecordLink> :
                    <p>Ask a Super Administrator to review the payment configuration.</p>}
                </>}
                <Button variant="text" onClick={query.reload}>Refresh payment readiness</Button>
              </div>}
              <Button variant="text" disabled={blocked} onClick={() => approve(row)}>Activate payments</Button>
              <Button variant="text" onClick={() => setEdit({
                title:'Withdraw quotation',action:'quote.supersede',id:row.id,payload:()=>({expectedVersion:row.version}),
                content:<p className="text-sm">Withdraw this published quotation from the customer’s active service view.</p>,
              })}>Withdraw quotation</Button>
            </div>
          }
          return row.status === 'published' && <Button variant="text" onClick={() => setEdit({
            title:'Supersede quotation',action:'quote.supersede',id:row.id,payload:()=>({expectedVersion:row.version}),
            content:<p className="text-sm">Withdraw this offer from customer acceptance.</p>,
          })}>Supersede</Button>
        } },
      ]} />}
      {kind === 'invoices' && <DataTable items={rows as Invoice[]} identify={(row) => row.id} empty="No invoices found." columns={[
        { label: 'Invoice', cell: (row) => row.invoice_number }, { label: 'Issued', cell: (row) => dateTime(row.issued_at) },
        { label: 'Status', cell: (row) => <Badge status={row.status} /> }, { label: 'Total', cell: (row) => dollars(row.total_cents) },
        { label: 'Verified payments', cell: (row) => dollars(row.verified_cents) },
        { label: 'Actions', cell: (row) => <div className="flex flex-wrap gap-2">
          {(canRecord || canReview) && <RecordLink to={'/admin/payments?invoice=' + row.id}>Payments</RecordLink>}
          {serviceDocumentsEnabled && row.verified_cents > 0 && <ServiceDocumentButton invoice={row.id} />}
          {canRecord && row.manual_method && row.verified_cents < row.total_cents && <Button variant="text" onClick={() => record(row)}>Record payment</Button>}
        </div> },
      ]} />}
      {kind === 'payments' && <DataTable items={rows as Payment[]} identify={(row) => row.id} empty="No payments found." columns={[
        { label: 'Invoice', cell: (row) => row.invoice_number }, { label: 'Receipt', cell: (row) => row.evidence_ref },
        { label: 'Amount', cell: (row) => dollars(row.amount_cents) }, { label: 'Received', cell: (row) => dateTime(row.received_at) },
        { label: 'Status', cell: (row) => <Badge status={row.status} /> },
        { label: 'Actions', cell: (row) => canReview && <div className="flex flex-wrap gap-2">
          {!row.recorded_by_you && row.status === 'pending' && <><Button variant="text" onClick={() => review(row, 'verified')}>Verify</Button>
            <Button variant="text" onClick={() => review(row, 'rejected')}>Reject</Button></>}
          {!row.recorded_by_you && row.status === 'verified' && <Button variant="text" onClick={() => review(row, 'reversed')}>Reverse</Button>}
          {(serviceDocumentsEnabled || row.source==='manual') && row.status === 'verified' && <ServiceDocumentButton invoice={row.invoice_id} payment={row.id} />}
        </div> },
      ]} />}
      {kind === 'catalog' && <DataTable items={rows as Service[]} identify={(row) => row.id} empty="No services found." columns={[
        { label: 'Service', cell: (row) => row.label }, { label: 'Fee', cell: (row) => dollars(row.unit_cents) },
        { label: 'Status', cell: (row) => <Badge status={row.active ? 'active' : 'inactive'} /> },
        { label: 'Actions', cell: (row) => <Button variant="text" onClick={() => setEdit({ title: 'Edit service fee', action: 'catalog.update', id: row.id,
          payload: (f) => ({ unitCents: usdCents(formText(f, 'rate')), active: f.has('active'), expectedUpdatedAt: row.updated_at }),
          content: <>
            <p className="text-sm">{row.label}</p><Field label="Fee in USD"><input name="rate" type="number" className="admin-input" min=".01" max="1000000" step=".01" defaultValue={row.unit_cents / 100} required /></Field>
            <label className="flex gap-2 text-sm"><input name="active" type="checkbox" defaultChecked={row.active} />Available for future quotations</label>
          </>,
        })}>Edit</Button> },
      ]} />}
      <ReleasePager page={page} cursor={query.data.nextCursor} />
    </Panel>}
    {edit && <CommandDialog {...edit} run={edit.run ?? runReleaseCommand} format={edit.payload} onClose={() => setEdit(null)}
      submitLabel={['offer.approve','quotation.publish'].includes(edit.action) ? edit.title : undefined}
      onDone={result => {
        if (edit.action === 'offer.approve' && result) setOfferLink(new URL('/portal/offer#' + result, window.location.origin).href)
        if (edit.action === 'quotation.publish' && result) setPublishedQuote(result)
        setEdit(null); page.reset(); query.reload()
      }}>{edit.content}</CommandDialog>}
  </>
}

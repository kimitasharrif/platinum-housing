import { useEffect, useRef, useState } from 'react'
import { useLocation } from 'react-router-dom'
import { Button } from '../../components/ui/Button'
import { offerApprovalReasons } from '../../lib/express-housing'
import { manualPaymentMethodLabel, manualPaymentMethods } from '../../lib/manual-payments'
import { supabase } from '../../lib/supabase'
import type { Json } from '../../types/database.types'
import { AdminDataError, useAdminQuery } from './admin-data'
import { formText, dollars } from './admin-format'
import { Field } from './AdminReleaseUi'
import { CommandDialog, Facts, LoadState, Panel } from './AdminUi'

type BillingPolicy = {
  termsVersion: string
  termsText: string
  refundTerms?: string
  manualMethod: string | null
  paymentInstructions: string | null
}

type OfferSettings = {
  revision: string
  enabled: boolean
  validityHours: number
  depositKind: 'none' | 'fixed' | 'percentage'
  depositValue: number
  termsVersion: string | null
  billing: BillingPolicy | null
  blockers: string[]
  liveCheckoutEnabled: boolean
  onlineOnlySupported?: boolean
}
const noManualMethod = 'none'

export function OfferApprovalSettings() {
  const query = useAdminQuery<OfferSettings,'service_offer_settings'>('service_offer_settings',{})
  const [editing,setEditing] = useState<OfferSettings|null>(null)
  const [manualMethod,setManualMethod] = useState('')
  const [feedback,setFeedback] = useState('')
  const section = useRef<HTMLElement>(null)
  const {hash} = useLocation()
  useEffect(() => {
    if (hash==='#service-offer-policy') section.current?.scrollIntoView({block:'start'})
  }, [hash])
  const policy = query.data
  const billing = editing?.billing
  const deposit = policy?.depositKind==='fixed' ? dollars(policy.depositValue) :
    policy?.depositKind==='percentage' ? (policy.depositValue/100)+'%' : 'Full payment'

  return <section id="service-offer-policy" ref={section} className="mt-6 scroll-mt-6" aria-label="Service offer approval">
    <Panel title="Service offer approval">
      <LoadState busy={query.busy} error={query.error} retry={query.reload} />
      {feedback && <p className="mb-3 text-sm" role="status">{feedback}</p>}
      {policy && <>
        <Facts items={[
          ['Catalog approval',policy.blockers.length ? 'Paused' : 'Ready'],
          ['Service offer switch',policy.enabled?'Enabled':'Off'],
          ['Approved billing terms version',policy.billing?.termsVersion??'Awaiting approval'],
          ['Authorized manual payment method',policy.billing?.manualMethod?manualPaymentMethodLabel(policy.billing.manualMethod):'None'],
          ['Offer validity',policy.validityHours+' hours'],['Payment policy',deposit],
          ['Live Stripe checkout switch',policy.liveCheckoutEnabled?'On':'Off'],
        ]} />
        {policy.blockers.length>0 && <ul className="my-3 list-disc space-y-1 pl-5 text-sm">
          {offerApprovalReasons(policy.blockers).map(reason => <li key={reason}>{reason}</li>)}
        </ul>}
        <p className="mt-3 text-sm text-muted">Payment activation requires approved terms and an available payment method. Stripe Checkout is configured separately.</p>
        <Button variant="navy" className="mt-3" onClick={() => {setFeedback('');setManualMethod(policy.billing ? policy.billing.manualMethod??noManualMethod : '');setEditing(policy)}}>Review terms and enable offers</Button>
      </>}
    </Panel>
    {editing && <CommandDialog id={null} title="Review billing and refund policy" action="approve-service-offer-policy" submitLabel="Approve and save policy"
      onClose={() => setEditing(null)}
      onDone={() => {setEditing(null);setFeedback('Billing and refund policy approved. The service offer switch was saved.');query.reload()}}
      format={form => ({
        policy:{ termsVersion:formText(form,'termsVersion'), termsText:formText(form,'termsText'),
          refundTerms:formText(form,'refundTerms'), manualMethod:manualMethod===noManualMethod?null:manualMethod,
          paymentInstructions:manualMethod===noManualMethod?null:formText(form,'paymentInstructions') },
        enabled:form.has('enabled'), confirmed:form.has('confirmed'),
      })}
      run={async (_action,_id,payload,request) => {
        if (!supabase) throw new AdminDataError('Service offer settings are unavailable.')
        const values=payload as {policy:Json;enabled:boolean;confirmed:boolean}
        const {error}=await supabase.rpc('approve_service_offer_settings',{
          p_policy:values.policy,p_enable:values.enabled,p_confirmed:values.confirmed,
          p_expected_revision:editing.revision,p_request:request,
        })
        if (error?.code==='42501') throw new AdminDataError('A Super Administrator session with MFA is required.',true)
        if (error?.code==='40001') {query.reload();throw new AdminDataError('The policy changed. Close the form and review the latest settings.') }
        if (error?.code==='23514') throw new AdminDataError('That version already has approved content. Use a new terms version for changes.')
        if (error?.code==='22023') throw new AdminDataError(error.message)
        if (error) throw new AdminDataError('Policy approval failed. Try again after reviewing the settings.')
        return {}
      }}>
      <p className="text-sm text-muted">Enter the business-approved text customers will review before accepting a quotation. Use a new version when you change the approved terms or payment instructions.</p>
      <Field label="Terms version"><input className="admin-input" name="termsVersion" defaultValue={billing?.termsVersion??''}
        required maxLength={64} pattern="[A-Za-z0-9._\-]{1,64}" /></Field>
      <Field label="Service terms"><textarea className="admin-input" name="termsText" rows={5} defaultValue={billing?.termsText??''} maxLength={12000} required /></Field>
      <Field label="Refund conditions"><textarea className="admin-input" name="refundTerms" rows={4} defaultValue={billing?.refundTerms??''} maxLength={12000} required /></Field>
      <Field label="Authorized manual payment method"><select className="admin-input" name="manualMethod" value={manualMethod}
        onChange={event=>setManualMethod(event.target.value)} required>
        <option value="">Select a payment method</option>
        {editing.onlineOnlySupported && <option value={noManualMethod}>Online payment only</option>}
        {Object.entries(manualPaymentMethods)
          .filter(([code]) => code!=='bank_transfer' || billing?.manualMethod==='bank_transfer')
          .filter(([code]) => code!=='manual_transfer' || billing?.manualMethod!=='bank_transfer')
          .map(([code,label]) => <option key={code} value={code}>{label}</option>)}
        {billing?.manualMethod && !Object.hasOwn(manualPaymentMethods,billing.manualMethod) &&
          <option value={billing.manualMethod}>{manualPaymentMethodLabel(billing.manualMethod)}</option>}
      </select></Field>
      {manualMethod!==noManualMethod && <Field label="Manual payment instructions"><textarea className="admin-input" name="paymentInstructions" rows={4}
        defaultValue={billing?.paymentInstructions??''} maxLength={2000} required /></Field>}
      <p className="text-sm text-muted">Finance verifies manual payments independently. Instructions must be suitable for customers to read and contain no login credentials or card details.</p>
      <label className="flex items-start gap-2 text-sm"><input type="checkbox" name="enabled" defaultChecked={editing.enabled} className="mt-1" />
        Enable payment activation using this version.</label>
      <label className="flex items-start gap-2 text-sm"><input type="checkbox" name="confirmed" required className="mt-1" />
        I approve these service terms, refund conditions and payment settings for customer offers.</label>
    </CommandDialog>}
  </section>
}

import { useRef, useState } from 'react'
import type { FormEvent } from 'react'
import { Button } from '../../components/ui/Button'
import { supabase } from '../../lib/supabase'
import { dollars, formText } from '../admin/admin-format'
import { Field } from '../admin/AdminReleaseUi'
import { parseMoney } from '../screening/screening.validation'

const imageTypes = ['image/png','image/jpeg']
const maxImageBytes = 2 * 1024 * 1024

function readProof(file: File) {
  return new Promise<string>((resolve,reject) => {
    const reader = new FileReader()
    reader.onerror = () => reject(new Error('Unable to read the payment screenshot.'))
    reader.onload = () => {
      const result = reader.result
      if (typeof result!=='string' || !result.includes(',')) reject(new Error('Unable to read the payment screenshot.'))
      else resolve(result.slice(result.indexOf(',')+1))
    }
    reader.readAsDataURL(file)
  })
}

export function ManualPaymentForm({ invoice, reportableCents, onSubmitted }: {
  invoice: string; reportableCents: number; onSubmitted: () => void
}) {
  const [error,setError] = useState('')
  const [busy,setBusy] = useState(false)
  const submitting = useRef(false)
  const previous = useRef<{signature:string; image:File|null; key:string}|null>(null)

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (submitting.current || !supabase) return
    const form = new FormData(event.currentTarget)
    const reference = formText(form,'reference')
    const amount = parseMoney(formText(form,'amount'))
    const paidAt = new Date(formText(form,'paidAt'))
    const note = formText(form,'note')
    const selection = form.get('proof')
    const image = selection instanceof File && selection.size>0 ? selection : null
    const invalid = !Number.isSafeInteger(amount) || amount<=0 || amount>reportableCents || Number.isNaN(paidAt.getTime())
    if (invalid) {setError('Check the payment amount and date. The amount must fit the balance available to report.');return}
    if (!image && !note) {setError('Add transaction details or attach a redacted payment screenshot.');return}
    if (note && note.length<10) {setError('Enter at least 10 characters of transaction details.');return}
    if (image && (!imageTypes.includes(image.type) || image.size>maxImageBytes)) {
      setError('Choose a PNG or JPEG screenshot up to 2 MB.');return
    }
    const signature = JSON.stringify([invoice,reference,amount,paidAt.toISOString(),note,image?.name,image?.size,image?.lastModified])
    const key = previous.current?.signature===signature && previous.current.image===image ? previous.current.key : crypto.randomUUID()
    previous.current = {signature,image,key}
    submitting.current = true
    setBusy(true)
    setError('')
    try {
      const attachment = image ? await readProof(image) : undefined
      const {error} = await supabase.rpc('submit_manual_payment',{
        p_invoice:invoice,p_request:key,p_reference:reference,p_amount_cents:amount,p_paid_at:paidAt.toISOString(),
        p_evidence_note:note || undefined,p_media_type:image?.type,p_attachment:attachment,
      })
      if (error?.code==='23505') {setError('This payment reference is already recorded. Check the payment history before trying again.');return}
      if (error?.code==='22023' || error?.code==='23514') {setError(error.message);return}
      if (error?.code==='42501' || error?.code==='P0002') {setError('This invoice is unavailable for payment reporting. Sign in again or contact the housing team.');return}
      if (error) throw new Error('Unable to submit payment evidence. Try again.')
      previous.current = null
      onSubmitted()
    } catch {
      setError('Unable to submit the payment evidence. Check your connection and try again.')
    } finally {
      submitting.current = false
      setBusy(false)
    }
  }

  if (reportableCents<=0) return <p className="text-sm">Pending reports cover the remaining balance. Check the payment history for review updates.</p>
  return <form onSubmit={submit} className="grid gap-3">
    <p className="text-sm">Report a payment after you send it. The balance changes after independent verification.</p>
    <div className="grid gap-3 sm:grid-cols-2">
      <Field label="Payment reference"><input name="reference" className="admin-input" required maxLength={100}
        pattern="[A-Za-z0-9._\-]{3,100}" /></Field>
      <Field label="Payment amount in USD"><input name="amount" type="number" className="admin-input" required
        min=".01" max={(reportableCents/100).toFixed(2)} step=".01" /></Field>
      <Field label="When you paid"><input name="paidAt" type="datetime-local" className="admin-input" required /></Field>
    </div>
    <p className="text-sm text-muted">Available to report {dollars(reportableCents)}</p>
    <Field label="Transaction details"><textarea name="note" className="admin-input" rows={3} maxLength={400} /></Field>
    <Field label="Payment screenshot"><input name="proof" type="file" className="admin-input" accept="image/png,image/jpeg" /></Field>
    <p className="text-sm text-muted">Add transfer details or attach a cropped PNG or JPEG up to 2 MB. Include the reference, date, and amount. Redact account numbers and unrelated transactions. Keep card data and login credentials private.</p>
    {error && <p role="alert" className="text-sm text-error">{error}</p>}
    <div><Button type="submit" variant="navy" disabled={busy}>{busy?'Submitting…':'Submit for verification'}</Button></div>
  </form>
}

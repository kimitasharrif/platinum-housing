import { useCallback, useEffect, useRef, useState } from 'react'
import type { FormEvent, ReactNode } from 'react'
import { CircleCheck, Info, X } from 'lucide-react'
import { Button } from '../../components/ui/Button'
import { housing } from '../../data/housing'
import type { HousingType } from '../../data/housing'
import { screeningConfig } from '../../lib/supabase'
import { ScreeningError, submitScreening } from './screening.submit'
import { Turnstile } from './Turnstile'
import { moveTimes, readScreening, stateLabels, todayUtc } from './screening.validation'
import type { ScreeningErrors } from './screening.validation'

type InputProps = { id: string; name: string; required: boolean; 'aria-invalid': boolean; 'aria-describedby'?: string }

function Field({ name, label, errors, optional = false, full = false, children }: {
  name: string; label: string; errors: ScreeningErrors; optional?: boolean; full?: boolean
  children: (props: InputProps) => ReactNode
}) {
  const id = 'inquiry-' + name
  const error = errors[name]
  return (
    <div className={full ? 'sm:col-span-2' : ''}>
      <label className="field-label" htmlFor={id}>{label}{optional && <span className="font-normal text-muted"> (optional)</span>}</label>
      {children({ id, name, required: !optional, 'aria-invalid': Boolean(error), 'aria-describedby': error ? id + '-error' : undefined })}
      {error && <p className="mt-1.5 text-xs font-medium text-error" id={id + '-error'}>{error}</p>}
    </div>
  )
}

const yesNo = <><option value="">Choose an answer</option><option value="yes">Yes</option><option value="no">No</option></>

export function ScreeningDialog({ selected, onClose }: { selected?: HousingType; onClose: () => void }) {
  const dialog = useRef<HTMLDialogElement>(null)
  const title = useRef<HTMLHeadingElement>(null)
  const summary = useRef<HTMLDivElement>(null)
  const retry = useRef<{ serialized: string; key: string } | null>(null)
  const inFlight = useRef(false)
  const [errors, setErrors] = useState<ScreeningErrors>({})
  const [feedback, setFeedback] = useState('')
  const [pending, setPending] = useState(false)
  const [receipt, setReceipt] = useState<{ reference?: string } | null>(null)
  const [token, setToken] = useState('')
  const [widget, setWidget] = useState(0)
  const [widgetFailed, setWidgetFailed] = useState(false)
  const [preference, setPreference] = useState('email')
  const errorCount = Object.keys(errors).length
  const live = screeningConfig.live
  const unavailable = screeningConfig.requested && !live
  const onCaptchaError = useCallback(() => { setToken(''); setWidgetFailed(true) }, [])

  useEffect(() => {
    if (dialog.current && !dialog.current.open) dialog.current.showModal()
    title.current?.focus({ preventScroll: true })
  }, [])

  useEffect(() => {
    if (receipt) {
      dialog.current?.scrollTo(0, 0)
      title.current?.focus()
    } else if (errorCount || feedback) {
      summary.current?.focus()
    }
  }, [receipt, errors, errorCount, feedback])

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (inFlight.current || unavailable) return
    const form = event.currentTarget
    const next = readScreening(new FormData(form), screeningConfig.noticeVersion, live)
    setFeedback('')
    setErrors(next.errors)
    if (Object.keys(next.errors).length) return
    if (!live) { form.reset(); setReceipt({}); return }
    if (!token) { setFeedback('Complete the security check before submitting.'); return }
    const serialized = JSON.stringify(next.payload)
    const key = retry.current?.serialized === serialized ? retry.current.key : crypto.randomUUID()
    retry.current = { serialized, key }
    inFlight.current = true
    setPending(true)
    try {
      const reference = await submitScreening(next.payload, token, key)
      retry.current = null
      form.reset()
      setReceipt({ reference })
    } catch (error) {
      if (error instanceof ScreeningError) {
        setErrors(error.fields)
        setFeedback(error.message)
        if (error.conflict) retry.current = null
      } else {
        setFeedback('We could not confirm your request. Retry with the same answers.')
      }
      setToken('')
      setWidgetFailed(false)
      setWidget((current) => current + 1)
    } finally {
      inFlight.current = false
      setPending(false)
    }
  }

  function dismiss() {
    if (!inFlight.current) dialog.current?.close()
  }

  return (
    <dialog ref={dialog} id="screening-dialog" className="screening-dialog" aria-labelledby="inquiry-title" aria-describedby="inquiry-description"
      onCancel={(event) => { if (inFlight.current) event.preventDefault() }}
      onClose={(event) => { event.currentTarget.querySelector('form')?.reset(); onClose() }}
      onClick={(event) => { if (event.target === event.currentTarget) dismiss() }}>
      <div className="relative p-5 sm:p-8">
        <button className="menu-toggle absolute top-3 right-3 sm:top-5 sm:right-5" type="button" aria-label="Close inquiry" onClick={dismiss} disabled={pending}>
          <X size={21} aria-hidden="true" />
        </button>
        {receipt ? (
          <div className="py-7 text-center sm:px-8">
            <CircleCheck className="mx-auto mb-4 size-12 text-navy" aria-hidden="true" />
            <h2 ref={title} id="inquiry-title" tabIndex={-1} className="section-title">{receipt.reference ? 'Request received' : 'Demo complete'}</h2>
            <p id="inquiry-description" className="section-copy mt-4">
              {receipt.reference ? <>Your reference is <strong>{receipt.reference}</strong>. The team will review your request and contact you about next steps.</>
                : 'Your entries passed local validation. No information was sent or saved, and no actual screening request was submitted.'}
            </p>
            <Button className="mt-6" variant="navy" onClick={dismiss}>Done</Button>
          </div>
        ) : (
          <>
            <h2 ref={title} id="inquiry-title" tabIndex={-1} className="section-title pr-10 text-[clamp(1.65rem,5vw,2.35rem)]!">Get Pre-Screened</h2>
            <p id="inquiry-description" className="mt-2 text-sm leading-relaxed text-muted">Tell us about your housing needs. Initial screening involves a manual review and no upfront service payment.</p>
            {!live && <div className="my-5 flex items-start gap-3 rounded-panel border border-gold/50 bg-cream p-3.5 text-xs leading-relaxed text-ink sm:text-sm">
              <Info className="mt-0.5 size-4 shrink-0 text-bronze" aria-hidden="true" />
              <p>{unavailable ? 'Live screening is temporarily unavailable.' : <><strong>Demo mode.</strong> Use sample details only. This form validates entries in your browser without submitting a screening request.</>}</p>
            </div>}
            {(errorCount > 0 || feedback) && <div ref={summary} tabIndex={-1} role="alert" className="my-4 rounded-panel border border-error/40 bg-red-50 p-3 text-sm font-semibold text-error">
              {feedback || 'Please correct the highlighted fields below.'}
            </div>}
            {!unavailable && <form noValidate autoComplete="off" onSubmit={submit} className="mt-5">
              <fieldset disabled={pending} className="grid gap-4 sm:grid-cols-2">
                <Field name="firstName" label="First name" errors={errors}>{(p) => <input {...p} maxLength={80} autoComplete="given-name" />}</Field>
                <Field name="lastName" label="Last name" errors={errors}>{(p) => <input {...p} maxLength={80} autoComplete="family-name" />}</Field>
                <Field name="preference" label="Preferred contact method" errors={errors} full>{(p) => <select {...p} value={preference} onChange={(event) => setPreference(event.target.value)}><option value="email">Email</option><option value="phone">Phone</option><option value="sms">Text message</option></select>}</Field>
                <Field name="email" label="Email address" errors={errors} optional={preference !== 'email'}>{(p) => <input {...p} type="email" maxLength={254} autoComplete="email" />}</Field>
                <Field name="phone" label="Phone number" errors={errors} optional={preference === 'email'}>{(p) => <input {...p} type="tel" maxLength={30} autoComplete="tel" />}</Field>
                <Field name="priorEvictions" label="Have you had any previous evictions?" errors={errors}>{(p) => <select {...p}>{yesNo}</select>}</Field>
                <Field name="verifiableIncome" label="Do you have verifiable proof of income?" errors={errors}>{(p) => <select {...p}>{yesNo}</select>}</Field>
                <Field name="budgetCents" label="Monthly rental budget ($)" errors={errors}>{(p) => <input {...p} type="text" inputMode="decimal" maxLength={10} />}</Field>
                <Field name="bedrooms" label="How many bedrooms?" errors={errors}>{(p) => <input {...p} type="number" inputMode="numeric" min={0} max={20} placeholder="0 for a studio" />}</Field>
                <Field name="cityOrArea" label="Preferred city or area" errors={errors}>{(p) => <input {...p} maxLength={100} />}</Field>
                <Field name="state" label="Preferred state" errors={errors} optional>{(p) => <select {...p}><option value="">Select a state</option>{Object.entries(stateLabels).map(([code, label]) => <option key={code} value={code}>{label}</option>)}</select>}</Field>
                <Field name="moveTimeframe" label="How soon do you want to move?" errors={errors}>{(p) => <select {...p}><option value="">Choose a timeframe</option>{Object.entries(moveTimes).map(([code, label]) => <option key={code} value={code}>{label}</option>)}</select>}</Field>
                <Field name="desiredMoveOn" label="Desired move-in date" errors={errors} optional>{(p) => <input {...p} type="date" min={todayUtc()} />}</Field>
                <Field name="fundsStatus" label="Do you have funds for the deposit and move-in costs?" errors={errors}>{(p) => <select {...p}>{yesNo}<option value="partial">Partially</option></select>}</Field>
                <Field name="housingType" label="Preferred housing type" errors={errors} optional>{(p) => <select {...p} defaultValue={selected ?? ''}><option value="">Select a housing type</option>{housing.map(({ id, feeLabel }) => <option key={id} value={id}>{feeLabel}</option>)}<option value="other">Other</option></select>}</Field>
                <Field name="notes" label="Additional information" errors={errors} optional full>{(p) => <textarea {...p} rows={2} maxLength={800} placeholder="Keep this brief and leave out identity numbers and financial documents." />}</Field>
                {live && <div className="sm:col-span-2">
                  <label className="flex items-start gap-3 text-sm">
                    <input name="privacyAcknowledged" type="checkbox" required aria-invalid={Boolean(errors.privacyAcknowledged)}
                      aria-describedby={errors.privacyAcknowledged ? 'privacy-error' : undefined} className="mt-1 min-h-0! w-4! p-0!" />
                    <span>I have read the <a className="font-semibold underline" href={screeningConfig.privacyUrl} target="_blank" rel="noreferrer">privacy notice</a>.</span>
                  </label>
                  {errors.privacyAcknowledged && <p id="privacy-error" className="mt-1 text-xs text-error">{errors.privacyAcknowledged}</p>}
                  <div className="mt-3">
                    <Turnstile key={widget} siteKey={screeningConfig.siteKey} onToken={setToken} onError={onCaptchaError} />
                    {widgetFailed && <Button variant="text" onClick={() => { setWidgetFailed(false); setWidget((current) => current + 1) }}>Reload security check</Button>}
                  </div>
                </div>}
                <div className="flex flex-wrap items-center gap-3 sm:col-span-2">
                  <Button variant="navy" type="submit" arrow>{pending ? 'Submitting…' : live ? 'Submit screening request' : 'Validate Demo Inquiry'}</Button>
                  <Button variant="text" onClick={dismiss}>Cancel</Button>
                </div>
              </fieldset>
            </form>}
          </>
        )}
      </div>
    </dialog>
  )
}

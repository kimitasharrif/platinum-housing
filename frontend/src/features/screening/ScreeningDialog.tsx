import { useEffect, useRef, useState } from 'react'
import type { FormEvent, ReactNode } from 'react'
import { CircleCheck, Info, X } from 'lucide-react'
import { Button } from '../../components/ui/Button'
import { housing } from '../../data/housing'
import type { HousingType } from '../../data/housing'
import { situations } from '../../data/services'
import type { Inquiry, InquiryErrors } from './screening.types'
import { getLocalDate, readInquiry, stateLabels, states, validateInquiry } from './screening.validation'

type FieldProps = {
  name: keyof Inquiry
  label: string
  errors: InquiryErrors
  optional?: boolean
  children: (props: { id: string; name: string; required: boolean; 'aria-invalid': boolean; 'aria-describedby'?: string }) => ReactNode
}

function Field({ name, label, errors, optional = false, children }: FieldProps) {
  const id = 'inquiry-' + name
  const error = errors[name]
  return (
    <div className={optional ? 'sm:col-span-2' : ''}>
      <label className="field-label" htmlFor={id}>{label}{optional && <span className="font-normal text-muted"> (optional)</span>}</label>
      {children({ id, name, required: !optional, 'aria-invalid': Boolean(error), 'aria-describedby': error ? id + '-error' : undefined })}
      {error && <p className="mt-1.5 text-xs font-medium text-error" id={id + '-error'}>{error}</p>}
    </div>
  )
}

export function ScreeningDialog({ selected, onClose }: { selected?: HousingType; onClose: () => void }) {
  const dialog = useRef<HTMLDialogElement>(null)
  const title = useRef<HTMLHeadingElement>(null)
  const errorSummary = useRef<HTMLParagraphElement>(null)
  const [errors, setErrors] = useState<InquiryErrors>({})
  const [submitted, setSubmitted] = useState(false)
  const errorCount = Object.keys(errors).length
  const today = getLocalDate()

  useEffect(() => {
    const current = dialog.current
    if (current && !current.open) current.showModal()
    title.current?.focus({ preventScroll: true })
  }, [])

  useEffect(() => {
    if (submitted) {
      dialog.current?.scrollTo(0, 0)
      title.current?.focus()
    } else if (errorCount) {
      errorSummary.current?.focus()
    }
  }, [submitted, errors, errorCount])

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const inquiry = readInquiry(new FormData(event.currentTarget))
    const nextErrors = validateInquiry(inquiry, getLocalDate())
    setErrors(nextErrors)
    if (Object.keys(nextErrors).length === 0) {
      event.currentTarget.reset()
      setSubmitted(true)
    }
  }

  function dismiss() {
    dialog.current?.close()
  }

  return (
    <dialog ref={dialog} id="screening-dialog" className="screening-dialog" aria-labelledby="inquiry-title"
      aria-describedby="inquiry-description" onClose={(event) => {
        event.currentTarget.querySelector('form')?.reset()
        onClose()
      }}
      onClick={(event) => { if (event.target === event.currentTarget) dismiss() }}>
      <div className="relative p-5 sm:p-8">
        <button className="menu-toggle absolute top-3 right-3 sm:top-5 sm:right-5" type="button" aria-label="Close inquiry" onClick={dismiss}>
          <X size={21} aria-hidden="true" />
        </button>
        {submitted ? (
          <div className="py-7 text-center sm:px-8">
            <CircleCheck className="mx-auto mb-4 size-12 text-navy" aria-hidden="true" />
            <h2 ref={title} id="inquiry-title" tabIndex={-1} className="section-title">Demo complete</h2>
            <p id="inquiry-description" className="section-copy mt-4">Your entries passed local validation. No information was sent or saved, and no actual screening request was submitted.</p>
            <Button className="mt-6" variant="navy" onClick={dismiss}>Done</Button>
          </div>
        ) : (
          <>
            <h2 ref={title} id="inquiry-title" tabIndex={-1} className="section-title pr-10 text-[clamp(1.65rem,5vw,2.35rem)]!">Get Pre-Screened</h2>
            <p id="inquiry-description" className="mt-2 text-sm leading-relaxed text-muted">Tell us a little about your housing needs. All fields are required unless marked optional.</p>
            <div className="my-5 flex items-start gap-3 rounded-panel border border-gold/50 bg-cream p-3.5 text-xs leading-relaxed text-ink sm:text-sm">
              <Info className="mt-0.5 size-4 shrink-0 text-bronze" aria-hidden="true" />
              <p><strong>Demo mode.</strong> Use sample details only. This form validates your entries in this browser and does not send, save or submit a screening request.</p>
            </div>
            {errorCount > 0 && <p ref={errorSummary} tabIndex={-1} className="mb-4 rounded-panel border border-error/40 bg-red-50 p-3 text-sm font-semibold text-error">
              Please correct {errorCount === 1 ? 'the highlighted field' : errorCount + ' highlighted fields'} below.
            </p>}
            <form noValidate autoComplete="off" onSubmit={submit} className="grid gap-x-4 gap-y-4 sm:grid-cols-2">
              <Field name="fullName" label="Full Name" errors={errors}>{(props) => <input {...props} type="text" maxLength={120} />}</Field>
              <Field name="email" label="Email Address" errors={errors}>{(props) => <input {...props} type="email" maxLength={254} />}</Field>
              <Field name="phone" label="Phone Number" errors={errors}>{(props) => <input {...props} type="tel" maxLength={30} />}</Field>
              <Field name="city" label="Preferred City" errors={errors}>{(props) => <input {...props} type="text" maxLength={100} />}</Field>
              <Field name="state" label="Preferred State" errors={errors}>{(props) => <select {...props} defaultValue="">
                <option value="" disabled>Select a state</option>
                {states.map((state) => <option key={state} value={state}>{stateLabels[state]}</option>)}
              </select>}</Field>
              <Field name="housingType" label="Housing Type" errors={errors}>{(props) => <select {...props} defaultValue={selected ?? ''}>
                <option value="" disabled>Select a housing type</option>
                {housing.map(({ id, feeLabel }) => <option key={id} value={id}>{feeLabel}</option>)}
              </select>}</Field>
              <Field name="budget" label="Monthly Rental Budget ($)" errors={errors}>{(props) => <input {...props} type="number" inputMode="decimal" min="0.01" step="0.01" />}</Field>
              <Field name="moveIn" label="Desired Move-In Date" errors={errors}>{(props) => <input {...props} type="date" min={today} />}</Field>
              <Field name="challenge" label="Primary Housing Challenge" errors={errors}>{(props) => <select {...props} defaultValue="">
                <option value="" disabled>Select a challenge</option>
                {situations.map(({ id, label }) => <option key={id} value={id}>{label}</option>)}
              </select>}</Field>
              <Field name="notes" label="Additional Information" errors={errors} optional>{(props) => <textarea {...props} rows={3} maxLength={1000} />}</Field>
              <div className="flex flex-wrap items-center gap-3 sm:col-span-2">
                <Button variant="navy" type="submit" arrow>Validate Demo Inquiry</Button>
                <Button variant="text" onClick={dismiss}>Cancel</Button>
              </div>
            </form>
          </>
        )}
      </div>
    </dialog>
  )
}

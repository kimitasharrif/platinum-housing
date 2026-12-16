import { useEffect, useRef, useState } from 'react'
import type { FormEvent, ReactNode } from 'react'
import { ChevronLeft, ChevronRight, X } from 'lucide-react'
import { Link } from 'react-router-dom'
import { Button } from '../../components/ui/Button'
import type { Json } from '../../types/database.types'
import { useAdminAuth } from './admin-auth-context'
import { AdminDataError, runAdminCommand } from './admin-data'
import type { Activity, Note } from './admin-data'

import { dateTime, statusLabel } from './admin-format'

export function Badge({ status, label }: { status: string; label?: string }) {
  return <span className="inline-flex rounded-full border border-line bg-cream px-2.5 py-1 text-xs font-semibold text-navy">{label ?? statusLabel(status)}</span>
}

export function PageHeading({ title, description, children }: { title: string; description?: string; children?: ReactNode }) {
  return <header className="mb-6 flex flex-wrap items-end justify-between gap-4">
    <div><h1 className="font-heading text-2xl leading-tight font-bold text-navy sm:text-3xl">{title}</h1>{description && <p className="mt-2 text-sm text-muted">{description}</p>}</div>
    {!!children && <div className="flex flex-wrap gap-2">{children}</div>}
  </header>
}

export function Panel({ title, children }: { title?: string; children: ReactNode }) {
  return <section className="min-w-0 rounded-photo border border-line bg-white p-4 shadow-card sm:p-5">
    {title && <h2 className="mb-4 font-heading text-base font-bold text-navy">{title}</h2>}
    {children}
  </section>
}

export function LoadState({ busy, error, retry }: { busy: boolean; error?: string; retry: () => void }) {
  if (busy) return <p role="status" className="rounded-panel border border-line bg-white p-5 text-sm text-muted">Loading records…</p>
  if (!error) return null
  return <div role="alert" className="rounded-panel border border-error/30 bg-red-50 p-4 text-sm text-error">
    <p>{error}</p><Button variant="text" onClick={retry}>Try again</Button>
  </div>
}

export function DataTable<T>({ columns, items, identify, empty }: {
  columns: { label: string; cell: (row: T) => ReactNode }[]; items: T[]; identify: (row: T) => string; empty: string
}) {
  if (!items.length) return <p className="p-5 text-sm text-muted">{empty}</p>
  return <div className="overflow-x-auto" role="region" tabIndex={0} aria-label="Results table">
    <table className="w-full text-left text-sm">
      <thead className="bg-cream text-navy"><tr>{columns.map(({ label }) => <th scope="col" key={label} className="px-4 py-3 font-semibold whitespace-nowrap">{label}</th>)}</tr></thead>
      <tbody>{items.map((row) => <tr className="border-t border-line" key={identify(row)}>{columns.map(({ label, cell }) => <td key={label} className="px-4 py-3.5 align-top">{cell(row)}</td>)}</tr>)}</tbody>
    </table>
  </div>
}

export function PageSteps({ number, canNext, next, previous }: { number: number; canNext: boolean; next: () => void; previous: () => void }) {
  return <nav aria-label="Results pages" className="flex flex-wrap items-center justify-end gap-2 border-t border-line px-4 py-3 text-sm">
    <Button variant="outline" onClick={previous} disabled={number === 1}><ChevronLeft size={15} aria-hidden="true" />Previous</Button>
    <span className="px-2" role="status">Page {number}</span>
    <Button variant="outline" onClick={next} disabled={!canNext}>Next<ChevronRight size={15} aria-hidden="true" /></Button>
  </nav>
}

export function RecordLink({ to, children }: { to: string; children: ReactNode }) {
  return <Link className="font-semibold text-navy underline decoration-gold underline-offset-4" to={to}>{children}</Link>
}

export function Facts({ items }: { items: [string, ReactNode][] }) {
  return <dl className="grid gap-x-5 gap-y-4 sm:grid-cols-2">{items.map(([name, value]) =>
    <div key={name} className="min-w-0"><dt className="text-xs font-semibold text-muted">{name}</dt>
      <dd className="mt-1 break-words text-sm text-navy">{value ?? '—'}</dd></div>)}</dl>
}

export function Notes({ notes }: { notes: Note[] }) {
  if (!notes.length) return <p className="text-sm text-muted">No internal notes yet.</p>
  return <ul className="divide-y divide-line">{notes.map((note) => <li key={note.id} className="py-3 first:pt-0">
    <p className="text-xs font-semibold text-muted">{dateTime(note.created_at)} · {note.author ?? 'Staff'}</p>
    <p className="mt-1 break-words text-sm whitespace-pre-wrap">{note.body}</p>
  </li>)}</ul>
}

export function ActivityList({ activity }: { activity: Activity[] }) {
  return activity.length ? <ul className="divide-y divide-line text-sm">{activity.map((item, index) => <li key={item.created_at + item.action + index} className="flex flex-wrap justify-between gap-2 py-2.5">
    <span>{statusLabel(item.action)}{item.details?.to && item.details.to !== item.details.from ? ' · ' + statusLabel(item.details.to) : ''}</span>
    <time className="text-xs text-muted" dateTime={item.created_at}>{dateTime(item.created_at)}</time>
  </li>)}</ul> : <p className="text-sm text-muted">No activity in your scope.</p>
}

export function CommandDialog({ title, action, id, children, submitLabel = 'Save', submitDisabled, submitActions, format, onDone, onClose, run = runAdminCommand }: {
  submitDisabled?: boolean
  submitActions?: { value: string; label: string; disabled?: boolean; skipValidation?: boolean }[]
  title: string; action: string; id: string | null; children: ReactNode; submitLabel?: string
  format: (form: FormData) => Json; onDone: (id?: string) => void; onClose: () => void
  run?: typeof runAdminCommand
}) {
  const auth = useAdminAuth()
  const dialog = useRef<HTMLDialogElement>(null)
  const heading = useRef<HTMLHeadingElement>(null)
  const pending = useRef(false)
  const attempt = useRef<{ body: string; key: string } | null>(null)
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  useEffect(() => {
    const previous = document.activeElement instanceof HTMLElement ? document.activeElement : null
    if (!dialog.current?.open) dialog.current?.showModal()
    heading.current?.focus()
    return () => { previous?.focus() }
  }, [])
  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (pending.current || submitDisabled) return
    let payload: Json
    const submitter = (event.nativeEvent as SubmitEvent).submitter
    try { payload = format(new FormData(event.currentTarget, submitter)) }
    catch (error) { setError(error instanceof AdminDataError ? error.message : 'Check the entered values and try again.'); return }
    const body = JSON.stringify(payload)
    const key = attempt.current?.body === body ? attempt.current.key : crypto.randomUUID()
    attempt.current = { body, key }
    pending.current = true; setBusy(true); setError('')
    try {
      const result = await run(action, id, payload, key)
      onDone(result.id)
    } catch (error) {
      if (error instanceof AdminDataError && error.permissionDenied) auth.refresh()
      setError(error instanceof AdminDataError ? error.message : 'Unable to save. Try again.')
    } finally { pending.current = false; setBusy(false) }
  }
  return <dialog ref={dialog} className="screening-dialog" aria-labelledby="admin-command-heading" onClose={onClose}
    onCancel={(event) => { if (pending.current) event.preventDefault() }}>
    <form className="relative grid gap-4 p-5 sm:p-8" onSubmit={submit}>
      <h2 ref={heading} id="admin-command-heading" tabIndex={-1} className="pr-10 font-heading text-xl font-bold text-navy">{title}</h2>
      <button type="button" className="menu-toggle absolute top-3 right-3" aria-label="Close form" disabled={busy}
        onClick={() => dialog.current?.close()}><X size={19} aria-hidden="true" /></button>
      {children}
      {error && <p role="alert" className="text-sm font-semibold text-error">{error}</p>}
      <div className="flex flex-wrap gap-2">
        {submitActions ? submitActions.map((option,index) => <Button key={option.value} type="submit" name="operation" value={option.value}
          formNoValidate={option.skipValidation} variant={index===0?'outline':'navy'} disabled={busy || option.disabled}>{option.label}</Button>) :
          <Button type="submit" variant="navy" disabled={busy || submitDisabled}>{busy ? 'Saving…' : submitLabel}</Button>}
        <Button variant="text" disabled={busy} onClick={() => dialog.current?.close()}>Cancel</Button></div>
    </form>
  </dialog>
}


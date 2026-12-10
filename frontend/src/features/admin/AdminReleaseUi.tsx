import { cloneElement, useId } from 'react'
import type { FormEvent, ReactElement } from 'react'
import { Button } from '../../components/ui/Button'
import { PageSteps } from './AdminUi'
import type { useReleasePage } from './admin-data'
import { formText } from './admin-format'

export function ReleasePager({ page, cursor }: { page: ReturnType<typeof useReleasePage>; cursor?: string | null }) {
  return <PageSteps number={page.number} canNext={Boolean(cursor)} next={() => { if (cursor) page.next(cursor) }} previous={page.previous} />
}

export function Field({ label, children }: { label: string; children: ReactElement<{ id?: string }> }) {
  const generatedId = useId()
  const id = children.props.id ?? generatedId
  return <div className="grid gap-1.5 text-sm font-semibold text-navy">
    <label htmlFor={id}>{label}</label>
    {cloneElement(children, { id })}
  </div>
}

export function SearchBox({ label, search }: { label: string; search: (query: string) => void }) {
  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    search(formText(new FormData(event.currentTarget), 'query'))
  }
  return <form className="mb-4 flex flex-wrap items-end gap-3" onSubmit={submit}>
    <Field label={label}><input type="search" className="admin-input" name="query" maxLength={80} /></Field>
    <Button type="submit" variant="outline">Search</Button>
  </form>
}


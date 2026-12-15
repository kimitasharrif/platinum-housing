import { useState } from 'react'
import type { FormEvent } from 'react'
import { Button } from '../../components/ui/Button'
import { useAdminQuery } from './admin-data'
import { dollars, formText } from './admin-format'
import { Facts, LoadState, PageHeading, Panel } from './AdminUi'
import { Field } from './AdminReleaseUi'

const metrics = [
  ['screenings','Screening requests'],['customers','Customers'],['cases','Housing cases'],['landlords','Landlords'],
  ['properties','Properties'],['applications','Rental applications'],['quotes','Quotations'],['invoices','Invoices'],
  ['verified_payments','Verified payments'],['outstanding_cents','Outstanding invoice balance'],['service_revenue_cents','Verified service revenue'],
] as const
type Report = Record<(typeof metrics)[number][0], number>
const defaultRange = () => {
  const today = new Date(), from = new Date(today)
  from.setUTCDate(from.getUTCDate() - 29)
  return { from: from.toISOString().slice(0, 10), through: today.toISOString().slice(0, 10) }
}

export function AdminReports() {
  const [range,setRange] = useState(defaultRange)
  const [failed,setFailed] = useState(false)
  const [busy,setBusy] = useState(false)
  const query = useAdminQuery<Report,'operations_report'>('operations_report', { p_from: range.from, p_through: range.through })
  const rows = query.data ? metrics.map(([field,label]) => ({ label,
    value: field.endsWith('_cents') ? dollars(query.data![field]) : new Intl.NumberFormat('en-US').format(query.data![field]),
  })) : null
  const basis = 'UTC dates are inclusive. Verified service revenue reflects eligible payments and current ledger adjustments. Outstanding balances are current balances on invoices issued in the selected range.'
  const filename = 'PHS-operations-' + range.from + '-' + range.through
  function filter(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const form = new FormData(event.currentTarget)
    setRange({ from: formText(form,'from'), through: formText(form,'through') })
    setFailed(false)
  }
  return <><PageHeading title="Operations reports" />
    <Panel>
      <form className="flex flex-wrap items-end gap-3" onSubmit={filter}>
        <Field label="From date"><input className="admin-input" type="date" name="from" required defaultValue={range.from} /></Field>
        <Field label="Through date"><input className="admin-input" type="date" name="through" required defaultValue={range.through} /></Field>
        <Button variant="navy" type="submit">Apply dates</Button>
      </form>
      <p className="my-4 text-sm text-muted">{basis}</p>
      <LoadState busy={query.busy} error={query.error} retry={query.reload} />
      {rows && <><Facts items={rows.map(({label,value}) => [label,value])} />
        <div className="mt-5 flex flex-wrap gap-2">
          <Button variant="outline" disabled={busy} onClick={async () => {
            setBusy(true); setFailed(false)
            try {
              const { createA4Document } = await import('../../lib/pdf')
              createA4Document({ title:'Operations report', subtitle:range.from + ' through ' + range.through,
                rows: rows.slice(0,-2),totals:rows.slice(-2),note:basis }).save(filename + '.pdf')
            } catch { setFailed(true) }
            finally { setBusy(false) }
          }}>Download report PDF</Button>
          <Button variant="outline" onClick={() => {
            const csv = ['Metric,Value',...metrics.map(([field,label]) =>
              label + (field.endsWith('_cents') ? ' (USD cents)' : '') + ',' + query.data![field])].join('\r\n')
            const href = URL.createObjectURL(new Blob([csv],{ type:'text/csv;charset=utf-8' }))
            const link = document.createElement('a')
            link.href=href
            link.download=filename + '.csv'
            link.click()
            setTimeout(() => URL.revokeObjectURL(href),1000)
          }}>Export CSV</Button>
        </div>
        {failed && <p role="alert" className="mt-2 text-error">Unable to create the report PDF.</p>}
      </>}
    </Panel>
  </>
}

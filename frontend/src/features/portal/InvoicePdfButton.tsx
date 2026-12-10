import { useState } from 'react'
import { Button } from '../../components/ui/Button'
import type { InvoiceExport } from '../../lib/pdf'

export function InvoicePdfButton({ invoice }: { invoice: InvoiceExport }) {
  const [failed, setFailed] = useState(false)
  const [busy, setBusy] = useState(false)
  return <div>
    <Button variant="outline" disabled={busy} onClick={async () => {
      setBusy(true); setFailed(false)
      try {
        const { createInvoiceDocument } = await import('../../lib/pdf')
        createInvoiceDocument(invoice).save(invoice.number.replace(/[^a-z0-9_-]/gi, '_') + '.pdf')
      } catch { setFailed(true) }
      finally { setBusy(false) }
    }}>Download invoice PDF</Button>
    {failed && <p role="alert" className="mt-2 text-error">Unable to generate the invoice PDF.</p>}
  </div>
}

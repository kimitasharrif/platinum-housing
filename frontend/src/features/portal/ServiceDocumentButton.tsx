import { useRef, useState } from 'react'
import { Button } from '../../components/ui/Button'
import { supabase } from '../../lib/supabase'
import type { ServiceDocumentExport } from '../../lib/pdf'

export function ServiceDocumentButton({ invoice, payment }: { invoice: string; payment?: string }) {
  const lock = useRef(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState(false)
  return <div>
    <Button variant="outline" disabled={busy} onClick={async () => {
      if (!supabase || lock.current) return
      lock.current = true
      setBusy(true)
      setError(false)
      try {
        const response = await supabase.rpc('service_document', { p_invoice: invoice, p_payment: payment })
        if (response.error || !response.data) throw new Error('Document unavailable')
        const document = response.data as unknown as ServiceDocumentExport
        const { createServiceDocument } = await import('../../lib/pdf')
        createServiceDocument(document).save(document.reference.replace(/[^a-z0-9_-]/gi, '_') + '.pdf')
      } catch { setError(true) }
      finally { lock.current = false; setBusy(false) }
    }}>{payment ? 'Download payment receipt' : 'Download booking confirmation'}</Button>
    {error && <p role="alert" className="mt-2 text-sm text-error">This document is unavailable. Refresh the payment status and try again.</p>}
  </div>
}

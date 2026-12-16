import { Button } from '../../components/ui/Button'
import { useAdminQuery } from './admin-data'
import { LoadState } from './AdminUi'

type Evidence = { note: string | null; mediaType: string | null; attachment: string | null }

export function ManualPaymentEvidence({ payment }: { payment: string }) {
  const evidence=useAdminQuery<Evidence|null,'review_manual_payment_evidence'>('review_manual_payment_evidence',{p_payment:payment})
  const item=evidence.data
  function download() {
    if (!item?.attachment || !item.mediaType) return
    const bytes=Uint8Array.from(atob(item.attachment),character=>character.charCodeAt(0))
    const url=URL.createObjectURL(new Blob([bytes],{type:item.mediaType}))
    const link=document.createElement('a')
    link.href=url
    link.download=item.mediaType==='image/png'?'payment-evidence.png':'payment-evidence.jpg'
    link.click()
    window.setTimeout(()=>URL.revokeObjectURL(url),1000)
  }

  return <section aria-label="Customer payment evidence" className="grid gap-2 rounded-panel bg-cream p-3">
    <h3 className="text-sm font-semibold text-navy">Supporting evidence</h3>
    <LoadState busy={evidence.busy} error={evidence.error} retry={evidence.reload} />
    {item===null && <p className="text-sm">No customer evidence is available for this payment.</p>}
    {item?.note && <p className="break-words whitespace-pre-wrap text-sm">{item.note}</p>}
    {item?.attachment && <div><Button type="button" variant="outline" onClick={download}>Download submitted screenshot</Button></div>}
    <p className="text-sm text-muted">Check the payment reference, amount, and date against the authorized account before verifying it.</p>
  </section>
}

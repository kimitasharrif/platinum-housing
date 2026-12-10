import { jsPDF } from 'jspdf'
import { dollars } from '../features/admin/admin-format.ts'

type Row = { label: string; value: string }
type DocumentInput = { title: string; subtitle: string; rows: Row[]; totals?: Row[]; note?: string }
export type InvoiceExport = { number: string; status: string; total_cents: number; verified_cents: number
  items: { label: string; line_cents: number }[] }

export function createA4Document({ title, subtitle, rows, totals = [], note }: DocumentInput) {
  const doc = new jsPDF({ orientation: 'portrait', unit: 'mm', format: 'a4', compress: true, putOnlyUsedFonts: true })
  doc.setProperties({ title: 'Platinum Housing Solutions - ' + title, creator: 'Platinum Housing Solutions' })
  const navy = '#0B1F3B', gold = '#D4AF6B', muted = '#415066', border = '#DCE0E6'
  let y = 0

  function header(continued = false) {
    doc.setFillColor(navy)
    doc.rect(0, 0, 210, 44, 'F')
    doc.setFillColor(gold)
    doc.rect(18, 13, 2, 19, 'F')
    doc.setFont('helvetica', 'bold').setFontSize(10).setTextColor('#FFFFFF')
    doc.text('PLATINUM HOUSING SOLUTIONS', 25, 18)
    doc.setFontSize(23)
    doc.text(title + (continued ? ' (continued)' : ''), 25, 32)
    doc.setFont('helvetica', 'normal').setFontSize(10).setTextColor(muted)
    doc.text(subtitle, 18, 55)
    doc.setFont('helvetica', 'bold').setFontSize(9).setTextColor(navy)
    doc.text('DESCRIPTION', 18, 68)
    doc.text('VALUE', 192, 68, { align: 'right' })
    doc.setDrawColor(gold).line(18, 72, 192, 72)
    y = 79
  }

  function row(item: Row, emphasized = false) {
    doc.setFont('helvetica', emphasized ? 'bold' : 'normal').setFontSize(11).setTextColor(navy)
    const lines: string[] = doc.splitTextToSize(item.label.replace(/[\r\n\t]+/g, ' '), 123)
    const height = Math.max(9, lines.length * 5 + 4)
    if (y + height > 265) { doc.addPage(); header(true) }
    doc.setFont('helvetica', emphasized ? 'bold' : 'normal').setFontSize(11).setTextColor(navy)
    if (emphasized) doc.setFillColor('#F2F5F8').rect(16, y - 5, 178, height - 1, 'F')
    doc.text(lines, 18, y)
    doc.text(item.value, 192, y, { align: 'right' })
    doc.setDrawColor(border).line(18, y + height - 5, 192, y + height - 5)
    y += height
  }

  header()
  rows.forEach(item => row(item))
  if (totals.length) {
    y += 4
    totals.forEach(item => row(item, true))
  }
  if (note) {
    if (y > 253) { doc.addPage(); header(true) }
    doc.setFont('helvetica', 'normal').setFontSize(9).setTextColor(muted)
    doc.text(doc.splitTextToSize(note, 174), 18, y + 5)
  }
  for (let page = 1; page <= doc.getNumberOfPages(); page++) {
    doc.setPage(page).setDrawColor(border).line(18, 279, 192, 279)
    doc.setFont('helvetica', 'normal').setFontSize(9).setTextColor(muted)
    doc.text('Platinum Housing Solutions', 18, 285)
    doc.text('Page ' + page + ' of ' + doc.getNumberOfPages(), 192, 285, { align: 'right' })
  }
  return doc
}

export function createInvoiceDocument(invoice: InvoiceExport) {
  return createA4Document({
    title: 'Service invoice',
    subtitle: invoice.number + ' | Currency USD',
    rows: invoice.items.map(item => ({ label: item.label, value: dollars(item.line_cents) })),
    totals: [
      { label: 'Total service fee', value: dollars(invoice.total_cents) },
      { label: 'Verified payments', value: dollars(invoice.verified_cents) },
      { label: 'Outstanding balance', value: dollars(invoice.total_cents - invoice.verified_cents) },
    ],
    note: 'This invoice covers housing assistance services. The landlord makes the rental decision.',
  })
}

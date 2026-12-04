import { useId, useState } from 'react'
import { Plus } from 'lucide-react'

export function Accordion({ items }: { items: readonly { question: string; answer: string }[] }) {
  const prefix = useId()
  const [active, setActive] = useState<number | null>(null)

  return (
    <div className="divide-y divide-line border-y border-line">
      {items.map(({ question, answer }, index) => {
        const open = active === index
        const triggerId = prefix + '-question-' + index
        const panelId = prefix + '-answer-' + index
        return (
          <div key={question} className="accordion-item" data-open={open}>
            <h3>
              <button type="button" id={triggerId} aria-expanded={open} aria-controls={panelId}
                className="flex min-h-15 w-full items-center justify-between gap-4 rounded-sm py-3.5 text-left font-heading text-[0.95rem] leading-snug font-bold text-navy sm:text-base"
                onClick={() => setActive(open ? null : index)}>
                {question}
                <span className="accordion-icon"><Plus size={17} aria-hidden="true" /></span>
              </button>
            </h3>
            <div id={panelId} aria-hidden={!open} className="accordion-panel">
              <div className="min-h-0 overflow-hidden">
                <p className="pr-5 pb-5 text-sm leading-[1.75] text-muted sm:pr-14">{answer}</p>
              </div>
            </div>
          </div>
        )
      })}
    </div>
  )
}

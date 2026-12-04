import { ArrowUpRight, ShieldCheck } from 'lucide-react'

export function AnnouncementBar() {
  return (
    <div className="bg-deep-navy text-white">
      <div className="shell flex min-h-10 flex-wrap items-center justify-center gap-x-4 gap-y-0.5 py-2 text-center text-[0.72rem] sm:text-xs">
        <p className="inline-flex items-center gap-2"><ShieldCheck className="size-3.5 shrink-0 text-gold" aria-hidden="true" />No upfront service payment. Screening comes first.</p>
        <a href="#how-it-works" className="inline-flex min-h-6 items-center gap-1 font-medium text-gold-soft underline decoration-gold/50 underline-offset-4 hover:decoration-current">
          Learn how it works <ArrowUpRight className="size-3.5" aria-hidden="true" />
        </a>
      </div>
    </div>
  )
}

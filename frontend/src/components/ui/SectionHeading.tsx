import type { ReactNode } from 'react'

export function SectionHeading({ id, eyebrow, children, description, centered = false }: {
  id: string
  eyebrow?: string
  children: ReactNode
  description?: string
  centered?: boolean
}) {
  return (
    <div className={centered ? 'mx-auto max-w-[48rem] text-center' : ''}>
      {eyebrow && <p className={'eyebrow mb-4' + (centered ? ' justify-center' : '')}>{eyebrow}</p>}
      <h2 id={id} className="section-title text-balance">{children}</h2>
      {description && <p className="section-copy mt-5">{description}</p>}
    </div>
  )
}

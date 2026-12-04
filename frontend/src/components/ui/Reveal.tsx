import type { ReactNode } from 'react'
import { m } from 'motion/react'
import { useReducedMotion } from 'motion/react'

export function Reveal({ children, className, entrance = false }: {
  children: ReactNode
  className?: string
  entrance?: boolean
}) {
  const reduceMotion = useReducedMotion()
  const from = { y: 14, opacity: 0.85 }
  const to = { y: 0, opacity: 1 }

  return (
    <m.div
      className={className}
      initial={reduceMotion ? false : from}
      animate={entrance || reduceMotion ? to : undefined}
      whileInView={entrance || reduceMotion ? undefined : to}
      viewport={{ once: true, amount: 0.15 }}
      transition={{ duration: reduceMotion ? 0 : 0.48, ease: 'easeOut' }}
    >
      {children}
    </m.div>
  )
}

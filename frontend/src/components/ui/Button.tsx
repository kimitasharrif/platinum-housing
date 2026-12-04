import type { ComponentPropsWithoutRef } from 'react'
import { ArrowRight } from 'lucide-react'

type Variant = 'gold' | 'navy' | 'outline' | 'light' | 'text'
type SharedProps = { variant?: Variant; arrow?: boolean; className?: string }
type ButtonProps = SharedProps & (
  | ({ href: string } & ComponentPropsWithoutRef<'a'>)
  | ({ href?: undefined } & ComponentPropsWithoutRef<'button'>)
)

export function Button({ variant = 'gold', arrow, className, children, ...props }: ButtonProps) {
  const classes = ['action', 'action-' + variant, className].filter(Boolean).join(' ')
  const content = <>{children}{arrow && <ArrowRight size={17} aria-hidden="true" />}</>

  if (props.href !== undefined) return <a className={classes} {...props}>{content}</a>
  return <button type="button" className={classes} {...props}>{content}</button>
}

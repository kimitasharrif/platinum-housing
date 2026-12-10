import { useEffect, useRef } from 'react'

type Widget = {
  render: (container: HTMLElement, options: {
    sitekey: string; action: string; size: 'normal' | 'compact'; callback: (token: string) => void; 'expired-callback': () => void; 'error-callback': () => void
  }) => string
  remove: (id: string) => void
}
type ChallengeWindow = Window & { turnstile?: Widget; platinumTurnstileReady?: () => void }

let loading: Promise<Widget> | undefined
function loadWidget() {
  const host = window as ChallengeWindow
  if (host.turnstile) return Promise.resolve(host.turnstile)
  if (!loading) {
    loading = new Promise<Widget>((resolve, reject) => {
      const script = document.createElement('script')
      script.src = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit&onload=platinumTurnstileReady'
      script.async = true
      const dispose = () => { delete host.platinumTurnstileReady; clearTimeout(timeout) }
      const fail = () => {
        dispose()
        script.remove()
        loading = undefined
        reject(new Error('Security check unavailable'))
      }
      const timeout = window.setTimeout(fail, 8000)
      host.platinumTurnstileReady = () => {
        if (!host.turnstile) { fail(); return }
        dispose()
        resolve(host.turnstile)
      }
      script.onerror = fail
      document.head.append(script)
    })
  }
  return loading
}

export function Turnstile({ siteKey, onToken, onError }: {
  siteKey: string; onToken: (value: string) => void; onError: () => void
}) {
  const container = useRef<HTMLDivElement>(null)
  useEffect(() => {
    let active = true
    let remove: (() => void) | undefined
    void loadWidget().then((widget) => {
      if (!active || !container.current) return
      const id = widget.render(container.current, {
        sitekey: siteKey, action: 'screening', size: window.matchMedia('(max-width: 420px)').matches ? 'compact' : 'normal', callback: onToken,
        'expired-callback': () => onToken(''), 'error-callback': onError,
      })
      remove = () => widget.remove(id)
    }).catch(() => { if (active) onError() })
    return () => { active = false; remove?.() }
  }, [siteKey, onToken, onError])
  return <div ref={container} className="min-h-16 max-w-full overflow-x-auto" aria-label="Security check" />
}

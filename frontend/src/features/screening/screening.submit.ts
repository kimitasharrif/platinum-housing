import { FunctionsHttpError } from '@supabase/supabase-js'
import { screeningConfig, supabase } from '../../lib/supabase'
import type { ScreeningPayload } from './screening.types'

export class ScreeningError extends Error {
  readonly fields: Record<string, string>
  readonly conflict: boolean
  constructor(message: string, fields: Record<string, string> = {}, conflict = false) {
    super(message)
    this.fields = fields
    this.conflict = conflict
  }
}

export async function submitScreening(payload: ScreeningPayload, captchaToken: string, key: string) {
  const unavailable = 'Online screening is temporarily unavailable. Please try again shortly.'
  if (!supabase) throw new ScreeningError(unavailable)
  const input = { ...payload, captchaToken }
  let response: Response | undefined
  let receipt: { reference: string; status: string } | undefined
  if (screeningConfig.relay) {
    try {
      response = await fetch('/api/submit-screening', {
        method: 'POST', body: JSON.stringify(input), signal: AbortSignal.timeout(12_000),
        headers: { 'Content-Type': 'application/json', 'Idempotency-Key': key },
      })
      if (response.ok) receipt = (await response.json())?.data
    } catch {
      throw new ScreeningError('We could not confirm your request. Retry with the same answers.')
    }
  } else {
    const { data, error } = await supabase.functions.invoke<{ data?: typeof receipt }>('submit-screening', {
      body: input, timeout: 12_000, headers: { 'Idempotency-Key': key },
    })
    if (error instanceof FunctionsHttpError) response = error.context
    if (!error) receipt = data?.data
  }
  if (response && !response.ok) {
    if (response.status === 503 || response.status === 404) throw new ScreeningError(unavailable)
    const body = await response.json().catch(() => null)
    if (typeof body?.error?.message === 'string') {
      throw new ScreeningError(body.error.message, body.error.fieldErrors ?? {}, body.error.code === 'IDEMPOTENCY_CONFLICT')
    }
  }
  if (receipt?.status !== 'submitted' || typeof receipt.reference !== 'string' || !/^PHS-SCR-\d{4}-\d+$/.test(receipt.reference)) {
    throw new ScreeningError('We could not confirm your request. Retry with the same answers.')
  }
  return receipt.reference
}

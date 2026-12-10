import { FunctionsHttpError } from '@supabase/supabase-js'
import { supabase } from '../../lib/supabase'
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
  const { data, error } = await supabase.functions.invoke<{ data?: { reference: string; status: string } }>('submit-screening', {
    body: { ...payload, captchaToken },
    timeout: 12_000,
    headers: { 'Idempotency-Key': key },
  })
  if (error instanceof FunctionsHttpError) {
    if (error.context.status === 503) throw new ScreeningError(unavailable)
    const body = await error.context.json().catch(() => null)
    if (typeof body?.error?.message === 'string') {
      throw new ScreeningError(body.error.message, body.error.fieldErrors ?? {}, body.error.code === 'IDEMPOTENCY_CONFLICT')
    }
  }
  if (error || data?.data?.status !== 'submitted' || !/^PHS-SCR-\d{4}-\d+$/.test(data.data.reference)) {
    throw new ScreeningError('We could not confirm your request. Retry with the same answers.')
  }
  return data.data.reference
}

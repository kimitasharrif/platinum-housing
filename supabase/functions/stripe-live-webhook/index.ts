import { getStripeLiveRuntime } from '../_shared/stripe-runtime.ts'
import { createStripeWebhook } from '../stripe-webhook/handler.ts'

Deno.serve(createStripeWebhook(getStripeLiveRuntime()))

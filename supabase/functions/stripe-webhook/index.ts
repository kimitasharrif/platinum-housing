import { getStripeRuntime } from '../_shared/stripe-runtime.ts'
import { createStripeWebhook } from './handler.ts'

Deno.serve(createStripeWebhook(getStripeRuntime()))

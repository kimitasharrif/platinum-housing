import { getStripeLiveRuntime } from '../_shared/stripe-runtime.ts'
import { createStripeCheckout } from '../stripe-checkout/handler.ts'

Deno.serve(createStripeCheckout(getStripeLiveRuntime()))

import { getStripeRuntime } from '../_shared/stripe-runtime.ts'
import { createStripeCheckout } from './handler.ts'

Deno.serve(createStripeCheckout(getStripeRuntime()))

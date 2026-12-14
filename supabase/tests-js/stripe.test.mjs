import assert from 'node:assert/strict'
import { createHmac } from 'node:crypto'
import { test } from 'node:test'
import { checkoutParameters, checkoutUrl, readBoundedBody, stripeClient, verifyStripeSignature } from '../functions/_shared/stripe.ts'

const signedAt = 1800000000
const signingKey = 'synthetic-hmac-fixture'
const bytes = new TextEncoder().encode('{"object":"event"}')
const sign = (time, body) => createHmac('sha256', signingKey).update(time + '.').update(body).digest('hex')

test('Stripe signature binds the raw request and timestamp', async () => {
  const header = `t=${signedAt},v1=${sign(signedAt, bytes)}`
  assert.equal(await verifyStripeSignature(bytes, header, signingKey, signedAt * 1000), true)
  assert.equal(await verifyStripeSignature(bytes, header + ',v1=' + '0'.repeat(64), signingKey, signedAt * 1000), true)
  assert.equal(await verifyStripeSignature(bytes, header, signingKey, (signedAt + 301) * 1000), false)
  assert.equal(await verifyStripeSignature(Uint8Array.of(...bytes, 32), header, signingKey, signedAt * 1000), false)
  assert.equal(await verifyStripeSignature(bytes, header, 'another-fixture', signedAt * 1000), false)
})

test('bounded body rejects oversized streams', async () => {
  assert.equal(await readBoundedBody(new Request('https://example.test', { method: 'POST', body: '12345' }), 4), null)
  assert.deepEqual(await readBoundedBody(new Request('https://example.test', { method: 'POST', body: '1234' }), 4),
    new TextEncoder().encode('1234'))
})

test('checkout parameters contain only reserved server values and internal routing IDs', async () => {
  const reservation = { id: 'a5000000-0000-4000-8000-000000000001', invoice: 'a5000000-0000-4000-8000-000000000002', amount: 6300, expires: 1800003600 }
  const body = checkoutParameters(reservation, 'https://example.test')
  assert.equal(body.get('line_items[0][price_data][unit_amount]'), '6300')
  assert.equal(body.get('line_items[0][price_data][currency]'), 'usd')
  assert.equal(body.get('customer_email'), null)
  assert.equal(body.get('success_url'), 'https://example.test/portal/invoices/' + reservation.invoice + '?checkout=returned')
  assert.throws(() => checkoutParameters({ ...reservation, amount: 49 }, 'https://example.test'))
  assert.equal(checkoutUrl('https://checkout.stripe.com.evil.example/c/pay/x'), null)
  assert.equal(checkoutUrl('https://checkout.stripe.com/c/pay/x'), 'https://checkout.stripe.com/c/pay/x')
  assert.throws(() => stripeClient('unsuitable-credential'))
  const stripe = stripeClient('rk_test_fixture', async (url, init) => {
    assert.equal(url, 'https://api.stripe.com/v1/checkout/sessions')
    assert.equal(init.headers.get('Idempotency-Key'), 'checkout-' + reservation.id)
    assert.equal(init.redirect, 'error')
    return Response.json({ mode: 'payment' })
  })
  assert.deepEqual(await stripe('checkout/sessions', body, 'checkout-' + reservation.id), { mode: 'payment' })
})

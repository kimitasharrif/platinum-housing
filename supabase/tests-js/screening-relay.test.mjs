import assert from 'node:assert/strict'
import { test } from 'node:test'
import relay from '../../frontend/api/submit-screening.ts'
import { createHandler } from '../functions/submit-screening/handler.ts'
import { createRelayVerifier } from '../functions/submit-screening/relay.ts'

const origin = 'https://screening.example.test'
const input = { firstName: 'Sample', lastName: 'Applicant', email: 'screening@example.test', preference: 'email',
  priorEvictions: false, verifiableIncome: true, budgetCents: 135099, bedrooms: 1, cityOrArea: 'Sample City',
  moveTimeframe: '30_days', fundsStatus: 'partial', noticeVersion: '1.0.0', privacyAcknowledged: true, captchaToken: 'fixture' }
const key = '6b7c1eba-2686-40b7-bcac-551531173b04'

function request(address, body = JSON.stringify(input), overrides = {}) {
  const headers = new Headers({ Origin: origin, 'Content-Type': 'application/json', 'Idempotency-Key': key, ...overrides })
  if (address) headers.set('X-Vercel-Forwarded-For', address)
  return new Request(origin + '/api/submit-screening', { method: 'POST', body, headers })
}

function fixtures(t, overrides = {}) {
  const relayKey = '7b'.repeat(32)
  for (const [name, value] of Object.entries({
    PHS_SCREENING_RELAY_KEY: relayKey, VITE_SUPABASE_URL: 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co',
  })) {
    const previous = process.env[name]
    process.env[name] = value
    t.after(() => {
      if (previous === undefined) delete process.env[name]
      else process.env[name] = previous
    })
  }
  return createHandler({
    origins: new Set([origin]), noticeVersion: '1.0.0', verifyRelay: createRelayVerifier(relayKey),
    hmacKey: 'source-and-destination-test-fixture', consumeRate: async () => true, verifyCaptcha: async () => true,
    persist: async () => ({ reference: 'PHS-SCR-2026-1', status: 'submitted' }), ...overrides,
  })
}

test('Vercel relay authenticates delivery and sends a canonical fingerprint without forwarding visitor IP', async (t) => {
  const buckets = []
  const handler = fixtures(t, { consumeRate: async (bucket) => { buckets.push(bucket); return buckets.length < 3 } })
  t.mock.method(globalThis, 'fetch', async (url, init) => {
    assert.equal(url.href, 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co/functions/v1/submit-screening')
    const outgoing = new Request(url, init)
    assert.equal(outgoing.headers.get('x-forwarded-for'), null)
    assert.equal(outgoing.headers.get('x-vercel-forwarded-for'), null)
    assert.equal(outgoing.headers.get('cf-connecting-ip'), null)
    assert.match(outgoing.headers.get('x-phs-relay-source'), /^[a-f0-9]{64}$/)
    return handler(outgoing)
  })
  const receipt = await relay.fetch(request('192.0.2.20'))
  assert.equal(receipt.status, 201)
  assert.equal((await receipt.json()).data.reference, 'PHS-SCR-2026-1')
  assert.equal((await relay.fetch(request('::ffff:192.0.2.20'))).status, 201)
  const limited = await relay.fetch(request('192.0.2.20'))
  assert.equal(limited.status, 429)
  assert.equal(limited.headers.get('retry-after'), '3600')
  assert.equal(new Set(buckets).size, 1)
})

test('relay rejects unavailable attribution and oversized content before calling Supabase', async (t) => {
  fixtures(t)
  t.mock.method(globalThis, 'fetch', async () => assert.fail('No upstream request expected'))
  for (const address of [undefined, '198.51.100.999', '192.0.2.1, 192.0.2.2', 'fe80::1%3', '::', '0.0.0.0']) {
    assert.equal((await relay.fetch(request(address))).status, 503)
  }
  assert.equal((await relay.fetch(request('192.0.2.1', 'x'.repeat(16_385)))).status, 413)
  assert.equal((await relay.fetch(request('192.0.2.1', '{}', { Origin: 'https://other.example.test' }))).status, 403)
})

test('Edge accepts only authenticated deliveries and binds authorization to the submitted body', async (t) => {
  const denied = async () => assert.fail('Rejected delivery may not call business dependencies')
  const handler = fixtures(t, { accepting: false, consumeRate: denied, verifyCaptcha: denied, persist: denied })
  assert.equal((await handler(request('192.0.2.20'))).status, 403)
  t.mock.method(globalThis, 'fetch', async (url, init) => {
    const original = new Request(url, init)
    const changed = new Request(url, { ...init, body: '{}' })
    assert.equal((await handler(changed)).status, 403)
    return handler(original)
  })
  const closed = await relay.fetch(request('192.0.2.20'))
  assert.equal(closed.status, 503)
  assert.match((await closed.json()).requestId, /^[0-9a-f-]{36}$/)
})

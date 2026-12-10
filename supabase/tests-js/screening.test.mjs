import assert from 'node:assert/strict'
import { test } from 'node:test'
import { createHandler, IdempotencyConflict } from '../functions/submit-screening/handler.ts'
import { parseScreening } from '../functions/submit-screening/validation.ts'

const origin = 'http://localhost:5173'
const input = { firstName: 'Demo', lastName: 'Renter', email: 'DEMO@example.test', preference: 'email',
  priorEvictions: false, verifiableIncome: true, budgetCents: 135099, bedrooms: 1, cityOrArea: 'Sample City',
  moveTimeframe: '30_days', fundsStatus: 'partial', noticeVersion: 'fixture-1', privacyAcknowledged: true, captchaToken: 'fixture' }
const result = { reference: 'PHS-SCR-2026-1', status: 'submitted' }

function fixture(overrides = {}) {
  return createHandler({
    origins: new Set([origin]), noticeVersion: 'fixture-1', hmacKey: 'abcdefgh'.repeat(4),
    consumeRate: async () => true, verifyCaptcha: async () => true, persist: async () => result,
    ...overrides,
  })
}

function request(body = input, options = {}) {
  const { headers, ...init } = options
  return new Request('http://localhost/submit-screening', {
    method: 'POST', body: JSON.stringify(body), ...init,
    headers: { Origin: origin, 'Content-Type': 'application/json', 'Idempotency-Key': '6b7c1eba-2686-40b7-bcac-551531173b04', ...headers },
  })
}

test('validates confirmed screening fields and normalizes contact', () => {
  const parsed = parseScreening(input, 'fixture-1', '2026-12-01')
  assert.equal(parsed.payload.budgetCents, 135099)
  assert.equal(parsed.destination, 'demo@example.test')
  assert.equal(parsed.payload.priorEvictions, false)
  assert.equal('captchaToken' in parsed.payload, false)
})

test('rejects malformed money, unsupported fields, stale consent and invalid dates', () => {
  const bad = parseScreening({ ...input, budgetCents: '1350.99', noticeVersion: 'older', desiredMoveOn: '2027-02-30' }, 'fixture-1', '2026-12-01')
  assert.deepEqual(Object.keys(bad.errors).sort(), ['budgetCents', 'desiredMoveOn', 'privacyAcknowledged'])
  assert.ok(parseScreening({ ...input, prohibitedField: true }, 'fixture-1', '2026-12-01').errors.form)
})

test('enforces exact origin and allows the declared preflight', async () => {
  const handler = fixture()
  assert.equal((await handler(request(input, { headers: { Origin: 'https://example.test' } }))).status, 403)
  const preflight = await handler(new Request('http://localhost/submit-screening', { method: 'OPTIONS', headers: { Origin: origin } }))
  assert.equal(preflight.status, 204)
  assert.equal(preflight.headers.get('Access-Control-Allow-Origin'), origin)
})

test('rejects oversized bodies and invalid idempotency keys before persistence', async () => {
  const handler = fixture({ persist: async () => { assert.fail('must not persist') } })
  assert.equal((await handler(request({ ...input, notes: 'x'.repeat(16_500) }))).status, 413)
  assert.equal((await handler(request(input, { headers: { 'Idempotency-Key': 'invalid' } }))).status, 400)
})

test('applies rate checks and CAPTCHA before persistence', async () => {
  const denied = async () => { assert.fail('must not persist') }
  assert.equal((await fixture({ consumeRate: async () => false, verifyCaptcha: denied, persist: denied })(request())).status, 429)
  assert.equal((await fixture({ verifyCaptcha: async () => false, persist: denied })(request())).status, 422)
})

test('returns only a confirmed receipt and a correlation ID with stable retry hashes', async () => {
  const hashes = []
  const handler = fixture({ persist: async (payload, key, digest) => {
    hashes.push([key, digest])
    assert.equal(payload.email, 'demo@example.test')
    assert.match(key, /^[0-9a-f]{64}$/)
    return result
  } })
  const first = await handler(request())
  const retry = await handler(request({ ...input, captchaToken: 'fresh' }))
  assert.equal(first.status, 201)
  assert.equal(retry.status, 201)
  assert.deepEqual(hashes[0], hashes[1])
  const receipt = await first.json()
  assert.deepEqual(Object.keys(receipt).sort(), ['data', 'requestId'])
  assert.deepEqual(receipt.data, result)
})

test('maps conflicts and keeps persistence failures free of submitted data', async () => {
  assert.equal((await fixture({ persist: async () => { throw new IdempotencyConflict() } })(request())).status, 409)
  const failure = await fixture({ persist: async () => { throw new Error('demo@example.test') } })(request())
  assert.equal(failure.status, 503)
  assert.ok(!(await failure.text()).includes('demo@example.test'))
})

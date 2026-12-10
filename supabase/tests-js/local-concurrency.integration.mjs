import assert from 'node:assert/strict'
import { randomUUID, createHash } from 'node:crypto'
import { test } from 'node:test'
import { createHandler } from '../functions/submit-screening/handler.ts'

const url = process.env.PHS_LOCAL_TEST_URL
const key = process.env.PHS_LOCAL_TEST_KEY
if (!/^http:\/\/(?:127\.0\.0\.1|localhost):54321\/?$/.test(url ?? '') || !key) {
  throw new Error('Set PHS_LOCAL_TEST_URL and PHS_LOCAL_TEST_KEY for the disposable local Supabase stack only.')
}

const hash = (text) => createHash('sha256').update(text).digest('hex')

async function rpc(name, args) {
  const response = await fetch(new URL('/rest/v1/rpc/' + name, url), {
    method: 'POST',
    headers: { apikey: key, ...(key.startsWith('eyJ') ? { Authorization: 'Bearer ' + key } : {}), 'Content-Type': 'application/json' },
    body: JSON.stringify(args),
    signal: AbortSignal.timeout(15_000),
  })
  if (!response.ok) {
    const { code } = await response.json()
    assert.fail('Local intake returned status ' + response.status + ', SQL code ' + code)
  }
  return response.json()
}

function submit(payload, keyHash) {
  return rpc('submit_screening', { p_payload: payload, p_key_hash: keyHash, p_digest: hash(JSON.stringify(payload)), p_request_id: randomUUID() })
}

test('concurrent local intake reuses one receipt and allocates unique sequence references for distinct keys', async () => {
  const run = randomUUID()
  const payload = {
    firstName: 'Synthetic', lastName: 'Concurrency Test', email: run + '@example.test', preference: 'email',
    priorEvictions: true, verifiableIncome: false, budgetCents: 125099, bedrooms: 1,
    cityOrArea: 'Example City', moveTimeframe: '30_days', fundsStatus: 'partial',
    noticeVersion: 'automated-fixture', privacyAcknowledged: true,
  }
  const duplicateKey = hash('same-' + run)
  const repeated = await Promise.all(Array.from({ length: 5 }, () => submit(payload, duplicateKey)))
  assert.equal(new Set(repeated.map((receipt) => receipt.reference)).size, 1)
  const distinct = await Promise.all(Array.from({ length: 5 }, () => submit(payload, hash(randomUUID()))))
  const references = new Set([repeated[0].reference, ...distinct.map((receipt) => receipt.reference)])
  assert.equal(references.size, 6)
  for (const reference of references) assert.match(reference, /^PHS-SCR-\d{4}-\d+$/)
})

test('the public handler validates an intake and receives a real database receipt', async () => {
  const origin = 'http://localhost:5173'
  const handler = createHandler({
    origins: new Set([origin]), noticeVersion: 'integration-fixture', sourceHeader: 'x-synthetic-source', hmacKey: randomUUID(),
    verifyCaptcha: async (token) => token === 'synthetic-captcha-result',
    consumeRate: (source, destination) => rpc('screening_rate_limit', { p_source: source, p_destination: destination }),
    persist: (payload, keyHash, digest, requestId) => rpc('submit_screening', {
      p_payload: payload, p_key_hash: keyHash, p_digest: digest, p_request_id: requestId,
    }),
  })
  const response = await handler(new Request(origin + '/submit-screening', {
    method: 'POST', headers: { Origin: origin, 'Content-Type': 'application/json', 'Idempotency-Key': randomUUID(), 'X-Synthetic-Source': '192.0.2.20' },
    body: JSON.stringify({ firstName: 'Synthetic', lastName: 'Handler Test', email: randomUUID() + '@example.test',
      preference: 'email', priorEvictions: false, verifiableIncome: true, budgetCents: 120000, bedrooms: 1,
      cityOrArea: 'Example City', moveTimeframe: '30_days', fundsStatus: 'yes', noticeVersion: 'integration-fixture',
      privacyAcknowledged: true, captchaToken: 'synthetic-captcha-result' }),
  }))
  assert.equal(response.status, 201)
  const { data } = await response.json()
  assert.match(data.reference, /^PHS-SCR-\d{4}-\d+$/)
  assert.equal(data.status, 'submitted')
})

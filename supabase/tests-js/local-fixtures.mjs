import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { createHmac, randomUUID } from 'node:crypto'
import { createRequire } from 'node:module'

const { createClient } = createRequire(new URL('../../frontend/package.json', import.meta.url))('@supabase/supabase-js')
export const url = process.env.PHS_LOCAL_TEST_URL
const secret = process.env.PHS_LOCAL_TEST_KEY
export const publishable = process.env.PHS_LOCAL_TEST_PUBLISHABLE_KEY
if (!/^http:\/\/(?:127\.0\.0\.1|localhost):54321\/?$/.test(url ?? '') || !secret || !publishable) {
  throw new Error('Provide the disposable loopback Supabase URL and local test keys.')
}

const auth = { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false }
export const newClient = () => createClient(url, publishable, { auth })
export const operator = createClient(url, secret, { auth })

export function result(response) {
  assert.equal(response.error?.code ?? response.error?.name, undefined)
  return response.data
}

export function localSql(query) {
  return execFileSync('docker', ['exec', '-i', 'supabase_db_platinum-housing-local', 'psql', '-X', '-qAt',
    '-v', 'ON_ERROR_STOP=1', '-U', 'postgres', '-d', 'postgres'],
  { input: query, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'] }).trim()
}

export function uuid(value) {
  assert.match(value, /^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i)
  return "'" + value + "'::uuid"
}

export function provision(id, role, grant = true) {
  assert.ok(['admin','super_admin','finance_officer'].includes(role))
  localSql(`select ops.provision_staff(${uuid(id)},'${role}','Synthetic local staff',${grant});`)
}

export async function createUser(label) {
  const email = `${label}-${randomUUID()}@example.test`
  const password = 'Synthetic-' + randomUUID()
  const { user } = result(await operator.auth.admin.createUser({ email, password, email_confirm: true }))
  return { id: user.id, email, password }
}

export function totp(secret) {
  assert.match(secret, /^[A-Z2-7]+=*$/i)
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'
  let value = 0
  let size = 0
  const bytes = []
  for (const char of secret.toUpperCase().replace(/=+$/, '')) {
    value = (value << 5) | alphabet.indexOf(char)
    size += 5
    if (size >= 8) { size -= 8; bytes.push((value >>> size) & 0xff) }
  }
  const counter = Buffer.alloc(8)
  counter.writeBigUInt64BE(BigInt(Math.floor(Date.now() / 30_000)))
  const digest = createHmac('sha1', Buffer.from(bytes)).update(counter).digest()
  const offset = digest[digest.length - 1] & 15
  return String((digest.readUInt32BE(offset) & 0x7fffffff) % 1_000_000).padStart(6, '0')
}

export async function signIn(user, mfa = false) {
  const client = newClient()
  result(await client.auth.signInWithPassword({ email: user.email, password: user.password }))
  if (mfa) {
    const factor = result(await client.auth.mfa.enroll({ factorType: 'totp' }))
    result(await client.auth.mfa.challengeAndVerify({ factorId: factor.id, code: totp(factor.totp.secret) }))
  }
  return client
}

export function command(client, domain, action, id, payload, key = randomUUID()) {
  return client.rpc(domain + '_command', { p_action: action, p_id: id, p_payload: payload, p_key: key })
}

export function configureBilling() {
  localSql(`select ops.configure_billing_policy('{"termsVersion":"local-acceptance-1","termsText":"Synthetic acceptance terms for local testing.","manualMethod":"manual_transfer","paymentInstructions":"Synthetic manual payment instructions."}'::jsonb);`)
}

export function prepareInvite(customer, person) {
  return localSql(`select ops.prepare_customer_invitation(${uuid(customer)},${uuid(person)});`)
}

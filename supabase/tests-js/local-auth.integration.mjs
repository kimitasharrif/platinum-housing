import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { createHmac, randomUUID } from 'node:crypto'
import { createRequire } from 'node:module'
import { test } from 'node:test'

const { createClient } = createRequire(new URL('../../frontend/package.json', import.meta.url))('@supabase/supabase-js')
const url = process.env.PHS_LOCAL_TEST_URL
const secret = process.env.PHS_LOCAL_TEST_KEY
const publishable = process.env.PHS_LOCAL_TEST_PUBLISHABLE_KEY
if (!/^http:\/\/(?:127\.0\.0\.1|localhost):54321\/?$/.test(url ?? '') || !secret || !publishable) {
  throw new Error('Set the loopback URL and local test keys for the disposable Supabase stack only.')
}

function provision(id, role, grant = true) {
  assert.match(id, /^[a-f0-9-]{36}$/i)
  assert.ok(['admin', 'super_admin'].includes(role))
  execFileSync('docker', ['exec', 'supabase_db_platinum-housing-local', 'psql', '-X', '-q',
    '-v', 'ON_ERROR_STOP=1', '-U', 'postgres', '-d', 'postgres', '-c',
    "select ops.provision_staff('" + id + "'::uuid,'" + role + "','Synthetic Auth fixture'," + grant + ')'],
  { stdio: ['ignore', 'ignore', 'pipe'] })
}

function totp(secret) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'
  let value = 0
  let size = 0
  const bytes = []
  for (const char of secret.toUpperCase().replace(/=+$/, '')) {
    const digit = alphabet.indexOf(char)
    assert.ok(digit >= 0, 'valid Auth TOTP secret encoding')
    value = (value << 5) | digit
    size += 5
    if (size >= 8) {
      size -= 8
      bytes.push((value >>> size) & 0xff)
    }
  }
  const counter = Buffer.alloc(8)
  counter.writeBigUInt64BE(BigInt(Math.floor(Date.now() / 30_000)))
  const digest = createHmac('sha1', Buffer.from(bytes)).update(counter).digest()
  const offset = digest[digest.length - 1] & 0x0f
  return String((digest.readUInt32BE(offset) & 0x7fffffff) % 1_000_000).padStart(6, '0')
}

test('real local Auth produces AAL1/AAL2 and PostgREST immediately honors staff revocation', async () => {
  const auth = { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false }
  const operator = createClient(url, secret, { auth })
  const staff = createClient(url, publishable, { auth })
  async function createFixture() {
    const email = randomUUID() + '@example.test'
    const password = 'Fixture-1-' + randomUUID()
    const result = await operator.auth.admin.createUser({ email, password, email_confirm: true })
    assert.equal(result.error?.code, undefined, 'create synthetic Auth user')
    assert.ok(result.data.user, 'Auth user exists')
    return { id: result.data.user.id, email, password }
  }
  const [supervisor, fixture] = await Promise.all([createFixture(), createFixture()])
  provision(supervisor.id, 'super_admin')
  provision(fixture.id, 'admin')
  let revoked = false
  try {
    const login = await staff.auth.signInWithPassword({ email: fixture.email, password: fixture.password })
    assert.equal(login.error?.code, undefined, 'sign in with local GoTrue')
    const before = await staff.rpc('admin_access')
    assert.equal(before.data?.staff, true)
    assert.equal(before.data?.aal, 'aal1')
    assert.equal((await staff.rpc('admin_dashboard')).error?.code, '42501')
    const enrolled = await staff.auth.mfa.enroll({ factorType: 'totp', issuer: 'Platinum Housing Solutions test' })
    assert.equal(enrolled.error?.code, undefined, 'enroll test TOTP factor')
    const remaining = 30_000 - (Date.now() % 30_000)
    if (remaining < 2500) await new Promise((resolve) => setTimeout(resolve, remaining + 100))
    const verified = await staff.auth.mfa.challengeAndVerify({ factorId: enrolled.data.id, code: totp(enrolled.data.totp.secret) })
    assert.equal(verified.error?.code, undefined, 'verify test TOTP challenge')
    const after = await staff.rpc('admin_access')
    assert.equal(after.data?.aal, 'aal2')
    assert.ok(after.data?.permissions.includes('dashboard.read'))
    assert.equal((await staff.rpc('admin_dashboard')).error?.code, undefined, 'AAL2 reads authorized dashboard')
    provision(fixture.id, 'admin', false)
    revoked = true
    assert.equal((await staff.rpc('admin_dashboard')).error?.code, '42501', 'revocation takes effect before JWT expiry')
    const logout = await staff.auth.signOut()
    assert.equal(logout.error?.code, undefined, 'sign out of the local Auth session')
    assert.equal((await staff.auth.getSession()).data.session, null)
  } finally {
    if (!revoked) provision(fixture.id, 'admin', false)
  }
})

test('local Mailpit delivers a PKCE recovery link that resets a synthetic Auth password', { timeout: 90_000 }, async () => {
  const auth = { flowType: 'pkce', persistSession: false, autoRefreshToken: false, detectSessionInUrl: false }
  const operator = createClient(url, secret, { auth })
  const account = createClient(url, publishable, { auth })
  const email = randomUUID() + '@example.test'
  const original = 'Fixture-1-' + randomUUID()
  const replacement = 'Fixture-2-' + randomUUID()
  const created = await operator.auth.admin.createUser({ email, password: original, email_confirm: true })
  assert.equal(created.error?.code, undefined)
  try {
    const requested = await account.auth.resetPasswordForEmail(email, { redirectTo: 'http://127.0.0.1:5173/admin/reset-password' })
    assert.equal(requested.error?.code, undefined, 'request local password recovery')
    let messageId
    for (let attempt = 0; attempt < 12 && !messageId; attempt++) {
      const inbox = await fetch('http://127.0.0.1:54324/api/v1/messages', { signal: AbortSignal.timeout(3000) })
      assert.ok(inbox.ok, 'local Mailpit inbox is reachable')
      const { messages } = await inbox.json()
      messageId = messages.find((item) => item.To?.some((recipient) => recipient.Address === email))?.ID
      if (!messageId) await new Promise((resolve) => setTimeout(resolve, 350))
    }
    assert.ok(messageId, 'only the synthetic account recovery message is selected')
    const response = await fetch('http://127.0.0.1:54324/api/v1/message/' + encodeURIComponent(messageId))
    assert.ok(response.ok)
    const message = await response.json()
    const verifyUrl = (message.Text ?? '').match(/https?:\/\/[^\s<>]+\/auth\/v1\/verify\?[^\s<>]+/)?.[0]
      ?? (message.HTML ?? '').match(/href="([^"\n]+\/auth\/v1\/verify\?[^"\n]+)"/)?.[1]
    assert.ok(verifyUrl, 'recovery email contains a verification link')
    const localLink = new URL(verifyUrl.replaceAll('&amp;', '&'))
    assert.ok(['localhost', '127.0.0.1'].includes(localLink.hostname) && localLink.port === '54321')
    const verification = await fetch(localLink, { redirect: 'manual' })
    const callback = new URL(verification.headers.get('Location') ?? '/', 'http://127.0.0.1:5173')
    assert.equal(callback.origin, 'http://127.0.0.1:5173')
    assert.equal(callback.pathname, '/admin/reset-password')
    const code = callback.searchParams.get('code')
    assert.ok(code, 'local Auth issued a recovery code')
    let recovery = false
    const { data: { subscription } } = account.auth.onAuthStateChange((event) => { if (event === 'PASSWORD_RECOVERY') recovery = true })
    const exchanged = await account.auth.exchangeCodeForSession(code)
    subscription.unsubscribe()
    assert.equal(exchanged.error?.code, undefined)
    assert.ok(recovery, 'Auth emitted the recovery event used by the reset route')
    assert.equal((await account.auth.updateUser({ password: replacement })).error?.code, undefined)
    await account.auth.signOut({ scope: 'global' })
    assert.equal((await account.auth.signInWithPassword({ email, password: replacement })).error?.code, undefined)
    await account.auth.signOut()
  } finally {
    if (created.data.user) await operator.auth.admin.deleteUser(created.data.user.id)
  }
})

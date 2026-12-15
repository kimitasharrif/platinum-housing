import assert from 'node:assert/strict'
import { test } from 'node:test'
import { createStaffInvitationHandler } from '../functions/staff-invitations/handler.ts'
import { InvitationError } from '../functions/customer-invitations/handler.ts'

const origin = 'https://staff.example.test'
const id = 'd4000000-0000-4000-8000-000000000011'
const input = { request:id,profile:{ name:'Fixture',email:' STAFF@EXAMPLE.TEST ',role:'admin' } }
const request = (body = input, headers = {}) => new Request(origin+'/invite', {
  method:'POST',headers:{ Origin:origin,'Content-Type':'application/json',Authorization:'Bearer fixture',...headers },body:JSON.stringify(body),
})
const unexpected = async () => assert.fail('An unauthorized step was called')
const handler = options => createStaffInvitationHandler({
  origin,validateSession:async () => true,reserve:unexpected,dispatch:unexpected,failed:unexpected,...options,
})

test('staff invite rejects other origins, unsafe requested roles and oversized payloads before processing', async () => {
  const handle = handler({ validateSession:unexpected })
  assert.equal((await handle(request(input,{ Origin:'https://other.example.test' }))).status,403)
  assert.equal((await handle(request({ ...input,profile:{ ...input.profile,role:'super_admin' } }))).status,400)
  assert.equal((await handle(request({ ...input,profile:{ ...input.profile,name:'x'.repeat(2500) } }))).status,413)
})

test('staff invite enforces session and live permission before dispatch', async () => {
  assert.equal((await handler({ validateSession:async () => false })(request())).status,401)
  const deny = async () => { throw new InvitationError(403) }
  assert.equal((await handler({ reserve:deny })(request())).status,403)
})

test('staff invite normalizes email and dispatches only after a successful reservation', async () => {
  let dispatched = false
  const response = await handler({
    reserve:async (token,item) => {
      assert.equal(token,'fixture')
      assert.equal(item.profile.email,'staff@example.test')
      return { state:'reserved',actor:'authorized-fixture' }
    },
    dispatch:async (requestId,actor) => {
      assert.equal(requestId,id)
      assert.equal(actor,'authorized-fixture')
      dispatched = true
    },
  })(request())
  assert.equal(dispatched,true)
  assert.equal(response.status,200)
  assert.deepEqual(await response.json(),{ state:'provider_accepted' })
})

test('reuse requires affirmative confirmation and a successful authorized reservation', async () => {
  const invalid = handler({ reserve:unexpected })
  assert.equal((await invalid(request({ ...input,reuseIdentity:'true' }))).status,400)
  assert.equal((await invalid(request({ request:id,staff:id,reuseIdentity:true }))).status,400)
  const conflicting = handler({ reserve:async (_token,item) => {
    assert.equal(item.reuseIdentity,true)
    throw new InvitationError(409)
  } })
  assert.equal((await conflicting(request({ ...input,reuseIdentity:true }))).status,409)
})

test('retries do not send another email and provider rejection is surfaced', async () => {
  const existing = await handler({ reserve:async () => ({ state:'sending' }) })(request({ request:id,staff:id }))
  assert.equal(existing.status,202)
  const failure = await handler({
    reserve:async () => ({ state:'reserved',actor:'staff-fixture' }),
    dispatch:async () => { throw new Error('fixture SMTP failure') },
    failed:async (requestId,actor) => { assert.equal(requestId,id); assert.equal(actor,'staff-fixture') },
  })(request())
  assert.equal(failure.status,502)
  assert.deepEqual(await failure.json(),{ state:'delivery_failed' })
})

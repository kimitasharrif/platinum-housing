import assert from 'node:assert/strict'
import { test } from 'node:test'
import { createEmailWorker } from '../functions/send-notifications/handler.ts'

const secret = 'fixture-worker-authority'.repeat(2)
const item = { id:'a2000000-0000-4000-8000-000000000001', email:'recipient@example.test', kind:'application_landlord_decision',
  lease_token:'a2000000-0000-4000-8000-000000000002' }
const request = authorization => new Request('http://localhost/worker',{method:'POST',headers:{Authorization:authorization}})
const origin = 'https://portal.example.test'

test('email worker authorizes before claiming any queued notification', async () => {
  const fail = async () => assert.fail('Unauthorized calls may not access the queue or provider')
  const worker = createEmailWorker({workerSecret:secret,siteOrigin:origin,claim:fail,send:fail,finish:fail})
  assert.equal((await worker(request('Bearer fixture-invalid'))).status,403)
})

test('email worker sends minimal text with a stable idempotency key and handles network retry', async () => {
  const attempts = []
  const send = async input => {
    assert.equal(input.to,item.email)
    assert.equal(input.idempotencyKey,'phs-notification-'+item.id)
    assert.match(input.text,/https:\/\/portal\.example\.test\/portal\/login$/)
    assert.ok(!input.text.includes(item.id) && !input.text.includes(item.email) && !input.subject.includes('approved'))
    if (!attempts.length) throw new Error('fixture timeout')
    return {status:'sent',providerId:'fixture-receipt'}
  }
  const worker = createEmailWorker({workerSecret:secret,siteOrigin:origin,claim:async()=>[item],send,
    finish:async(finished,outcome)=>{ assert.equal(finished.lease_token,item.lease_token); attempts.push(outcome.status);return true }})
  assert.equal((await worker(request('Bearer '+secret))).status,200)
  const response=await worker(request('Bearer '+secret))
  assert.deepEqual(await response.json(),{claimed:1,finalized:1})
  assert.deepEqual(attempts,['retry','sent'])
})

test('a stale payment reminder is cancelled before provider dispatch', async () => {
  const worker = createEmailWorker({
    workerSecret: secret, siteOrigin: origin,
    claim: async () => [{ ...item, kind: 'service_offer_reminder' }],
    checkReminder: async reminder => {
      assert.equal(reminder.lease_token, item.lease_token)
      return 'cancelled'
    },
    send: async () => assert.fail('A stale reminder must never be sent'),
    finish: async () => assert.fail('The cancellation already finalized the reminder'),
  })
  const response = await worker(request('Bearer ' + secret))
  assert.deepEqual(await response.json(), { claimed: 1, finalized: 1 })
})

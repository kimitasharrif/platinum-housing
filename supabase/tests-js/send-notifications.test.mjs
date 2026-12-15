import assert from 'node:assert/strict'
import { test } from 'node:test'
import { createEmailWorker } from '../functions/send-notifications/handler.ts'
import { gmailAdapter, resendAdapter } from '../functions/send-notifications/providers.ts'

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
    assert.match(input.html,/href="https:\/\/portal\.example\.test\/portal\/login"/)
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

test('Gmail reports submission and does not retry an ambiguous SMTP timeout', async () => {
  const mail = { to:item.email,subject:'Fixture',html:'<p>Fixture</p>',text:'Fixture',idempotencyKey:'phs-notification-'+item.id }
  const accepted = gmailAdapter({ async sendMail(request) {
    assert.equal(request.from.address,'platinumhousingsolutions@gmail.com')
    assert.equal(request.text,mail.text)
    assert.equal(request.html,mail.html)
    return {accepted:[item.email]}
  } })
  assert.deepEqual(await accepted(mail),{status:'sent',providerId:mail.idempotencyKey})
  assert.deepEqual(await gmailAdapter({async sendMail(){throw Error('Lost connection')}})(mail),{status:'failed'})
  assert.deepEqual(await gmailAdapter({async sendMail(){throw {responseCode:451}}})(mail),{status:'retry'})
})

test('Resend keeps the provider idempotency key and includes both formats', async () => {
  const mail = { to:item.email,subject:'Fixture',html:'<p>Fixture</p>',text:'Fixture',idempotencyKey:'phs-notification-'+item.id }
  const send = resendAdapter('fixture','approved@example.test',async (url,request) => {
    assert.equal(url,'https://api.resend.com/emails')
    assert.equal(request.headers['Idempotency-Key'],mail.idempotencyKey)
    assert.equal(JSON.parse(request.body).html,mail.html)
    assert.equal(JSON.parse(request.body).text,mail.text)
    return Response.json({id:'provider-fixture'})
  })
  assert.deepEqual(await send(mail),{status:'sent',providerId:'provider-fixture'})
})

test('service confirmation requires a fresh guard and uses the returned recipient', async () => {
  const mail = { ...item, kind:'service_booking_confirmed' }
  let sendCount=0
  const dependencies={workerSecret:secret,siteOrigin:origin,claim:async()=>[mail],
    async send(message) {
      sendCount++
      assert.equal(message.to,'changed@example.test')
      assert.match(message.html,/The landlord makes the rental decision/)
      return {status:'sent'}
    },
    async finish(){return true},
  }
  await createEmailWorker(dependencies)(request('Bearer '+secret))
  assert.equal(sendCount,0)
  await createEmailWorker({...dependencies,checkConfirmation:async()=>({state:'current',email:'changed@example.test'})})(request('Bearer '+secret))
  assert.equal(sendCount,1)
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

import assert from 'node:assert/strict'
import { test } from 'node:test'
import { createInvitationHandler, InvitationError } from '../functions/customer-invitations/handler.ts'

const origin='https://invitation.example.test'
const input={customer:'c3000000-0000-4000-8000-000000000013',request:'c3000000-0000-4000-8000-000000000021',confirmed:true}
const request=(body=input,overrides={}) => new Request(origin+'/api',{method:'POST',
  headers:{Origin:origin,'Content-Type':'application/json',Authorization:'Bearer fixture-session',...overrides},body:JSON.stringify(body)})
const denied=async()=>assert.fail('The request must be rejected before dispatch')
const base={origin,validateSession:async()=>true,reserve:async()=>({state:'reserved',actor:'fixture'}),failed:denied,dispatch:denied}

test('invitation rejects other origins, missing auth, and client-supplied recipient addresses',async()=>{
  const handler=createInvitationHandler({...base,reserve:denied})
  assert.equal((await handler(request(input,{Origin:'https://other.example.test'}))).status,403)
  assert.equal((await handler(request(input,{Authorization:''}))).status,401)
  assert.equal((await handler(request({...input,email:'bad@example.test'}))).status,400)
})
test('invitation honors database MFA and resend rejection before privileged dispatch',async()=>{
  for(const status of [403,429]){
    const handler=createInvitationHandler({...base,reserve:async()=>{throw new InvitationError(status)}})
    assert.equal((await handler(request())).status,status)
  }
})
test('invitation returns provider acceptance without re-sending and sanitizes failures',async()=>{
  let calls=0, failed=0
  const handler=createInvitationHandler({...base,reserve:async()=>calls?{state:'provider_accepted'}:{state:'reserved',actor:'fixture'},
    dispatch:async()=>{calls++}})
  for(let i=0;i<2;i++) assert.deepEqual(await (await handler(request())).json(),{state:'provider_accepted'})
  assert.equal(calls,1)
  const broken=createInvitationHandler({...base,dispatch:async()=>{throw Error('private@example.test')},failed:async()=>{failed++}})
  const result=await broken(request())
  assert.equal(result.status,502)
  assert.deepEqual(await result.json(),{state:'delivery_failed'})
  assert.equal(failed,1)
})

test('identity review is actionable before dispatch and requires explicit confirmation',async()=>{
  const handler=createInvitationHandler({...base,reserve:async item=>{
    assert.equal(item,'fixture-session')
    return {state:'identity_review'}
  }})
  const result=await handler(request())
  assert.equal(result.status,409)
  assert.deepEqual(await result.json(),{state:'identity_review'})
  assert.equal((await handler(request({...input,reuseIdentity:'true'}))).status,400)
})

test('an uncertain submission is not marked failed or automatically retried',async()=>{
  const handler=createInvitationHandler({...base,dispatch:async()=>{ throw new InvitationError(502,'submission_unknown',true) }})
  const result=await handler(request({...input,reuseIdentity:true}))
  assert.equal(result.status,502)
  assert.deepEqual(await result.json(),{state:'submission_unknown'})
})

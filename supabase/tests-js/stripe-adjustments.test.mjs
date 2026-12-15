import assert from 'node:assert/strict'
import { test } from 'node:test'
import { adjustmentResource, normalizeAdjustment } from '../functions/stripe-webhook/adjustments.ts'

test('refund and dispute normalization require the expected canonical sandbox object', () => {
  const refund = { object:'refund',id:'re_Fixture123',amount:500,currency:'usd',livemode:false,
    status:'pending',payment_intent:'pi_Fixture123' }
  assert.deepEqual(normalizeAdjustment(refund,'refund.updated',refund.id),{ intent:refund.payment_intent,state:'pending',amount:500 })
  assert.equal(normalizeAdjustment({...refund,livemode:true},'refund.updated',refund.id),null)
  assert.equal(normalizeAdjustment({...refund,livemode:true},'refund.updated',refund.id,true)?.state,'pending')
  assert.equal(normalizeAdjustment(refund,'refund.updated',refund.id,true),null)
  assert.equal(normalizeAdjustment({...refund,livemode:undefined},'refund.updated',refund.id)?.state,'pending')
  assert.equal(normalizeAdjustment({...refund,currency:'eur'},'refund.updated',refund.id),null)
  assert.equal(normalizeAdjustment({...refund,status:'won'},'refund.updated',refund.id),null)
  assert.equal(normalizeAdjustment({...refund,amount:1.5},'refund.updated',refund.id),null)
  assert.equal(adjustmentResource('refund.created','../accounts'),null)
  const dispute = {...refund,id:'du_Fixture123',object:'dispute',status:'lost'}
  assert.deepEqual(normalizeAdjustment(dispute,'charge.dispute.closed',dispute.id),
    {intent:refund.payment_intent,state:'lost',amount:500})
})

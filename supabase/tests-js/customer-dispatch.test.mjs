import assert from 'node:assert/strict'
import { test } from 'node:test'
import { dispatchCustomerInvitation, OfferMailOutcomeUnknown } from '../functions/customer-invitations/dispatch.ts'

const target = { email: 'invitee@example.test', customer: 'fixture-customer', verified: false }

test('automatic invitations recover a marked Auth account before binding and sending', async () => {
  const actions = []
  await dispatchCustomerInvitation({
    async resolve() {
      actions.push('resolve')
      return actions.length === 1 ? target : { ...target, user: 'marked-auth-account' }
    },
    async create() { actions.push('create'); return undefined },
    async bind(user) { assert.equal(user, 'marked-auth-account'); actions.push('bind') },
    async send(contact,user) {
      assert.equal(contact.email,target.email)
      assert.equal(user,'marked-auth-account')
      actions.push('send')
    },
    async accepted() { actions.push('accepted') },
  })
  assert.deepEqual(actions,['resolve','create','resolve','bind','send','accepted'])
})

test('a failed bind never sends, and uncertain external outcomes require review', async () => {
  const deps = {
    resolve: async () => ({ ...target, user: 'marked-auth-account' }),
    create: async () => assert.fail('An existing marked account is reused'),
    bind: async () => {},
    send: async () => { throw new Error('Fixture provider timeout') },
    accepted: async () => assert.fail('A timeout is not acknowledged as submitted'),
  }
  await assert.rejects(dispatchCustomerInvitation(deps),OfferMailOutcomeUnknown)
  await assert.rejects(dispatchCustomerInvitation({
    ...deps,
    bind: async () => { throw new Error('Fixture ownership mismatch') },
    send: async () => assert.fail('No message without an authorized binding'),
  }),/ownership mismatch/)
})

import assert from 'node:assert/strict'
import { test } from 'node:test'
import { authStage, protectedDestination, staffHome } from '../src/features/admin/auth-state.ts'
import { normalizePhone, parseMoney, readScreening } from '../src/features/screening/screening.validation.ts'
import { propertyCents, propertyPayload } from '../src/features/admin/property-validation.ts'

test('property amounts preserve cents, and studio and ZIP+4 are submitted as intended', () => {
  assert.equal(propertyCents('.50'),50)
  assert.equal(propertyCents('1000.09'),100009)
  assert.throws(()=>propertyCents('0'),/Monthly rent/)
  assert.throws(()=>propertyCents('2000000',true),/Security deposit/)
  const form=new FormData()
  Object.entries({label:'Studio',address:'1 Sample Way',unit:'3',city:'Boston',region:'MA',postal:'02108-0123',
    bedrooms:'0',type:'apartment',landlord:'fixture',rent:'999.99',deposit:'0'}).forEach(([k,v])=>form.set(k,v))
  assert.deepEqual(propertyPayload(form),{ landlordId:'fixture',label:'Studio',housingType:'apartment',address:'1 Sample Way, Unit 3',
    city:'Boston',region:'MA',postalCode:'02108-0123',bedrooms:0,rentCents:99999,depositCents:0,availableOn:null,
    requirements:'',sourceUrl:'',expectedVersion:undefined })
  form.set('source','http://listings.example.test/property')
  assert.throws(()=>propertyPayload(form),/HTTPS/)
})
import { createOfferToken, hashOfferToken, offerTokenPattern } from '../src/lib/service-offer-link.ts'

test('offer token hashing accepts only 32 random bytes encoded as lowercase hex', async () => {
  const token = createOfferToken()
  assert.match(token, offerTokenPattern)
  assert.notEqual(token, createOfferToken())
  const hash = await hashOfferToken(token)
  assert.match(hash, offerTokenPattern)
  assert.notEqual(hash, token)
  assert.equal(await hashOfferToken(token), hash)
  await assert.rejects(hashOfferToken('unexpected input'))
})

test('screening transmits notice 1.0.0 only with an explicit acknowledgement', () => {
  const form = new FormData()
  for (const [key, value] of Object.entries({
    firstName: 'Local', lastName: 'Tester', email: 'tester@example.test', preference: 'email',
    priorEvictions: 'no', verifiableIncome: 'yes', budgetCents: '1250', bedrooms: '1',
    cityOrArea: 'Sample City', moveTimeframe: '30_days', fundsStatus: 'yes',
  })) form.set(key, value)
  assert.ok(readScreening(form, '1.0.0', true).errors.privacyAcknowledged)
  form.set('privacyAcknowledged', 'on')
  const { payload, errors } = readScreening(form, '1.0.0', true)
  assert.deepEqual(errors, {})
  assert.equal(payload.noticeVersion, '1.0.0')
  assert.equal(payload.privacyAcknowledged, true)
})

const staff = { staff: true, aal: 'aal2', permissions: ['dashboard.read'], displayName: 'Fixture' }

test('auth distinguishes configuration, initialization, MFA, staff grants and failures', () => {
  assert.equal(authStage(false, false, false), 'unconfigured')
  assert.equal(authStage(true, false, false), 'loading')
  assert.equal(authStage(true, true, false, staff), 'guest')
  assert.equal(authStage(true, true, true), 'loading')
  assert.equal(authStage(true, true, true, null), 'error')
  assert.equal(authStage(true, true, true, { ...staff, staff: false }), 'denied')
  assert.equal(authStage(true, true, true, { ...staff, aal: 'aal1' }), 'mfa')
  assert.equal(authStage(true, true, true, { ...staff, permissions: [] }), 'denied')
  assert.equal(authStage(true, true, true, staff), 'ready')
})

test('protected route decisions block missing permissions and require MFA', () => {
  assert.equal(protectedDestination('guest', true), '/admin/login')
  assert.equal(protectedDestination('mfa', true), '/admin/mfa')
  assert.equal(protectedDestination('ready', false), 'block')
  assert.equal(protectedDestination('ready', true), 'allow')
  assert.equal(protectedDestination('denied', true), 'block')
})

test('MFA-verified finance staff land in payments without gaining dashboard permission', () => {
  const finance = { ...staff, permissions: ['payments.record', 'payments.verify'] }
  assert.equal(authStage(true, true, true, finance), 'ready')
  assert.equal(staffHome(finance), '/admin/payments')
  assert.equal(staffHome(staff), '/admin/dashboard')
  assert.equal(protectedDestination('ready', finance.permissions.includes('dashboard.read')), 'block')
})

test('normalizes telephone and converts decimal text to integer cents', () => {
  assert.equal(normalizePhone('(202) 555-0146'), '+12025550146')
  assert.equal(normalizePhone('not a phone'), '')
  assert.equal(parseMoney('1000.09'), 100009)
  assert.ok(Number.isNaN(parseMoney('12.345')))
})

test('valid screening preserves false, studio zero, and distinguishes demo consent', () => {
  const form = new FormData()
  for (const [k, v] of Object.entries({ firstName: 'Demo', lastName: 'Renter', email: 'demo@example.test', preference: 'email',
    priorEvictions: 'no', verifiableIncome: 'yes', budgetCents: '1250.05', bedrooms: '0', cityOrArea: 'Sample City',
    moveTimeframe: '30_days', fundsStatus: 'partial' })) form.set(k, v)
  assert.ok(readScreening(form, 'notice-1', true).errors.privacyAcknowledged)
  const answer = readScreening(form, '', false)
  assert.deepEqual(answer.errors, {})
  assert.equal(answer.payload.priorEvictions, false)
  assert.equal(answer.payload.bedrooms, 0)
  assert.equal(answer.payload.budgetCents, 125005)
  form.set('bedrooms', '')
  assert.ok(readScreening(form, '', false).errors.bedrooms)
})

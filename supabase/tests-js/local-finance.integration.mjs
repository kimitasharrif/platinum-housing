import assert from 'node:assert/strict'
import { execFile } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { test } from 'node:test'
import { setTimeout } from 'node:timers/promises'
import { promisify } from 'node:util'
import { command, configureBilling, createUser, localSql, provision, result, signIn, uuid } from './local-fixtures.mjs'

async function atSameLock(table, id, rpc, calls) {
  const barrier = 'phs_finance_' + randomUUID().replaceAll('-', '_')
  const argument = `set application_name='${barrier}'; begin;
    select id from app.${table} where id=${uuid(id)} for update; select pg_sleep(4); commit;`
  const held = promisify(execFile)('docker', ['exec', 'supabase_db_platinum-housing-local', 'psql',
    '-X', '-q', '-v', 'ON_ERROR_STOP=1', '-U', 'postgres', '-d', 'postgres', '-c', argument])
  const startedBy = Date.now() + 3_000
  let results
  try {
    while (localSql(`select exists(select 1 from pg_stat_activity where application_name='${barrier}' and wait_event='PgSleep');`) !== 't') {
      assert.ok(Date.now() < startedBy, 'the synthetic row lock is in place')
      await setTimeout(50)
    }
    results = Promise.all(calls.map((call) => call()))
    const overlapBy = Date.now() + 2_500
    while (Number(localSql(`select count(*) from pg_stat_activity where wait_event_type='Lock' and position('${rpc}' in query)>0;`)) < 2) {
      assert.ok(Date.now() < overlapBy, 'both PostgREST transactions overlap at the row lock')
      await setTimeout(50)
    }
    return await results
  } finally {
    await held
    if (results) await results.catch(() => {})
  }
}

async function publishedQuote() {
  const [staffUser, financeUser, customerUser] = await Promise.all([
    createUser('quote-staff'), createUser('quote-finance'), createUser('quote-customer'),
  ])
  provision(staffUser.id, 'super_admin')
  provision(financeUser.id, 'finance_officer')
  configureBilling()
  const [staff, finance, customer] = await Promise.all([signIn(staffUser, true), signIn(financeUser, true), signIn(customerUser)])
  const customerId = randomUUID()
  const screeningId = randomUUID()
  const caseId = randomUUID()
  localSql(`
    insert into app.customers(id,first_name,last_name,email,preference)
      values(${uuid(customerId)},'Synthetic','Concurrency','${customerUser.email}','email');
    insert into app.screening_requests(id,customer_id,prior_evictions,verifiable_income,budget_cents,bedrooms,city_or_area,move_timeframe,funds_status)
      values(${uuid(screeningId)},${uuid(customerId)},false,true,120000,1,'Example City','flexible','yes');
    insert into app.housing_cases(id,screening_id,assigned_to) values(${uuid(caseId)},${uuid(screeningId)},${uuid(staffUser.id)});
  `)
  const invite = localSql(`select ops.prepare_customer_invitation(${uuid(customerId)},${uuid(customerUser.id)});`)
  result(await customer.rpc('claim_customer', { p_invitation: invite }))
  const inventory = (action, id, args) => command(staff, 'inventory', action, id, args).then(result)
  const landlord = await inventory('landlord.save', null, { displayName: 'Synthetic concurrency landlord' })
  await inventory('landlord.verify', landlord.id, { expectedVersion: 1, evidence: 'Synthetic authority' })
  const property = await inventory('property.save', null, {
    landlordId: landlord.id, label: 'Synthetic test listing', housingType: 'apartment', address: '42 Test Lane',
    city: 'Example City', region: 'DC', postalCode: '20001', bedrooms: 1, rentCents: 120000,
  })
  await inventory('property.verify', property.id, {
    expectedVersion: 1, evidence: 'Synthetic confirmation', validUntil: new Date(Date.now() + 86_400_000).toISOString(),
  })
  const match = await inventory('match.create', null, { caseId, propertyId: property.id, rationale: 'Synthetic matching' })
  await inventory('match.transition', match.id, { expectedVersion: 1, state: 'verified' })
  const { items } = result(await staff.rpc('billing_list', { p_kind: 'catalog' }))
  const base = items.find((item) => item.code === 'STUDIO_1BR')
  const draft = result(await command(staff, 'billing', 'quote.draft', null, { caseId, matchId: match.id, serviceIds: [base.id] }))
  const published = result(await command(staff, 'billing', 'quote.publish', draft.id, { expectedVersion: draft.version }))
  return { customer, staff, finance, quote: published, caseId, base }
}

test('simultaneous acceptance returns one invoice and one immutable quote and terms snapshot', async () => {
  const { customer, staff, quote, caseId, base } = await publishedQuote()
  const args = { p_quote: quote.id, p_expected_version: quote.version, p_terms_version: 'local-acceptance-1' }
  const accept = () => customer.rpc('accept_quote', args)
  const [a, b] = (await atSameLock('housing_cases', caseId, 'accept_quote', [accept, accept])).map(result)
  assert.equal(a.invoiceId, b.invoiceId)
  assert.equal(localSql(`select count(*) from app.invoices where quote_id=${uuid(quote.id)};`), '1')
  assert.equal(localSql(`select status||':'||version from app.quotes where id=${uuid(quote.id)};`), 'accepted:3')
  const rejected = await customer.rpc('accept_quote', { ...args, p_terms_version: 'different-terms' })
  assert.equal(rejected.error?.code, '40001')
  try {
    result(await command(staff, 'billing', 'catalog.update', base.id,
      { expectedUpdatedAt: base.updated_at, unitCents: base.unit_cents + 500, active: true }))
    localSql(`select ops.configure_billing_policy('{"termsVersion":"local-acceptance-2","termsText":"Later synthetic terms.","manualMethod":"manual_transfer","paymentInstructions":"Later synthetic instructions."}');`)
    const invoice = result(await customer.rpc('portal_read', { p_view: 'invoice', p_id: a.invoiceId }))
    const offer = result(await customer.rpc('portal_read', { p_view: 'quote', p_id: quote.id }))
    assert.equal(invoice.case_id, caseId)
    assert.equal(invoice.total_cents, base.unit_cents)
    assert.equal(offer.total_cents, base.unit_cents)
    assert.equal(offer.terms_version, 'local-acceptance-1')
    assert.equal(offer.terms_text, 'Synthetic acceptance terms for local testing.')
  } finally {
    localSql(`update app.service_catalog set unit_cents=${base.unit_cents} where id=${uuid(base.id)};`)
    configureBilling()
  }
})

test('concurrent duplicate receipts and over-allocation preserve the ledger and reversible balance', async () => {
  const { customer, staff, finance, quote, base } = await publishedQuote()
  const { invoiceId } = result(await customer.rpc('accept_quote', {
    p_quote: quote.id, p_expected_version: quote.version, p_terms_version: 'local-acceptance-1',
  }))
  const amountCents = Math.floor(base.unit_cents * 2 / 3)
  const receipt = 'test-' + randomUUID()
  const input = { amountCents, receivedAt: localSql('select clock_timestamp()::text;') }
  const record = (evidenceRef) => command(staff, 'billing', 'payment.record', invoiceId, { ...input, evidenceRef })
  const duplicates = await Promise.all([record(receipt), record(receipt.toUpperCase())])
  assert.equal(duplicates.filter(({ error }) => !error).length, 1)
  assert.equal(duplicates.find(({ error }) => error).error.code, '23505')
  const first = duplicates.find(({ error }) => !error).data.id
  const second = result(await record('test-' + randomUUID())).id
  const review = (client, id, decision = 'verified', expectedStatus = 'pending') =>
    command(client, 'billing', 'payment.review', id, { expectedStatus, decision, reason: 'Synthetic finance check' })
  assert.equal((await review(staff, first)).error.code, '42501')
  const reviews = await atSameLock('invoices', invoiceId, 'billing_command', [() => review(finance, first), () => review(finance, second)])
  assert.equal(reviews.filter(({ error }) => !error).length, 1)
  assert.equal(reviews.find(({ error }) => error).error.code, '23514')
  const paid = reviews.find(({ error }) => !error).data.id
  const invoice = () => customer.rpc('portal_read', { p_view: 'invoice', p_id: invoiceId }).then(result)
  const afterPayment = await invoice()
  assert.equal(afterPayment.verified_cents, amountCents)
  assert.deepEqual(afterPayment.payments.map(({ status }) => status).sort(), ['pending', 'verified'])
  assert.equal(localSql(`select count(*) from ops.audit_logs where action='payment.review' and entity_id in (${uuid(first)},${uuid(second)});`), '1')
  result(await review(finance, paid, 'reversed', 'verified'))
  assert.equal((await invoice()).verified_cents, 0)
  assert.equal(localSql(`select (verified_at is not null and reversed_at is not null and reversed_at>=verified_at)::text from app.payments where id=${uuid(paid)};`), 'true')
})

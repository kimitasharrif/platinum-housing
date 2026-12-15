import { expect, test } from '@playwright/test'
import AxeBuilder from '@axe-core/playwright'
import { randomUUID } from 'node:crypto'
import { createHandler } from '../functions/submit-screening/handler.ts'
import { configureBilling, createUser, localSql, operator, provision, result, totp, uuid } from '../tests-js/local-fixtures.mjs'

const origin = 'http://127.0.0.1:5173'
const mail = 'http://127.0.0.1:54324/api/v1'
const button = (scope, name) => scope.getByRole('button', { name, exact: true })
const dialog = (page) => page.getByRole('dialog')
const fill = (scope, name, value) => scope.getByLabel(name, { exact: true }).fill(value)
const select = (scope, name, value) => scope.getByLabel(name, { exact: true }).selectOption(value)

function localDate(date) {
  return new Date(date.getTime() - date.getTimezoneOffset() * 60_000).toISOString().slice(0, 19)
}

async function save(page, label = 'Save') {
  await button(dialog(page), label).click()
  await expect(dialog(page)).toBeHidden()
}

async function login(page, user) {
  await fill(page, 'Email address', user.email)
  await fill(page, 'Password', user.password)
  await button(page, 'Sign in').click()
}

async function staffLogin(page, user, landing = '/admin/dashboard') {
  await page.goto('/admin/login')
  await login(page, user)
  await expect(page.getByRole('heading', { name: 'Verify your sign-in' })).toBeVisible()
  await button(page, 'Set up an authenticator').click()
  const secret = await page.locator('code').textContent()
  await fill(page, 'Verification code', totp(secret))
  await button(page, 'Verify code').click()
  await expect(page).toHaveURL(landing)
}

async function newPeer(browser, page, mobile) {
  return browser.newContext({ baseURL: origin, viewport: page.viewportSize(), isMobile: mobile, hasTouch: mobile })
}

async function bindScreening(page) {
  const handler = createHandler({
    origins: new Set([origin]), noticeVersion: 'local-browser-fixture', hmacKey: randomUUID().repeat(2),
    verifyCaptcha: async (token) => token === 'local-browser-captcha',
    consumeRate: (source, destination) => operator.rpc('screening_rate_limit', { p_source: source, p_destination: destination }).then(result),
    persist: (payload, keyHash, digest, requestId) => operator.rpc('submit_screening', {
      p_payload: payload, p_key_hash: keyHash, p_digest: digest, p_request_id: requestId,
    }).then(result),
  })
  await page.route('https://challenges.cloudflare.com/turnstile/**', (route) => route.fulfill({
    contentType: 'application/javascript',
    body: "window.turnstile={render:(_node,options)=>{queueMicrotask(()=>options.callback('local-browser-captcha'));return 'fixture'},remove:()=>{}};window.platinumTurnstileReady()",
  }))
  await page.route('**/functions/v1/submit-screening', async (route) => {
    const browserRequest = route.request()
    const response = await handler(new Request(browserRequest.url(), {
      method: browserRequest.method(), headers: browserRequest.headers(), body: browserRequest.postData() ?? undefined,
    }))
    await route.fulfill({ status: response.status, headers: Object.fromEntries(response.headers), body: await response.text() })
  })
}

async function submitScreening(page, user, name, invalidFirst = false) {
  await bindScreening(page)
  await page.goto('/')
  await button(page, 'Get Pre-Screened').first().click()
  const form = dialog(page)
  if (invalidFirst) {
    await button(form, 'Submit screening request').click()
    await expect(form.getByText(/enter your first name/i).first()).toBeVisible()
  }
  await fill(form, 'First name', 'Synthetic')
  await fill(form, 'Last name', name)
  await fill(form, 'Email address', user.email)
  await select(form, 'Have you had any previous evictions?', 'no')
  await select(form, 'Do you have verifiable proof of income?', 'yes')
  await fill(form, 'Monthly rental budget ($)', '1250.00')
  await fill(form, 'How many bedrooms?', '1')
  await fill(form, 'Preferred city or area', 'Fixture City')
  await select(form, 'How soon do you want to move?', '30_days')
  await select(form, 'Do you have funds for the deposit and move-in costs?', 'partial')
  await form.locator('input[name="privacyAcknowledged"]').check()
  await button(form, 'Submit screening request').click()
  const receipt = form.getByText(/^PHS-SCR-\d{4}-\d+$/)
  await expect(receipt).toBeVisible()
  return receipt.textContent()
}

async function openCase(page, reference, staff) {
  expect(reference).toMatch(/^PHS-SCR-\d{4}-\d+$/)
  const ids = JSON.parse(localSql(`select json_build_object('id',id,'customer',customer_id) from app.screening_requests where reference='${reference}';`))
  await page.goto('/admin/screening/' + ids.id)
  await button(page, 'Begin review').click()
  await save(page)
  await button(page, 'Record review').click()
  await select(dialog(page), 'Outcome', 'case_ready')
  await fill(dialog(page), 'Private review notes (optional)', 'PRIVATE LOCAL REVIEW')
  await save(page)
  await button(page, 'Create housing case').click()
  await dialog(page).locator('select[name="assigneeId"]').selectOption(staff.id)
  await fill(dialog(page), 'Reason for opening this case', 'Synthetic manual review completed')
  await save(page)
  const caseId = localSql(`select id from app.housing_cases where screening_id=${uuid(ids.id)};`)
  await page.getByRole('link', { name: 'Open housing case', exact: true }).click()
  await expect(page).toHaveURL('/admin/cases/' + caseId)
  return { ...ids, caseId }
}

async function createOpportunity(page, caseId, suffix) {
  await page.goto('/admin/landlords')
  await button(page, 'Add landlord').click()
  const landlord = 'Local landlord ' + suffix
  await fill(dialog(page), 'Display name', landlord)
  await save(page)
  const landlordRow = page.getByRole('row').filter({ hasText: landlord })
  await button(landlordRow, 'Edit').click()
  await fill(dialog(page), 'Contact name', 'Local authority contact')
  await save(page)
  await button(landlordRow, 'Verify').click()
  await fill(dialog(page), 'Verification reference', 'PRIVATE LANDLORD EVIDENCE')
  await dialog(page).getByRole('checkbox').check()
  await save(page)

  await page.goto('/admin/properties')
  await button(page, 'Add property').click()
  const listing = 'Local property ' + suffix
  await fill(dialog(page), 'Property name', listing)
  await fill(dialog(page), 'Street address', '10 Synthetic Avenue')
  await fill(dialog(page), 'City', 'Fixture City')
  await select(dialog(page), 'State or district', 'DC')
  await fill(dialog(page), 'ZIP code', '20001')
  await fill(dialog(page), 'Bedrooms (0 for studio)', '1')
  await button(dialog(page), 'Next').click()
  await select(dialog(page), 'Select landlord', { label: landlord+' · Verified' })
  await button(dialog(page), 'Next').click()
  await fill(dialog(page), 'Monthly rent in USD', '1200.00')
  await button(dialog(page), 'Next').click()
  await save(page, 'Save property')
  const listingRow = page.getByRole('row').filter({ hasText: listing })
  await button(listingRow, 'Edit').click()
  await button(dialog(page), 'Next').click()
  await button(dialog(page), 'Next').click()
  await fill(dialog(page), 'Security deposit in USD', '100.00')
  await button(dialog(page), 'Next').click()
  await save(page, 'Save property')
  await button(listingRow, 'Verify').click()
  await fill(dialog(page), 'Verification reference', 'PRIVATE PROPERTY EVIDENCE')
  await fill(dialog(page), 'Availability verification expires', localDate(new Date(Date.now() + 86_400_000)).slice(0, 16))
  await dialog(page).getByRole('checkbox').check()
  await save(page)

  await page.goto('/admin/matches?case=' + caseId)
  await button(page, 'Propose match').click()
  await select(dialog(page), 'Verified listing', { label: listing + ' · Fixture City' })
  await fill(dialog(page), 'Private suitability rationale', 'PRIVATE MATCH RATIONALE')
  await save(page)
  const matchRow = page.getByRole('row').filter({ hasText: listing })
  await button(matchRow, 'Verify').click()
  await save(page)
  await button(matchRow, 'Present').click()
  await save(page)
  await matchRow.getByRole('link', { name: 'Quote', exact: true }).click()
  await button(page, 'Create draft').click()
  await dialog(page).getByLabel('Base service').locator('option').last().waitFor({ state: 'attached' })
  const base = await dialog(page).locator('option').filter({ hasText: /Studio/ }).getAttribute('value')
  await select(dialog(page), 'Base service', base)
  await save(page)
  await button(page, 'Publish').click()
  await save(page)
  await expect(page.getByRole('cell', { name: 'published', exact: true })).toBeVisible()
  return listing
}

async function getMail(email, subject) {
  let messageId
  await expect.poll(async () => {
    const response = await fetch(mail + '/search?query=' + encodeURIComponent('to:' + email))
    if (!response.ok) return false
    const { messages } = await response.json()
    messageId = (messages ?? []).find((message) => message.Subject?.toLowerCase() === subject.toLowerCase())?.ID
    return Boolean(messageId)
  }).toBe(true)
  const response = await fetch(mail + '/message/' + messageId)
  expect(response.ok).toBe(true)
  return response.json()
}

async function invite(page, customerPage, customerRecord, user) {
  await page.goto('/admin/customers/' + customerRecord.customer)
  await expect(page.getByRole('heading',{name:'Customer portal'})).toBeVisible()
  // This test covers existing engineering-issued invitations and portal access.
  // The ordinary staff UI never issues this legacy link.
  const id=localSql(`select ops.prepare_customer_invitation(${uuid(customerRecord.customer)},${uuid(user.id)});`)
  const link=origin+'/portal/accept-invite?invite='+id
  expect(new URL(link).origin).toBe(origin)
  expect(user.email.endsWith('@example.test')).toBe(true)
  const response = await fetch(mail + '/send', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({
    From: { Email: 'housing@example.test' }, To: [{ Email: user.email }], Subject: 'Synthetic portal invitation', Text: link,
  }) })
  expect(response.ok).toBe(true)
  const delivered = await getMail(user.email, 'Synthetic portal invitation')
  await customerPage.goto(delivered.Text.trim())
  await login(customerPage, user)
  await button(customerPage, 'Accept invitation').click()
  await expect(customerPage.getByRole('heading', { name: 'My housing cases' })).toBeVisible()
  return link
}

async function recordAndVerify(staff, finance, invoice, amount, reference) {
  await staff.goto('/admin/invoices')
  const row = staff.getByRole('row').filter({ has: staff.getByRole('cell', { name: invoice.number, exact: true }) })
  await button(row, 'Record payment').click()
  await fill(dialog(staff), 'Payment amount in USD', amount)
  await fill(dialog(staff), 'Receipt reference', reference)
  await fill(dialog(staff), 'Received at', localDate(new Date()))
  await save(staff)
  await finance.goto('/admin/payments?invoice=' + invoice.id)
  const receipt = finance.getByRole('row').filter({ hasText: reference })
  await button(receipt, 'Verify').click()
  await fill(dialog(finance), 'Review reason', 'Synthetic independent verification')
  await save(finance)
  await expect(receipt.getByRole('cell', { name: 'verified', exact: true })).toBeVisible()
}

async function expectUnavailable(page, target) {
  const response = page.waitForResponse((rpc) => rpc.url().endsWith('/rest/v1/rpc/portal_read') &&
    rpc.request().method() === 'POST' && rpc.request().postDataJSON()?.p_id === new URL(target, origin).pathname.split('/').at(-1))
  await page.goto(target)
  expect((await (await response).json()).code).toBe('P0002')
  await expect(page.getByRole('alert')).toContainText('This record is unavailable')
}

test('Release 1 screening, staff MFA, matching, billing and private customer workflow', async ({ page, browser }, info) => {
  const mobile = info.project.name === 'mobile'
  const [staff, verifier, customerA, customerB] = await Promise.all([
    createUser('browser-staff'), createUser('browser-finance'), createUser('browser-first'), createUser('browser-second'),
  ])
  provision(staff.id, 'super_admin')
  provision(verifier.id, 'finance_officer')
  configureBilling()
  const contexts = await Promise.all(Array.from({ length: 3 }, () => newPeer(browser, page, mobile)))
  const [first, second, finance] = await Promise.all(contexts.map((context) => context.newPage()))
  try {
    const firstReference = await submitScreening(first, customerA, 'First Applicant', true)
    const secondReference = await submitScreening(second, customerB, 'Second Applicant')
    await staffLogin(page, staff)
    await expect(page.getByRole('link', { name: firstReference, exact: true })).toBeVisible()
    const notices = page.locator('summary').filter({ has: page.locator('svg.lucide-bell') })
    await notices.click()
    await expect(page.getByText('New screening request', { exact: true }).first()).toBeVisible()
    const firstCase = await openCase(page, firstReference, staff)
    const secondCase = await openCase(page, secondReference, staff)
    await page.goto('/admin/cases/' + firstCase.caseId)
    await button(page, 'Add note').click()
    await fill(dialog(page), 'Private internal note', 'PRIVATE STAFF CASE NOTE')
    await save(page)
    await button(page, 'Update next step').click()
    await fill(dialog(page), 'Customer-facing next step', 'Contact the housing team to continue the verified case.')
    await save(page)

    const listing = await createOpportunity(page, firstCase.caseId, randomUUID().slice(0, 8))
    await page.goto('/admin/audit')
    await expect(page.getByRole('heading', { name: 'Audit history' })).toBeVisible()
    await expect(page.getByRole('cell', { name: 'Quotation published', exact: true }).first()).toBeVisible()
    const inviteA = await invite(page, first, firstCase, customerA)
    await invite(page, second, secondCase, customerB)
    await first.goto(inviteA)
    await expect(first.getByText(/This invitation is unavailable/)).toBeVisible()
    await expectUnavailable(second, '/portal/cases/' + firstCase.caseId)
    await expectUnavailable(first, '/portal/cases/' + secondCase.caseId)
    await first.goto('/portal/cases/' + firstCase.caseId)
    await expect(first.getByText(new RegExp(listing))).toBeVisible()
    await expect(first.getByText(/PRIVATE STAFF CASE NOTE|PRIVATE PROPERTY EVIDENCE|PRIVATE MATCH RATIONALE/)).toHaveCount(0)
    await first.getByRole('link', { name: /Quotation for/ }).click()
    const quoteUrl = first.url()
    await expectUnavailable(second, quoteUrl)
    const accept = button(first, 'Accept and issue invoice')
    await first.getByRole('checkbox', { name: /I accept the displayed/ }).check()
    await accept.click()
    await expect(first.getByRole('heading', { name: /^PHS-INV-/ })).toBeVisible()
    const issued = { id: first.url().split('/').at(-1), number: await first.getByRole('heading', { level: 1 }).textContent() }
    await expectUnavailable(second, '/portal/invoices/' + issued.id)
    await second.goto('/admin/dashboard')
    await expect(second.getByRole('heading', { name: 'Access restricted' })).toBeVisible()

    await staffLogin(finance, verifier, '/admin/payments')
    await finance.goto('/admin/dashboard')
    await expect(finance.getByRole('heading', { name: 'Access restricted' })).toBeVisible()
    await recordAndVerify(page, finance, issued, '100.00', 'partial-' + issued.id)
    await first.reload()
    await expect(first.getByText('$125.00', { exact: true })).toBeVisible()
    await recordAndVerify(page, finance, issued, '125.00', 'final-' + issued.id)
    await first.reload()
    await expect(first.getByText('$0.00', { exact: true })).toBeVisible()
    await first.getByRole('link', { name: 'Back to housing case' }).click()
    await expect(first.getByText('Contact the housing team to continue the verified case.')).toBeVisible()
    await first.getByRole('link', { name: 'My housing cases', exact: true }).click()
    await expect(first.getByRole('link', { name: 'Payment verified' })).toBeVisible()
    await expect(first.getByRole('link', { name: 'Invoice available' })).toBeVisible()
    await button(first, 'Mark read').last().click()

    const audit = await new AxeBuilder({ page: first }).withTags(['wcag2a','wcag2aa','wcag21a','wcag21aa']).analyze()
    expect(audit.violations.map(({ id, nodes }) => ({ id, selectors: nodes.map((node) => node.target) }))).toEqual([])
    for (const tested of [page, first, finance]) {
      expect(await tested.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true)
    }
    await button(first, 'Sign out').click()
    await expect(first.getByRole('heading', { name: 'Customer portal sign-in' })).toBeVisible()
    await second.goto('/portal')
    await button(second, 'Sign out').click()
    await expect(second.getByRole('heading', { name: 'Customer portal sign-in' })).toBeVisible()
    await page.locator('summary').filter({ hasText: mobile ? 'Account' : 'Synthetic local staff' }).click()
    await button(page, 'Sign out').click()
    await expect(page.getByRole('heading', { name: 'Administration portal' })).toBeVisible()
  } finally {
    await Promise.all(contexts.map((context) => context.close()))
  }
})

test('customer recovers the password through local Mailpit and the real portal callback', async ({ page }) => {
  const customer = await createUser('browser-recovery')
  await page.goto('/portal/login')
  await button(page, 'Forgot password?').click()
  await fill(page, 'Email address', customer.email)
  await button(page, 'Send reset email').click()
  const message = await getMail(customer.email, 'Reset Your Password')
  const verification = new URL(message.HTML.match(/href="([^"]+)"/)[1].replaceAll('&amp;', '&'))
  expect(['localhost', '127.0.0.1']).toContain(verification.hostname)
  expect(verification.port).toBe('54321')
  await page.goto(verification.href)
  await expect(page.getByRole('heading', { name: 'Choose a new password' })).toBeVisible()
  const password = 'Synthetic-recovered-' + randomUUID()
  await fill(page, 'New password', password)
  await button(page, 'Update password').click()
  await expect(page.getByText('Password updated.')).toBeVisible()
  await page.getByRole('link', { name: 'Sign in', exact: true }).click()
  await login(page, { ...customer, password })
  await expect(page.getByText(/An invitation is required/)).toBeVisible()
  await button(page, 'Sign out').click()
  await expect(page.getByRole('heading', { name: 'Customer portal sign-in' })).toBeVisible()
})

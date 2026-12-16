import { test, expect } from '@playwright/test'

const screening='ea000000-0000-4000-8000-000000000011'
const customer='ea000000-0000-4000-8000-000000000012'
const base='ea000000-0000-4000-8000-000000000014'
const housing='ea000000-0000-4000-8000-000000000015'
const quote='ea000000-0000-4000-8000-000000000016'
const invoice='ea000000-0000-4000-8000-000000000017'
const portalOrigin='http://127.0.0.1:54321/**'
const paymentBlockers=['offer_policy_disabled','billing_policy_missing','refund_terms_missing']
const row={screening_id:screening,reference:'PHS-SCR-FIXTURE',screening_status:'submitted',case_id:null,
  quote_id:null,invoice_id:null,availability:'pending_review',stage:'pending_review',invitation:'not_invited',
  expires_at:null,total_cents:null,verified_cents:0,checkout_state:null,payment_open:false,
  housing_type:'studio',bedrooms:1,budget_cents:150000,base_code:'STUDIO_1BR',services:[]}

async function fixtureSession(page) {
  await page.addInitScript(() => localStorage.setItem('sb-127-auth-token',JSON.stringify({
    access_token:'synthetic',refresh_token:'synthetic',expires_at:Math.floor(Date.now()/1000)+3600,
    user:{id:'synthetic',email:'operator@example.test'},
  })))
}

for (const entry of ['Screening','Customers']) for (const destination of ['Payment','Invitation']) {
test(`Express approval from ${entry} prepares ${destination} while payable publication is paused`, async ({page}) => {
  test.skip(process.env.VITE_EXPRESS_HOUSING!=='true','Express UI is disabled in this test build')
  await fixtureSession(page)
  const approvals=[]
  const publications=[]
  await page.route(portalOrigin,route=>{
    const path=new URL(route.request().url()).pathname
    if(path.endsWith('/admin_access')) return route.fulfill({json:{staff:true,aal:'aal2',permissions:[
      'screening.read','screening.review','cases.manage','quotes.manage','customers.manage','customers.invite']}})
    if(path.endsWith('/staff_directory')) return route.fulfill({json:[]})
    if(path.endsWith('/get_screening')) return route.fulfill({json:{id:screening,reference:'PHS-SCR-FIXTURE',status:'submitted',
      submitted_at:new Date().toISOString(),version:1,budget_cents:150000,customer:{id:customer,first_name:'Sample',last_name:'Customer',
        email:'customer@example.test',preference:'email'},reviews:[],activity:[]}})
    if(path.endsWith('/express_price_review')) return route.fulfill({json:{row,approvalReady:false,approvalBlockers:paymentBlockers,
      services:[{id:base,label:'Studio service',code:'STUDIO_1BR',kind:'base',cents:22500}]}})
    if(path.endsWith('/express_customer_management')) return route.fulfill({json:row})
    if(path.endsWith('/property_directory')) throw new Error('Express approval must not load property inventory')
    if(path.endsWith('/express_prepare_catalog')) {
      approvals.push(route.request().postDataJSON())
      return route.fulfill({json:{caseId:housing,quoteId:quote,availability:'available'}})
    }
    if(path.endsWith('/billing_list')) return route.fulfill({json:{items:[{
      id:quote,case_id:housing,case_reference:'PHS-CAS-FIXTURE',status:publications.length?'quotation_published':'draft',
      offer_kind:'catalog',eligible:true,publication_eligible:publications.length===0,
      approval_blockers:paymentBlockers,total_cents:20000,version:1,opportunity:'Catalog housing assistance',
    }],nextCursor:null}})
    if(path.endsWith('/publish_quotation')) {
      publications.push(route.request().postDataJSON())
      return route.fulfill({json:{id:quote,status:'quotation_published',version:2}})
    }
    if(path.endsWith('/get_customer')) return route.fulfill({json:{id:customer,first_name:'Sample',last_name:'Customer',email:'customer@example.test',
      status:'provisional',preference:'email',updated_at:new Date().toISOString(),notes:[],activity:[],screenings:[],cases:[{id:housing,reference:'PHS-CAS-FIXTURE',status:'open'}]}})
    if(path.endsWith('/customer_invitation_manage')) return route.fulfill({json:{account:'unlinked',state:'not_invited',history:[],emailVerified:false}})
    return route.fulfill({status:403,json:{}})
  })
  await page.goto(entry==='Screening' ? `/admin/screening/${screening}` : `/admin/customers/${customer}`)
  await page.getByRole('button',{name:'Review service availability'}).click()
  const dialog=page.getByRole('dialog')
  await expect(dialog.getByLabel('Base service')).toHaveCount(0)
  await expect(dialog.getByText('Set service availability to Available.')).toBeVisible()
  await dialog.getByLabel('Service availability').selectOption('available')
  await expect(dialog.getByLabel('Base service')).toHaveValue(base)
  await expect(dialog.getByText('$225.00',{exact:true}).first()).toBeVisible()
  await expect(dialog.getByLabel('Verified housing opportunity')).toHaveCount(0)
  await expect(dialog.getByLabel('How did you confirm availability?')).toHaveCount(0)
  await expect(dialog.getByRole('button',{name:'Save Decision'})).toBeEnabled()
  await expect(dialog.getByRole('button',{name:'Approve & Proceed to Payment'})).toBeEnabled()
  await dialog.getByLabel('Discount',{exact:true}).selectOption('fixed')
  await dialog.getByLabel('Discount amount in USD').fill('25.00')
  await dialog.getByLabel('Discount reason').fill('Fixture discount')
  await expect(dialog.getByText('$200.00',{exact:true})).toBeVisible()
  if (destination==='Invitation') {
    await dialog.getByRole('button',{name:'Approve & Invite Customer'}).click()
    await expect(page).toHaveURL(new RegExp(`inviteCase=${housing}`))
    await expect(dialog.getByLabel('Related housing case')).toHaveValue(housing)
    if (process.env.VITE_CUSTOMER_INVITATIONS!=='true') await expect(dialog.getByRole('button',{name:'Send invitation'})).toBeDisabled()
  } else {
    await dialog.getByRole('button',{name:'Approve & Proceed to Payment'}).click()
    await expect(page).toHaveURL(new RegExp(`/admin/quotes\\?case=${housing}$`))
    await expect(page.getByText(/Screening approved and non-payable quotation prepared/)).toBeVisible()
    await expect(page.getByRole('button',{name:'Publish Quotation',exact:true})).toBeEnabled()
    await expect(page.getByText('The billing policy needs approved refund conditions.')).toHaveCount(0)
    await page.getByRole('button',{name:'Publish Quotation',exact:true}).click()
    await dialog.getByRole('button',{name:'Publish Quotation',exact:true}).click()
    await expect(page.getByText('Published quotation',{exact:true})).toBeVisible()
    await expect(page.getByRole('button',{name:'Activate payments'})).toBeDisabled()
    expect(publications[0]).toMatchObject({p_quote:quote,p_version:1})
  }
  expect(approvals[0]).toMatchObject({p_screening:screening,p_availability:'available',p_prepare:true,p_services:[base],
    p_discount_kind:'fixed',p_discount_value:2500,p_discount_reason:'Fixture discount'})
  expect(approvals[0]).not.toHaveProperty('p_property')
  expect(approvals[0]).not.toHaveProperty('amount')
})
}

test('paused publication links the supervisor to billing setup while both preparation actions stay available', async ({page}) => {
  test.skip(process.env.VITE_EXPRESS_HOUSING!=='true','Express UI is disabled in this test build')
  await fixtureSession(page)
  const blockers=['offer_policy_disabled','billing_policy_missing','refund_terms_missing']
  const writes=[]
  await page.route(portalOrigin,route=>{
    const path=new URL(route.request().url()).pathname
    if(path.endsWith('/admin_access')) return route.fulfill({json:{staff:true,aal:'aal2',permissions:[
      'screening.read','screening.review','cases.manage','quotes.manage','settings.manage','staff.manage','customers.manage','customers.invite']}})
    if(path.endsWith('/get_screening')) return route.fulfill({json:{id:screening,reference:'PHS-SCR-FIXTURE',status:'submitted',
      submitted_at:new Date().toISOString(),version:1,budget_cents:150000,customer:{id:customer,first_name:'Sample',last_name:'Customer'},
      reviews:[],activity:[]}})
    if(path.endsWith('/express_price_review')) return route.fulfill({json:{row,approvalReady:false,approvalBlockers:blockers,
      services:[{id:base,label:'Studio service',code:'STUDIO_1BR',kind:'base',cents:22500}]}})
    if(path.endsWith('/read_admin_settings')) return route.fulfill({json:{settings:[],catalog:[]}})
    if(path.endsWith('/service_offer_settings')) return route.fulfill({json:{revision:'fixture-revision',enabled:writes.length>0,
      termsVersion:writes[0]?.p_policy.termsVersion??null,billing:writes[0]?.p_policy??null,blockers:writes.length?[]:blockers,
      validityHours:72,depositKind:'none',depositValue:0,liveCheckoutEnabled:false}})
    if(path.endsWith('/approve_service_offer_settings')) {
      writes.push(route.request().postDataJSON())
      return route.fulfill({json:{enabled:true,termsVersion:'fixture-v1'}})
    }
    return route.fulfill({status:403,json:{}})
  })
  await page.goto(`/admin/screening/${screening}`)
  await page.getByRole('button',{name:'Review service availability'}).click()
  const dialog=page.getByRole('dialog')
  await dialog.getByLabel('Service availability').selectOption('available')
  await expect(dialog.getByLabel('Base service')).toHaveValue(base)
  await expect(dialog.getByRole('button',{name:'Approve & Proceed to Payment'})).toBeEnabled()
  await expect(dialog.getByRole('button',{name:'Approve & Invite Customer'})).toBeEnabled()
  await expect(dialog.getByText('Service offer approval is switched off.')).toBeVisible()
  await expect(dialog.getByText('The billing policy needs approved refund conditions.')).toBeVisible()
  await dialog.getByRole('link',{name:'Open payment configuration'}).click()
  await expect(page).toHaveURL(/\/admin\/settings#service-offer-policy$/)
  await page.getByRole('button',{name:'Review terms and enable offers'}).click()
  await dialog.getByLabel('Terms version').fill('fixture-v1')
  await dialog.getByLabel('Service terms',{exact:true}).fill('Fixture service terms')
  await dialog.getByLabel('Refund conditions',{exact:true}).fill('Fixture refund conditions')
  await dialog.getByLabel('Authorized manual payment method').selectOption('manual_transfer')
  await dialog.getByLabel('Manual payment instructions',{exact:true}).fill('Fixture payment instructions')
  await dialog.getByLabel('Enable payment activation using this version.').check()
  await dialog.getByLabel('I approve these service terms, refund conditions and payment settings for customer offers.').check()
  await dialog.getByRole('button',{name:'Approve and save policy'}).click()
  const policy=page.getByRole('region',{name:'Service offer approval'})
  await expect(policy.getByText('Ready',{exact:true})).toBeVisible()
  await expect(policy.getByText('Off',{exact:true})).toBeVisible()
  expect(writes[0]).toMatchObject({p_enable:true,p_confirmed:true,p_expected_revision:'fixture-revision',
    p_policy:{termsVersion:'fixture-v1',refundTerms:'Fixture refund conditions'}})
})

test('the customer sees draft pricing without a Pay Now action or admin settings', async ({page}) => {
  test.skip(process.env.VITE_EXPRESS_HOUSING!=='true','Express UI is disabled in this test build')
  await fixtureSession(page)
  await page.route(portalOrigin,route=>{
    const path=new URL(route.request().url()).pathname
    if(path.endsWith('/account_workspace')) return route.fulfill({json:'customer'})
    if(path.endsWith('/express_customer_summary')) return route.fulfill({json:{...row,case_id:housing,quote_id:quote,total_cents:20000,
      availability:'available',stage:'prepared',payment_status:'pending_configuration',original_cents:22500,discount_cents:2500,
      services:[{label:'Studio service',kind:'base',cents:22500}],receipts:[]}})
    return route.fulfill({status:403,json:{}})
  })
  await page.goto('/portal')
  await expect(page.getByText('Payment Pending Configuration',{exact:true})).toBeVisible()
  for (const amount of ['$225.00','$25.00','$200.00']) await expect(page.getByText(amount,{exact:true})).toBeVisible()
  await expect(page.getByRole('link',{name:'Pay Now'})).toHaveCount(0)
  await expect(page.getByRole('link',{name:'Open payment configuration'})).toHaveCount(0)
})

test('the customer can open a published quotation before payment activation', async ({page}) => {
  test.skip(process.env.VITE_EXPRESS_HOUSING!=='true','Express UI is disabled in this test build')
  await fixtureSession(page)
  await page.route(portalOrigin,route=>{
    const path=new URL(route.request().url()).pathname
    if(path.endsWith('/account_workspace')) return route.fulfill({json:'customer'})
    if(path.endsWith('/express_customer_summary')) return route.fulfill({json:{...row,case_id:housing,quote_id:quote,total_cents:20000,
      availability:'available',stage:'quotation_published',payment_status:'pending_configuration',original_cents:22500,discount_cents:2500,
      services:[{label:'Studio service',kind:'base',cents:22500}],receipts:[]}})
    if(path.endsWith('/portal_read')) return route.fulfill({json:{id:quote,case_id:housing,status:'quotation_published',total_cents:20000,
      original_cents:22500,discount_cents:2500,items:[{label:'Studio service',line_cents:22500}],
      terms_text:null,expires_at:null,can_accept:false,invoice_id:null}})
    return route.fulfill({status:403,json:{}})
  })
  await page.goto('/portal')
  await page.getByRole('link',{name:'View published quotation'}).click()
  await expect(page.getByRole('heading',{name:'Service quotation'})).toBeVisible()
  await expect(page.getByText('Published quotation',{exact:true})).toBeVisible()
  await expect(page.getByText('$25.00',{exact:true})).toBeVisible()
  await expect(page.getByText('$200.00',{exact:true})).toBeVisible()
  await expect(page.getByText('Payment is not yet available.',{exact:false})).toBeVisible()
  await expect(page.getByRole('link',{name:'Pay Now'})).toHaveCount(0)
  await expect(page.getByRole('button',{name:'Accept and issue invoice'})).toHaveCount(0)
})

test('a manual payment report carries evidence, stays pending, and exposes receipts only after verification', async ({page}) => {
  await fixtureSession(page)
  const submissions=[]
  let verified=false
  await page.route(portalOrigin,route=>{
    const path=new URL(route.request().url()).pathname
    if(path.endsWith('/account_workspace')) return route.fulfill({json:'customer'})
    if(path.endsWith('/service_invoice_details')) return route.fulfill({json:{depositRemaining:0,checkoutState:null,paymentOpen:true,booking:null}})
    if(path.endsWith('/portal_read')) return route.fulfill({json:{id:invoice,case_id:housing,number:'PHS-INV-MANUAL',
      status:verified?'part_paid':'unpaid',total_cents:22500,verified_cents:verified?10000:0,
      manual_method:'manual_transfer',payment_instructions:'Use the approved fixture transfer instructions.',items:[],
      payments:submissions.length?[{id:quote,amount_cents:10000,status:verified?'verified':'pending',
        received_at:'2026-12-16T00:00:00Z',source:'manual',reference:'TEST-TRANSFER-25'}]:[]}})
    if(path.endsWith('/submit_manual_payment')) {
      submissions.push(route.request().postDataJSON())
      return route.fulfill({json:{id:quote,status:'pending'}})
    }
    return route.fulfill({status:403,json:{}})
  })
  await page.goto(`/portal/invoices/${invoice}`)
  await page.getByText('Manual payment options',{exact:true}).click()
  await expect(page.getByText('Use the approved fixture transfer instructions.')).toBeVisible()
  await page.getByLabel('Payment reference').fill('TEST-TRANSFER-25')
  await page.getByLabel('Payment amount in USD').fill('100')
  await page.getByLabel('When you paid').fill('2026-12-16T00:00')
  await page.getByLabel('Transaction details').fill('Fixture customer payment details')
  await page.getByLabel('Payment screenshot').setInputFiles({name:'fixture.png',mimeType:'image/png',
    buffer:Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+kvX8AAAAASUVORK5CYII=','base64')})
  await page.getByRole('button',{name:'Submit for verification'}).click()
  await expect(page.getByText('Payment reported. The balance changes after independent review.')).toBeVisible()
  await expect(page.getByText('Reference TEST-TRANSFER-25')).toBeVisible()
  await expect(page.getByText('Available to report $125.00')).toBeVisible()
  await expect(page.getByRole('button',{name:'Download payment receipt'})).toHaveCount(0)
  expect(submissions[0]).toMatchObject({p_invoice:invoice,p_amount_cents:10000,p_reference:'TEST-TRANSFER-25',p_media_type:'image/png'})
  expect(submissions[0].p_attachment).toMatch(/^iVBOR/)
  verified=true
  await page.reload()
  await expect(page.getByRole('button',{name:'Download payment receipt'})).toBeVisible()
  await expect(page.getByText('$125.00',{exact:true})).toBeVisible()
})

test('online Checkout is primary and submits the invoice identifier without an amount', async ({page}) => {
  test.skip(process.env.VITE_STRIPE_SANDBOX!=='true','Sandbox client switch is off')
  await fixtureSession(page)
  let ready=false
  const calls=[]
  await page.route('https://checkout.stripe.com/**',route=>route.fulfill({body:'Fixture hosted Checkout'}))
  await page.route(portalOrigin,route=>{
    const path=new URL(route.request().url()).pathname
    if(path.endsWith('/account_workspace')) return route.fulfill({json:'customer'})
    if(path.endsWith('/portal_read')) return route.fulfill({json:{id:invoice,case_id:housing,number:'PHS-INV-ONLINE',
      status:'part_paid',total_cents:22500,verified_cents:5000,manual_method:null,payment_instructions:null,items:[],payments:[]}})
    if(path.endsWith('/service_invoice_details')) return route.fulfill({json:{paymentOpen:true,
      stripeSandboxReady:ready,stripeLiveReady:false,checkoutState:'none',depositRemaining:0,booking:null}})
    if(path.endsWith('/stripe-checkout')) {
      calls.push(route.request().postDataJSON())
      return route.fulfill({json:{url:'https://checkout.stripe.com/c/pay/fixture'}})
    }
    return route.fulfill({status:403,json:{}})
  })
  await page.goto(`/portal/invoices/${invoice}?checkout=cancelled`)
  await expect(page.getByRole('region',{name:'Online payment'})).toBeVisible()
  await expect(page.getByText('Online payments are unavailable for this invoice. Check again later.')).toBeVisible()
  await expect(page.getByText(/You left checkout/)).toBeVisible()
  await expect(page.getByText('Manual payment options',{exact:true})).toHaveCount(0)
  ready=true
  await page.getByRole('button',{name:'Refresh payment status'}).click()
  await page.getByRole('button',{name:'Pay $175.00 Now',exact:true}).click()
  await expect(page).toHaveURL('https://checkout.stripe.com/c/pay/fixture')
  expect(calls).toEqual([{invoice,kind:'balance'}])
})

test('finance reviews the submitted evidence through the existing independent review action', async ({page}) => {
  await fixtureSession(page)
  const writes=[]
  await page.route(portalOrigin,route=>{
    const path=new URL(route.request().url()).pathname
    if(path.endsWith('/admin_access')) return route.fulfill({json:{staff:true,aal:'aal2',permissions:['payments.verify']}})
    if(path.endsWith('/billing_list')) return route.fulfill({json:{nextCursor:null,items:[{id:quote,invoice_id:invoice,
      invoice_number:'PHS-INV-MANUAL',evidence_ref:'TEST-TRANSFER-25',amount_cents:10000,received_at:'2026-12-16T00:00:00Z',
      status:writes.length?'verified':'pending',source:'manual',recorded_by_you:false}]}})
    if(path.endsWith('/review_manual_payment_evidence')) return route.fulfill({json:{note:'Fixture transaction proof',
      mediaType:'image/png',attachment:'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+kvX8AAAAASUVORK5CYII='}})
    if(path.endsWith('/billing_command')) {
      writes.push(route.request().postDataJSON())
      return route.fulfill({json:{status:'verified'}})
    }
    return route.fulfill({status:403,json:{}})
  })
  await page.goto(`/admin/payments?invoice=${invoice}`)
  await page.getByRole('button',{name:'Verify',exact:true}).click()
  const dialog=page.getByRole('dialog')
  await expect(dialog.getByText('Fixture transaction proof')).toBeVisible()
  await expect(dialog.getByRole('button',{name:'Download submitted screenshot'})).toBeEnabled()
  await dialog.getByLabel('Review reason').fill('Independently confirmed against fixture settlement')
  await dialog.getByRole('button',{name:'Save',exact:true}).click()
  await expect(page.getByRole('button',{name:'Download payment receipt'})).toBeVisible()
  expect(writes[0]).toMatchObject({p_action:'payment.review',p_id:quote,p_payload:{decision:'verified',expectedStatus:'pending'}})
})

test('the public customer OTP flow requests an existing account and handles cooldown neutrally', async ({page}) => {
  test.skip(process.env.VITE_CUSTOMER_OTP!=='true','OTP delivery is disabled in this test build')
  const requests=[]
  await page.route(portalOrigin,route=>{
    const path=new URL(route.request().url()).pathname
    if(path.endsWith('/auth/v1/otp')) {
      requests.push(route.request().postDataJSON())
      return route.fulfill({status:429,json:{code:'over_email_send_rate_limit',msg:'Rate limit'}})
    }
    if(path.endsWith('/auth/v1/verify')) {
      requests.push(route.request().postDataJSON())
      return route.fulfill({status:400,json:{code:'otp_expired',msg:'Use a new code'}})
    }
    return route.fulfill({status:403,json:{}})
  })
  await page.goto('/')
  const login=page.getByRole('link',{name:'Customer Login'})
  if (!await login.count()) await page.getByRole('button',{name:'Open menu'}).click()
  await login.click()
  await page.getByLabel('Email address').fill('customer@example.test')
  await page.getByRole('button',{name:'Send verification code'}).click()
  await expect(page.getByRole('status')).toContainText('If this address can sign in')
  await expect(page.getByRole('button',{name:/Resend code in/})).toBeDisabled()
  await page.getByLabel('Verification code').fill('123456')
  await page.getByRole('button',{name:'Sign in',exact:true}).click()
  await expect(page.getByRole('alert')).toContainText('This code could not be verified')
  expect(requests[0]).toMatchObject({email:'customer@example.test',create_user:false})
  expect(requests[1]).toMatchObject({email:'customer@example.test',token:'123456',type:'email'})
})

test('My Account shows the authorized service balance and keeps the invoice payment flow', async ({page}) => {
  test.skip(process.env.VITE_EXPRESS_HOUSING!=='true','Express UI is disabled in this test build')
  await fixtureSession(page)
  await page.route(portalOrigin,route=>{
    const path=new URL(route.request().url()).pathname
    if(path.endsWith('/account_workspace')) return route.fulfill({json:'customer'})
    if(path.endsWith('/express_customer_summary')) return route.fulfill({json:{...row,case_id:housing,quote_id:quote,invoice_id:invoice,
      availability:'available',payment_status:'partially_paid',original_cents:25000,discount_cents:2500,
      total_cents:22500,verified_cents:5000,payment_open:true,stage:'partially_paid',checkout_state:'expired',
      services:[{label:'Studio service',kind:'base',cents:22500}],receipts:[]}})
    return route.fulfill({status:403,json:{}})
  })
  await page.goto('/')
  const menu=page.getByRole('button',{name:'Open menu'})
  if (await menu.isVisible()) await menu.click()
  await page.getByRole('link',{name:'My Account'}).click()
  await expect(page.getByRole('heading',{name:'My housing assistance'})).toBeVisible()
  await expect(page.getByText('Partially Paid',{exact:true}).first()).toBeVisible()
  await expect(page.getByText('$25.00',{exact:true})).toBeVisible()
  await expect(page.getByText('$175.00',{exact:true})).toBeVisible()
  await expect(page.getByRole('link',{name:'Pay Now'})).toHaveAttribute('href',`/portal/invoices/${invoice}`)
  await expect(page.getByText(/previous checkout expired/)).toBeVisible()
})

test('accepted customer activation resumes the Express offer directly', async ({page}) => {
  test.skip(process.env.VITE_EXPRESS_HOUSING!=='true','Express UI is disabled in this test build')
  await fixtureSession(page)
  await page.route(portalOrigin,route=>{
    const path=new URL(route.request().url()).pathname
    if(path.endsWith('/customer_portal_activate')) return route.fulfill({json:{state:'accepted'}})
    if(path.endsWith('/customer_activation_destination')) return route.fulfill({json:{caseId:housing,quoteId:quote}})
    if(path.endsWith('/account_workspace')) return route.fulfill({json:'customer'})
    return route.fulfill({status:403,json:{}})
  })
  await page.goto('/portal/activate')
  await page.getByRole('button',{name:'Verify invitation'}).click()
  await page.getByRole('button',{name:'Open the portal'}).click()
  await expect(page).toHaveURL(new RegExp(`/portal/quotes/${quote}$`))
})

test('customer records separate the rental budget from the discounted service fee', async ({page}) => {
  test.skip(process.env.VITE_EXPRESS_HOUSING!=='true','Express UI is disabled in this test build')
  await fixtureSession(page)
  await page.route(portalOrigin,route=>{
    const path=new URL(route.request().url()).pathname
    if(path.endsWith('/admin_access')) return route.fulfill({json:{staff:true,aal:'aal2',permissions:['customers.manage']}})
    if(path.endsWith('/list_express_customers')) return route.fulfill({json:{nextCursor:null,items:[{
      id:customer,first_name:'Sample',last_name:'Customer',express:{...row,quote_id:quote,stage:'approved',
        availability:'available',approved_housing_type:'Studio service',total_cents:20000,original_cents:22500,discount_cents:2500},
    }]}})
    return route.fulfill({status:403,json:{}})
  })
  await page.goto('/admin/customers')
  await expect(page.getByRole('link',{name:'Sample Customer'})).toBeVisible()
  await expect(page.getByText('$200.00',{exact:true}).first()).toBeVisible()
  await expect(page.getByText('Monthly rental budget',{exact:true})).toBeHidden()
  await page.getByText('More',{exact:true}).click()
  await expect(page.getByText('$1,500.00',{exact:true})).toBeVisible()
  await expect(page.getByText('$225.00',{exact:true})).toBeVisible()
  await expect(page.getByText('$25.00',{exact:true})).toBeVisible()
})

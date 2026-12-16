import { test, expect } from '@playwright/test'

const screening='ea000000-0000-4000-8000-000000000011'
const customer='ea000000-0000-4000-8000-000000000012'
const base='ea000000-0000-4000-8000-000000000014'
const housing='ea000000-0000-4000-8000-000000000015'
const quote='ea000000-0000-4000-8000-000000000016'
const invoice='ea000000-0000-4000-8000-000000000017'
const portalOrigin='http://127.0.0.1:54321/**'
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

test('Express approval uses the preselected catalog service and opens a case-selected invitation preview without a property', async ({page}) => {
  test.skip(process.env.VITE_EXPRESS_HOUSING!=='true','Express UI is disabled in this test build')
  await fixtureSession(page)
  const approvals=[]
  await page.route(portalOrigin,route=>{
    const path=new URL(route.request().url()).pathname
    if(path.endsWith('/admin_access')) return route.fulfill({json:{staff:true,aal:'aal2',permissions:[
      'screening.read','screening.review','cases.manage','quotes.manage','customers.manage','customers.invite']}})
    if(path.endsWith('/staff_directory')) return route.fulfill({json:[]})
    if(path.endsWith('/get_screening')) return route.fulfill({json:{id:screening,reference:'PHS-SCR-FIXTURE',status:'submitted',
      submitted_at:new Date().toISOString(),version:1,budget_cents:150000,customer:{id:customer,first_name:'Sample',last_name:'Customer',
        email:'customer@example.test',preference:'email'},reviews:[],activity:[]}})
    if(path.endsWith('/express_price_review')) return route.fulfill({json:{row,approvalReady:true,services:[{id:base,label:'Studio service',code:'STUDIO_1BR',kind:'base',cents:22500}]}})
    if(path.endsWith('/property_directory')) throw new Error('Express approval must not load property inventory')
    if(path.endsWith('/express_catalog_command')) {
      approvals.push(route.request().postDataJSON())
      return route.fulfill({json:{caseId:housing,quoteId:quote,availability:'available'}})
    }
    if(path.endsWith('/get_customer')) return route.fulfill({json:{id:customer,first_name:'Sample',last_name:'Customer',email:'customer@example.test',
      status:'provisional',preference:'email',updated_at:new Date().toISOString(),notes:[],activity:[],screenings:[],cases:[{id:housing,reference:'PHS-CAS-FIXTURE',status:'open'}]}})
    if(path.endsWith('/customer_invitation_manage')) return route.fulfill({json:{account:'unlinked',state:'not_invited',history:[],emailVerified:false}})
    return route.fulfill({status:403,json:{}})
  })
  await page.goto(`/admin/screening/${screening}`)
  await page.getByRole('button',{name:'Review service availability'}).click()
  const dialog=page.getByRole('dialog')
  await expect(dialog.getByLabel('Base service')).toHaveCount(0)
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
  await dialog.getByRole('button',{name:'Approve & Invite Customer'}).click()
  await expect(page).toHaveURL(new RegExp(`inviteCase=${housing}`))
  await expect(dialog.getByLabel('Related housing case')).toHaveValue(housing)
  expect(approvals[0]).toMatchObject({p_screening:screening,p_availability:'available',p_approve:true,p_services:[base],
    p_discount_kind:'fixed',p_discount_value:2500,p_discount_reason:'Fixture discount'})
  expect(approvals[0]).not.toHaveProperty('p_property')
  expect(approvals[0]).not.toHaveProperty('amount')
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

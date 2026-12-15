import { test, expect } from '@playwright/test'

const customer='aa000000-0000-4000-8000-000000000011'
const landlord='aa000000-0000-4000-8000-000000000012'
const property='aa000000-0000-4000-8000-000000000013'
const caseId='aa000000-0000-4000-8000-000000000014'

test.beforeEach(async ({page}) => {
  await page.addInitScript(() => localStorage.setItem('sb-127-auth-token',JSON.stringify({
    access_token:'synthetic',refresh_token:'synthetic',expires_at:Math.floor(Date.now()/1000)+3600,
    user:{id:'synthetic',email:'operator@example.test'},
  })))
})

test('sign-in shows accurate workspace access for roleless, pending, and customer accounts', async ({page}) => {
  let workspace = 'unassigned'
  await page.route('http://127.0.0.1:54321/**',route=>{
    const path = new URL(route.request().url()).pathname
    if (path.endsWith('/admin_access')) return route.fulfill({json:{staff:false,aal:'aal1',permissions:[]}})
    if (path.endsWith('/account_workspace')) return route.fulfill({json:workspace})
    return route.fulfill({status:403,json:{}})
  })
  await page.goto('/admin/login')
  await expect(page.getByRole('heading',{name:'No staff role assigned'})).toBeVisible()
  workspace = 'staff_verify_email'
  await page.reload()
  await expect(page.getByRole('heading',{name:'Verify your staff email'})).toBeVisible()
  workspace = 'staff_suspended'
  await page.reload()
  await expect(page.getByRole('heading',{name:'Staff account suspended'})).toBeVisible()
  workspace = 'customer'
  await page.reload()
  await expect(page).toHaveURL(/\/portal$/)
})

test('terminal automation failures appear in the staff inbox with operational links', async ({page}) => {
  const notices = ['service_job_failed','offer_invitation_failed','business_email_failed'].map((kind,index) => ({
    id: 'notice-'+index, kind, created_at: new Date().toISOString(), read_at: null, entity_id: null,
  }))
  await page.route('http://127.0.0.1:54321/**',route=>{
    const path = new URL(route.request().url()).pathname
    if(path.endsWith('/admin_access')) return route.fulfill({json:{staff:true,aal:'aal2',permissions:['inventory.manage','screening.read']}})
    if(path.endsWith('/read_notifications')) return route.fulfill({json:{unread:notices.length,items:notices}})
    if(path.endsWith('/property_directory')) return route.fulfill({json:{items:[],counts:{total:0,verified:0,candidate:0,expired:0,unavailable:0}}})
    return route.fulfill({status:403,json:{}})
  })
  await page.goto('/admin/properties')
  await page.getByLabel('Notifications, 3 unread').click()
  await expect(page.getByText('Service automation job needs review')).toBeVisible()
  await expect(page.getByText('Automatic customer invitation needs review')).toBeVisible()
  await expect(page.getByText('Business email delivery needs review')).toBeVisible()
  await expect(page.getByRole('link',{name:'Open settings'})).toHaveAttribute('href','/admin/settings')
  await expect(page.getByRole('link',{name:'View request'})).toHaveCount(0)
})

test('ordinary customer invitations use the scoped direct form', async ({page}) => {
  const sent=[]
  const sendingEnabled=process.env.VITE_CUSTOMER_INVITATIONS==='true'
  await page.route('http://127.0.0.1:54321/**',route=>{
    const path=new URL(route.request().url()).pathname
    if(path.endsWith('/admin_access')) return route.fulfill({json:{
      staff:true,aal:'aal2',permissions:['customers.manage','customers.invite','staff.manage','settings.manage'],
    }})
    if(path.endsWith('/get_customer')) return route.fulfill({json:{
      id:customer,first_name:'Sample',last_name:'Customer',email:'customer@example.test',status:'provisional',
      preference:'email',updated_at:new Date().toISOString(),notes:[],activity:[],screenings:[],
      cases:[{id:caseId,reference:'PHS-CAS-FIXTURE',status:'open'}],
    }})
    if(path.endsWith('/customer_invitation_manage')) return route.fulfill({json:{
      account:'unlinked',emailVerified:false,state:'not_invited',history:[],
    }})
    if(path.endsWith('/functions/v1/customer-invitations')){
      sent.push(route.request().postDataJSON())
      return route.fulfill({json:{state:'provider_accepted'}})
    }
    if(path.endsWith('/prepare_customer_invite')) sent.push(path)
    return route.fulfill({status:403,json:{}})
  })
  await page.goto('/admin/customers/'+customer)
  if(!sendingEnabled) await expect(page.getByText('Customer invitation delivery is paused.',{exact:false})).toBeVisible()
  await page.getByRole('button',{name:'Invite customer',exact:true}).click()
  const dialog=page.getByRole('dialog')
  await expect(dialog.getByText('customer@example.test',{exact:true})).toBeVisible()
  await expect(dialog.getByLabel('Related housing case')).toContainText('PHS-CAS-FIXTURE')
  const send=dialog.getByRole('button',{name:'Send invitation'})
  if(!sendingEnabled){
    await expect(dialog.getByRole('link',{name:'Open integration settings'})).toBeVisible()
    await expect(send).toBeDisabled()
    expect(sent).toEqual([])
  } else {
    await dialog.getByLabel('Related housing case').selectOption(caseId)
    await dialog.getByRole('checkbox').check()
    await send.click()
    await expect(page.getByRole('status').filter({hasText:'Invitation accepted for sending'})).toBeVisible()
    expect(sent).toHaveLength(1)
    expect(sent[0]).toEqual({customer,caseId,confirmed:true,request:expect.any(String)})
  }
  await expect(page.getByLabel(/Auth user UUID/i)).toHaveCount(0)
})

test('identity review refreshes status and preserves the selected case for explicit reuse', async ({page}) => {
  test.skip(process.env.VITE_CUSTOMER_INVITATIONS!=='true','The direct sending gate is paused for this build')
  const requests=[]
  let reads=0
  await page.route('http://127.0.0.1:54321/**',route=>{
    const path=new URL(route.request().url()).pathname
    if(path.endsWith('/admin_access')) return route.fulfill({json:{staff:true,aal:'aal2',permissions:['customers.manage','customers.invite']}})
    if(path.endsWith('/get_customer')) return route.fulfill({json:{id:customer,first_name:'Sample',last_name:'Customer',
      email:'customer@example.test',status:'provisional',preference:'email',updated_at:new Date().toISOString(),notes:[],activity:[],screenings:[],
      cases:[{id:caseId,reference:'PHS-CAS-FIXTURE',status:'open'}]}})
    if(path.endsWith('/customer_invitation_manage')) {
      reads++
      return route.fulfill({json:{account:'unlinked',emailVerified:false,state:'not_invited',history:[]}})
    }
    if(path.endsWith('/functions/v1/customer-invitations')) {
      requests.push(route.request().postDataJSON())
      if(requests.length===1) return route.fulfill({status:409,json:{state:'identity_review'}})
      return route.fulfill({json:{state:'provider_accepted'}})
    }
    return route.fulfill({status:403,json:{}})
  })
  await page.goto('/admin/customers/'+customer)
  await page.getByRole('button',{name:'Invite customer',exact:true}).click()
  const dialog=page.getByRole('dialog')
  await dialog.getByLabel('Related housing case').selectOption(caseId)
  const confirmed=dialog.getByRole('checkbox',{name:/confirmed the customer/})
  await confirmed.check()
  expect((await confirmed.boundingBox()).width).toBeLessThan(24)
  await dialog.getByRole('button',{name:'Send invitation'}).click()
  await expect(dialog.getByRole('alert')).toContainText('An eligible sign-in account already uses this email')
  await expect.poll(()=>reads).toBeGreaterThan(1)
  await expect(confirmed).toBeChecked()
  await expect(dialog.getByLabel('Related housing case')).toHaveValue(caseId)
  await dialog.getByRole('checkbox',{name:/confirmed that the existing/}).check()
  await dialog.getByRole('button',{name:'Send invitation'}).click()
  await expect(dialog).toBeHidden()
  expect(requests[1]).toMatchObject({caseId,reuseIdentity:true,confirmed:true})
  expect(requests[0].request).not.toBe(requests[1].request)
})

test('property wizard registers and selects a landlord while retaining studio and ZIP data', async ({page}) => {
  const commands=[]
  let writes=0
  await page.route('http://127.0.0.1:54321/**',route=>{
    const path=new URL(route.request().url()).pathname
    if(path.endsWith('/admin_access')) return route.fulfill({json:{staff:true,aal:'aal2',permissions:['inventory.manage']}})
    if(path.endsWith('/inventory_list')) return route.fulfill({json:{items:[]}})
    if(path.endsWith('/property_directory')) return route.fulfill({json:{items:[],counts:{total:0,verified:0,candidate:0,expired:0,unavailable:0}}})
    if(path.endsWith('/inventory_command')){
      const command=route.request().postDataJSON()
      commands.push(command)
      if(command.p_action==='landlord.save') return route.fulfill({json:{id:landlord,version:1}})
      writes++
      if(writes===1) return route.fulfill({status:409,json:{code:'40001',message:'VERSION_CONFLICT'}})
      return route.fulfill({json:{id:property,version:1}})
    }
    return route.fulfill({status:403,json:{}})
  })
  await page.goto('/admin/properties')
  await page.getByRole('button',{name:'Add property'}).click()
  const dialog=page.getByRole('dialog')
  await dialog.getByLabel('Property name').fill('Studio fixture')
  await dialog.getByLabel('Street address').fill('10 Sample Way')
  await dialog.getByLabel('Unit number (optional)').fill('A')
  await dialog.getByLabel('City',{exact:true}).fill('Boston')
  await dialog.getByLabel('State or district').selectOption('MA')
  await dialog.getByLabel('ZIP code').fill('02108-0123')
  await dialog.getByLabel('Bedrooms (0 for studio)').fill('0')
  await dialog.getByRole('button',{name:'Next',exact:true}).click()
  await dialog.getByRole('button',{name:'Register new landlord'}).click()
  await dialog.getByLabel('Landlord or company name').fill('Fixture owner')
  await dialog.getByRole('button',{name:'Save and select landlord'}).click()
  await expect(dialog.getByLabel('Select landlord')).toHaveValue(landlord)
  await dialog.getByRole('button',{name:'Next',exact:true}).click()
  await dialog.getByLabel('Monthly rent in USD').fill('1200.09')
  await dialog.getByLabel('Security deposit in USD').fill('0')
  await dialog.getByRole('button',{name:'Next',exact:true}).click()
  await expect(dialog.getByText(/10 Sample Way, Unit A.*02108-0123/)).toBeVisible()
  await dialog.getByRole('button',{name:'Save property'}).click()
  await expect(dialog.getByRole('alert')).toContainText('record changed')
  await dialog.getByRole('button',{name:'Save property'}).click()
  await expect(dialog).toBeHidden()
  expect(commands[1].p_key).toBe(commands[2].p_key)
  expect(commands[2].p_payload).toMatchObject({
    landlordId:landlord,bedrooms:0,postalCode:'02108-0123',rentCents:120009,depositCents:0,availableOn:null,
  })
})

test('property directory filters and edits a listing tied to an existing landlord', async ({page}) => {
  const requests=[]
  const record={id:property,label:'Existing property',landlord_id:landlord,landlord:'Existing landlord',housing_type:'apartment',
    address_line:'10 Test Avenue',city:'Boston',region:'MA',postal_code:'02108',bedrooms:0,rent_cents:120000,
    deposit_cents:null,available_on:null,requirements_summary:null,source_url:null,state:'candidate',version:2,valid_until:null,eligible:false}
  await page.route('http://127.0.0.1:54321/**',route=>{
    const path=new URL(route.request().url()).pathname
    if(path.endsWith('/admin_access')) return route.fulfill({json:{staff:true,aal:'aal2',permissions:['inventory.manage']}})
    if(path.endsWith('/inventory_list')) return route.fulfill({json:{items:[{id:landlord,display_name:'Existing landlord',verified_at:null}]}})
    if(path.endsWith('/property_directory')){
      requests.push(route.request().postDataJSON())
      return route.fulfill({json:{items:[record],counts:{total:1,verified:0,candidate:1,expired:0,unavailable:0}}})
    }
    if(path.endsWith('/inventory_command')){
      requests.push(route.request().postDataJSON())
      return route.fulfill({json:{id:property,version:3}})
    }
    return route.fulfill({status:403,json:{}})
  })
  await page.goto('/admin/properties')
  await page.getByLabel('City',{exact:true}).fill('Boston')
  await page.getByRole('button',{name:'Apply property filters'}).click()
  await expect.poll(()=>requests.some(request=>request.p_filters?.city==='Boston')).toBe(true)
  await page.getByRole('button',{name:'Edit',exact:true}).click()
  const dialog=page.getByRole('dialog')
  await expect(dialog.getByLabel('ZIP code')).toHaveValue('02108')
  await dialog.getByRole('button',{name:'Next',exact:true}).click()
  await expect(dialog.getByLabel('Select landlord')).toHaveValue(landlord)
  await dialog.getByRole('button',{name:'Next',exact:true}).click()
  await dialog.getByLabel('Security deposit in USD').fill('250.50')
  await dialog.getByRole('button',{name:'Next',exact:true}).click()
  await dialog.getByRole('button',{name:'Save property'}).click()
  await expect(dialog).toBeHidden()
  expect(requests.find(request=>request.p_action==='property.save')).toMatchObject({
    p_id:property,p_payload:{landlordId:landlord,depositCents:25050,expectedVersion:2},
  })
})

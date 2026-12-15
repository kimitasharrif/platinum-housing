begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions;
select plan(80);

insert into auth.users(id,email,email_confirmed_at) values
  ('f0700000-0000-4000-8000-000000000001','commerce-staff@example.test',now()),
  ('f0700000-0000-4000-8000-000000000002','commerce-finance@example.test',now()),
  ('f0700000-0000-4000-8000-000000000003','commerce-a@example.test',now()),
  ('f0700000-0000-4000-8000-000000000004','commerce-b@example.test',now());
select ops.provision_staff('f0700000-0000-4000-8000-000000000001','super_admin','Commerce staff fixture',true);
select ops.provision_staff('f0700000-0000-4000-8000-000000000002','finance_officer','Commerce reviewer fixture',true);
insert into app.customers(id,first_name,last_name,email,preference) values
  ('f0700000-0000-4000-8000-000000000011','Customer','A','commerce-a@example.test','email'),
  ('f0700000-0000-4000-8000-000000000012','Customer','B','commerce-b@example.test','email');
insert into app.screening_requests(id,customer_id,prior_evictions,verifiable_income,budget_cents,bedrooms,city_or_area,move_timeframe,funds_status)
values ('f0700000-0000-4000-8000-000000000021','f0700000-0000-4000-8000-000000000011',false,true,100000,1,'Example City','flexible','yes'),
  ('f0700000-0000-4000-8000-000000000022','f0700000-0000-4000-8000-000000000012',false,true,100000,1,'Example City','flexible','yes');
insert into app.housing_cases(id,screening_id,assigned_to,next_step) values
  ('f0700000-0000-4000-8000-000000000031','f0700000-0000-4000-8000-000000000021','f0700000-0000-4000-8000-000000000001','Paid fixture instructions'),
  ('f0700000-0000-4000-8000-000000000032','f0700000-0000-4000-8000-000000000022','f0700000-0000-4000-8000-000000000001',null);
create temporary table commerce_fixture(a_invite uuid,b_invite uuid,invoice uuid,quote_payload jsonb,catalog_id uuid,catalog_updated_at timestamptz);
grant all on commerce_fixture to authenticated;
insert into commerce_fixture(a_invite,b_invite,quote_payload)
values (ops.prepare_customer_invitation('f0700000-0000-4000-8000-000000000011','f0700000-0000-4000-8000-000000000003'),
  ops.prepare_customer_invitation('f0700000-0000-4000-8000-000000000012','f0700000-0000-4000-8000-000000000004'),
  jsonb_build_object('caseId','f0700000-0000-4000-8000-000000000031','matchId','f0700000-0000-4000-8000-000000000043',
    'serviceIds',(select jsonb_agg(id order by code) from app.service_catalog where code in ('STUDIO_1BR','EVICTION_ASSISTANCE'))));
update commerce_fixture f set catalog_id=c.id,catalog_updated_at=c.updated_at from app.service_catalog c where c.code='STUDIO_1BR';

set local role authenticated;
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000003","aal":"aal1"}',true);
select throws_ok($$select public.claim_customer((select b_invite from commerce_fixture))$$,'P0002',null,'wrong Auth identity cannot claim invitation');
select is(public.claim_customer((select a_invite from commerce_fixture))->>'customerId',
  'f0700000-0000-4000-8000-000000000011','invitation binds the intended verified identity');
select throws_ok($$select public.claim_customer((select a_invite from commerce_fixture))$$,
  'P0002',null,'claimed invitation cannot be reused');
reset role;
update app.customer_invitations set created_at=now()-interval '2 days',expires_at=now()-interval '1 day'
  where id=(select b_invite from commerce_fixture);
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000004","aal":"aal1"}',true);
select throws_ok($$select public.claim_customer((select b_invite from commerce_fixture))$$,
  'P0002',null,'expired invitation is rejected');
reset role;
update commerce_fixture set b_invite=ops.prepare_customer_invitation('f0700000-0000-4000-8000-000000000012','f0700000-0000-4000-8000-000000000004');
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000004","aal":"aal1"}',true);
select is(public.claim_customer((select b_invite from commerce_fixture))->>'customerId',
  'f0700000-0000-4000-8000-000000000012','second identity binds its own customer');
select throws_ok($$select public.portal_read('case','f0700000-0000-4000-8000-000000000031')$$,'P0002',null,'wrong customer cannot read another case');
select throws_ok($$select id from app.housing_matches$$,'42501',null,'browser users cannot read raw matching tables');
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000001","aal":"aal1"}',true);
select throws_ok($$select public.inventory_list('landlords')$$,'42501',null,'inventory requires AAL2');
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000001","aal":"aal2"}',true);
select lives_ok($$select public.inventory_command('landlord.save',null,'{"displayName":"Commerce fixture landlord"}','f0700000-0000-4000-8000-000000000041')$$,'staff saves landlord');
select is(public.inventory_command('landlord.save',null,'{"displayName":"Commerce fixture landlord"}','f0700000-0000-4000-8000-000000000041')->>'version',
  '1','landlord creation retry replays prior result');
select throws_ok($$select public.inventory_command('landlord.save',null,'{"displayName":"Changed"}','f0700000-0000-4000-8000-000000000041')$$,
  '23505','IDEMPOTENCY_CONFLICT','changed inventory retry is rejected');
select lives_ok($$select public.inventory_command('landlord.save','f0700000-0000-4000-8000-000000000041',
  '{"expectedVersion":1,"displayName":"Updated fixture landlord","state":"active"}',gen_random_uuid())$$,'staff updates landlord');
select lives_ok($$select public.inventory_command('landlord.verify','f0700000-0000-4000-8000-000000000041',
  '{"expectedVersion":2,"evidence":"Synthetic authority confirmation"}',gen_random_uuid())$$,'staff verifies landlord authority');
select lives_ok($$select public.inventory_command('property.save',null,'{"landlordId":"f0700000-0000-4000-8000-000000000041","label":"Commerce fixture unit","housingType":"apartment","address":"123 Test Way","city":"Example City","region":"DC","postalCode":"20001","bedrooms":1,"rentCents":100000}','f0700000-0000-4000-8000-000000000042')$$,'staff saves a property');
select lives_ok($$select public.inventory_command('property.save','f0700000-0000-4000-8000-000000000042',
  '{"expectedVersion":1,"landlordId":"f0700000-0000-4000-8000-000000000041","label":"Updated fixture unit","housingType":"apartment","address":"123 Test Way","city":"Example City","region":"DC","postalCode":"20001","bedrooms":1,"rentCents":100000}',gen_random_uuid())$$,'staff updates a property');
select lives_ok($$select public.inventory_command('match.create',null,'{"caseId":"f0700000-0000-4000-8000-000000000031","propertyId":"f0700000-0000-4000-8000-000000000042","rationale":"Private fixture rationale"}','f0700000-0000-4000-8000-000000000043')$$,'staff proposes a match');
select throws_ok($$select public.billing_command('quote.draft',null,(select quote_payload from commerce_fixture),gen_random_uuid())$$,
  '23514',null,'unverified match cannot create a quotation');
select lives_ok($$select public.inventory_command('property.verify','f0700000-0000-4000-8000-000000000042',
  jsonb_build_object('expectedVersion',2,'validUntil',now()+interval '12 hours','evidence','test confirmation'),gen_random_uuid())$$,'property availability verified');
select lives_ok($$select public.inventory_command('match.transition','f0700000-0000-4000-8000-000000000043','{"expectedVersion":1,"state":"verified"}',gen_random_uuid())$$,'match verified');
select is(jsonb_array_length(public.property_directory('{"city":"Example City","region":"DC","state":"verified"}')->'items'),
  1,'directory returns matching verified listings');
select is(jsonb_array_length(public.property_directory('{"bedrooms":20}')->'items'),0,'property filters run before pagination');
select is(public.property_directory('{}',null,'f0700000-0000-4000-8000-000000000042')->'matches'->0->>'id',
  'f0700000-0000-4000-8000-000000000043','scoped staff see related matches');
select throws_ok($$select public.prepare_customer_invite(null,null)$$,'42501',null,'ordinary staff cannot execute legacy invitation provisioning');
select lives_ok($$select public.inventory_command('match.transition','f0700000-0000-4000-8000-000000000043','{"expectedVersion":2,"state":"presented"}',gen_random_uuid())$$,'current match presented');
select throws_ok($$select public.billing_command('quote.draft',null,(select quote_payload || '{"caseId":"f0700000-0000-4000-8000-000000000032"}' from commerce_fixture),gen_random_uuid())$$,
  '23514',null,'wrong case cannot quote the match');
select lives_ok($$select public.billing_command('quote.draft',null,(select quote_payload from commerce_fixture),'f0700000-0000-4000-8000-000000000044')$$,'staff prepares a valid draft');
select throws_ok($$select public.billing_command('quote.publish','f0700000-0000-4000-8000-000000000044','{"expectedVersion":1}',gen_random_uuid())$$,
  '23514','Approved billing policy required','publication requires approved terms and methods');

select throws_ok($$select ops.configure_billing_policy('{}')$$,'42501',null,'browser staff cannot invoke operator policy configuration');
reset role;
select ops.configure_billing_policy(
  '{"termsVersion":"terms-test","termsText":"Local fixture terms","manualMethod":"manual_transfer","paymentInstructions":"Local fixture payment instructions"}');
select throws_ok($$select ops.configure_billing_policy(
  '{"termsVersion":"terms-test","termsText":"Changed fixture terms","manualMethod":"manual_transfer","paymentInstructions":"Local fixture payment instructions"}')$$,
  '23514',null,'approved terms versions cannot be overwritten');
select is((select count(*) from ops.audit_logs where entity_id='f0700000-0000-4000-8000-000000000041'
  and action in ('landlord.save','landlord.verify')),3::bigint,'landlord audit retains creation, edit and verification');
set local role authenticated;
select throws_ok($$select public.admin_command('settings.update',null,
  '{"expectedVersion":1,"code":"billing_policy","value":{"termsVersion":"other","termsText":"Different terms","manualMethod":"other_method","paymentInstructions":"Other instructions"}}',gen_random_uuid())$$,
  '40001',null,'staff settings endpoint cannot replace approved billing terms');
select lives_ok($$select public.billing_command('quote.publish','f0700000-0000-4000-8000-000000000044','{"expectedVersion":1}',gen_random_uuid())$$,'staff publishes with approved terms and current prices');
select is((public.billing_list('quotes')->'items'->0->>'total_cents')::bigint,30000::bigint,'staff quotation uses exact USD cents');
select lives_ok($$select public.billing_command('catalog.update',(select catalog_id from commerce_fixture),
  jsonb_build_object('expectedUpdatedAt',(select catalog_updated_at from commerce_fixture),'unitCents',27000,'active',true),gen_random_uuid())$$,'catalog price can change for future offers');
select is((public.billing_list('quotes')->'items'->0->>'total_cents')::bigint,30000::bigint,'published quote keeps its original price');
select lives_ok($$select public.inventory_command('property.withdraw','f0700000-0000-4000-8000-000000000042',
  '{"expectedVersion":3}',gen_random_uuid())$$,'staff marks an unavailable listing');
select throws_ok($$select public.billing_command('quote.draft',null,(select quote_payload from commerce_fixture),gen_random_uuid())$$,
  '23514',null,'a withdrawn listing cannot authorize another draft');
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000003","aal":"aal1"}',true);
select throws_ok($$select public.accept_quote('f0700000-0000-4000-8000-000000000044',2,'terms-test')$$,
  '23514',null,'stale opportunity cannot be accepted');
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000001","aal":"aal2"}',true);
select lives_ok($$select public.inventory_command('property.verify','f0700000-0000-4000-8000-000000000042',
  jsonb_build_object('expectedVersion',4,'validUntil',now()+interval '12 hours','evidence','re-checked listing'),gen_random_uuid())$$,'staff rechecks the listing');
select lives_ok($$select public.inventory_command('match.transition','f0700000-0000-4000-8000-000000000043',
  '{"expectedVersion":3,"state":"verified"}',gen_random_uuid())$$,'staff re-verifies the match');
select lives_ok($$select public.inventory_command('match.transition','f0700000-0000-4000-8000-000000000043',
  '{"expectedVersion":4,"state":"presented"}',gen_random_uuid())$$,'staff shares the current opportunity again');

set local role authenticated;
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000004","aal":"aal1"}',true);
select throws_ok($$select public.accept_quote('f0700000-0000-4000-8000-000000000044',2,'terms-test')$$,'P0002',null,'another customer cannot accept offer');
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000003","aal":"aal1"}',true);
select is(jsonb_array_length(public.portal_read('case','f0700000-0000-4000-8000-000000000031')->'opportunities'),1,'customer sees only presented opportunity projection');
select ok(not ((public.portal_read('case','f0700000-0000-4000-8000-000000000031')->'opportunities'->0)
  ?| array['rationale','address_line','source_url','landlord_id','verified_by']), 'customer projection excludes private listing information');
update commerce_fixture set invoice=(public.accept_quote('f0700000-0000-4000-8000-000000000044',2,'terms-test')->>'invoiceId')::uuid;
select is((public.accept_quote('f0700000-0000-4000-8000-000000000044',2,'terms-test')->>'invoiceId')::uuid,
  (select invoice from commerce_fixture),'consecutive acceptance retries return the same invoice');
select is((select count(*) from jsonb_array_elements(public.portal_read('summary')->'notifications') item
  where item->>'kind'='invoice_issued'),1::bigint,'acceptance retry emits one invoice notice');
select is(public.portal_read('invoice',(select invoice from commerce_fixture))->>'total_cents','30000','customer sees issued snapshot');
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000004","aal":"aal1"}',true);
select throws_ok($$select public.portal_read('invoice',(select invoice from commerce_fixture))$$,'P0002',null,'another customer cannot read the invoice');

select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000001","aal":"aal2"}',true);
select lives_ok($$select public.billing_command('payment.record',(select invoice from commerce_fixture),
  jsonb_build_object('amountCents',10000,'evidenceRef','receipt-test','receivedAt',now()),'f0700000-0000-4000-8000-000000000045')$$,'staff records pending payment');
select is(public.billing_command('payment.record',(select invoice from commerce_fixture),
  jsonb_build_object('amountCents',10000,'evidenceRef','receipt-test','receivedAt',now()),
  'f0700000-0000-4000-8000-000000000045')->>'status','pending','identical payment retry returns the original result');
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000003","aal":"aal1"}',true);
select is(public.portal_read('invoice',(select invoice from commerce_fixture))->>'status','unpaid','pending receipt does not reduce balance');
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000001","aal":"aal2"}',true);
select throws_ok($$select public.billing_command('payment.record',(select invoice from commerce_fixture),
  jsonb_build_object('amountCents',10000,'evidenceRef','RECEIPT-TEST','receivedAt',now()),gen_random_uuid())$$,
  '23505',null,'receipt cannot be recorded twice with different casing');
select throws_ok($$select public.billing_command('payment.review','f0700000-0000-4000-8000-000000000045',
  '{"expectedStatus":"pending","decision":"verified","reason":"fixture"}',gen_random_uuid())$$,'42501',null,'recorder cannot verify own payment');
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000002","aal":"aal2"}',true);
select lives_ok($$select public.billing_command('payment.review','f0700000-0000-4000-8000-000000000045',
  '{"expectedStatus":"pending","decision":"verified","reason":"fixture"}',gen_random_uuid())$$,'independent finance actor verifies payment');
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000003","aal":"aal1"}',true);
select is(public.portal_read('case','f0700000-0000-4000-8000-000000000031')->>'next_step','See your invoice for the current balance.','partial payment leaves application instructions locked');
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000001","aal":"aal2"}',true);
select lives_ok($$select public.billing_command('payment.record',(select invoice from commerce_fixture),
  jsonb_build_object('amountCents',20000,'evidenceRef','receipt-balance','receivedAt',now()),'f0700000-0000-4000-8000-000000000046')$$,'staff records the remaining balance');
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000002","aal":"aal2"}',true);
select lives_ok($$select public.billing_command('payment.review','f0700000-0000-4000-8000-000000000046',
  '{"expectedStatus":"pending","decision":"verified","reason":"fixture"}',gen_random_uuid())$$,'independent verifier confirms the remaining balance');
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000003","aal":"aal1"}',true);
select is(public.portal_read('case','f0700000-0000-4000-8000-000000000031')->>'next_step','Paid fixture instructions','verified settlement unlocks the approved next step');
select is((select count(*) from jsonb_array_elements(public.portal_read('summary')->'notifications') item
  where item->>'kind'='invoice_paid'),1::bigint,'customer receives one settlement notification');
select is(public.portal_mark_read((select (item->>'id')::uuid from jsonb_array_elements(public.portal_read('summary')->'notifications') item
  where item->>'kind'='invoice_paid')),true,'customer can acknowledge their own notification');
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000004","aal":"aal1"}',true);
select is(jsonb_array_length(public.portal_read('summary')->'notifications'),0,'other customer has no access to billing notifications');
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000002","aal":"aal2"}',true);
select lives_ok($$select public.billing_command('payment.review','f0700000-0000-4000-8000-000000000046',
  '{"expectedStatus":"verified","decision":"reversed","reason":"fixture reversal"}',gen_random_uuid())$$,'independent finance actor reverses settlement');
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000003","aal":"aal1"}',true);
select is(public.portal_read('invoice',(select invoice from commerce_fixture))->>'status','part_paid','reversal reopens the balance');
select throws_ok($$select id from app.case_notes$$,'42501',null,'customer cannot read raw staff notes');
select throws_ok($$select public.admin_dashboard()$$,'42501',null,'customer cannot load administrative metrics');
select throws_ok($$select public.audit_list()$$,'42501',null,'customer cannot use staff audit viewer');
select throws_ok($$select public.prepare_customer_invite('f0700000-0000-4000-8000-000000000012',
  'f0700000-0000-4000-8000-000000000003')$$,'42501',null,'customer cannot prepare invitations for other records');
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000001","aal":"aal2"}',true);
select ok(jsonb_array_length(public.audit_list()->'items')>0,'authorized auditor sees sensitive action metadata');
select ok(not ((public.audit_list()->'items'->0) ?| array['details','actor_id','correlation_id']),'audit projection does not expose raw details');
reset role;
select ok((select verifier_id is not null and verified_at is not null and reversed_by is not null
  and reversed_at>=verified_at and review_reason='fixture' and reversal_reason='fixture reversal'
  from app.payments where id='f0700000-0000-4000-8000-000000000046'),'reversal retains original verification evidence');

update commerce_fixture set quote_payload=quote_payload || jsonb_build_object(
  'caseId','f0700000-0000-4000-8000-000000000032','matchId','f0700000-0000-4000-8000-000000000053');
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000001","aal":"aal2"}',true);
select lives_ok($$select public.inventory_command('match.create',null,
  '{"caseId":"f0700000-0000-4000-8000-000000000032","propertyId":"f0700000-0000-4000-8000-000000000042","rationale":"Second synthetic match"}',
  'f0700000-0000-4000-8000-000000000053')$$,'staff prepares another match for the second case');
select lives_ok($$select public.inventory_command('match.transition','f0700000-0000-4000-8000-000000000053',
  '{"state":"verified","expectedVersion":1}',gen_random_uuid())$$,'second match is verified');
select lives_ok($$select public.billing_command('quote.draft',null,(select quote_payload from commerce_fixture),
  'f0700000-0000-4000-8000-000000000054')$$,'staff drafts the original offer');
select lives_ok($$select public.billing_command('quote.publish','f0700000-0000-4000-8000-000000000054',
  '{"expectedVersion":1}',gen_random_uuid())$$,'staff publishes the original offer');
select lives_ok($$select public.billing_command('quote.supersede','f0700000-0000-4000-8000-000000000054',
  '{"expectedVersion":2}',gen_random_uuid())$$,'staff supersedes the original offer');
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000004","aal":"aal1"}',true);
select throws_ok($$select public.accept_quote('f0700000-0000-4000-8000-000000000054',3,'terms-test')$$,
  'P0002',null,'the intended customer cannot accept a superseded offer');
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000001","aal":"aal2"}',true);
select lives_ok($$select public.billing_command('quote.draft',null,(select quote_payload from commerce_fixture),
  'f0700000-0000-4000-8000-000000000055')$$,'staff drafts a replacement offer');
select lives_ok($$select public.billing_command('quote.publish','f0700000-0000-4000-8000-000000000055',
  '{"expectedVersion":1}',gen_random_uuid())$$,'staff publishes the replacement without altering the original');
reset role;
update app.quotes set published_at=now()-interval '2 days',expires_at=now()-interval '1 day'
  where id='f0700000-0000-4000-8000-000000000055';
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"f0700000-0000-4000-8000-000000000004","aal":"aal1"}',true);
select throws_ok($$select public.accept_quote('f0700000-0000-4000-8000-000000000055',2,'terms-test')$$,
  '23514',null,'the intended customer cannot accept the expired replacement');
reset role;
select is((select count(*) from app.invoices where quote_id in
  ('f0700000-0000-4000-8000-000000000054','f0700000-0000-4000-8000-000000000055')),0::bigint,
  'superseded and expired offers leave no invoice');

select * from finish();
rollback;

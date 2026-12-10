begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions;
select plan(62);

insert into auth.users(id,email,email_confirmed_at) values
 ('a2000000-0000-4000-8000-000000000001','application-staff@example.test',now()),
 ('a2000000-0000-4000-8000-000000000002','application-finance@example.test',now()),
 ('a2000000-0000-4000-8000-000000000003','application-tenant@example.test',now()),
 ('a2000000-0000-4000-8000-000000000004','application-other@example.test',now()),
 ('a2000000-0000-4000-8000-000000000005','application-operator@example.test',now());
select ops.provision_staff('a2000000-0000-4000-8000-000000000001','super_admin','Application supervisor fixture',true);
select ops.provision_staff('a2000000-0000-4000-8000-000000000002','finance_officer','Application finance fixture',true);
insert into app.profiles(user_id,display_name) values
 ('a2000000-0000-4000-8000-000000000003','Applicant fixture'),
 ('a2000000-0000-4000-8000-000000000004','Other fixture');
insert into app.customers(id,auth_user_id,first_name,last_name,email,phone,preference,status) values
 ('a2000000-0000-4000-8000-000000000013','a2000000-0000-4000-8000-000000000003','Sample','Tenant','application-tenant@example.test','+12025550101','email','active'),
 ('a2000000-0000-4000-8000-000000000014','a2000000-0000-4000-8000-000000000004','Other','Tenant','application-other@example.test',null,'email','active');
insert into app.screening_requests(id,customer_id,prior_evictions,verifiable_income,budget_cents,bedrooms,city_or_area,move_timeframe,funds_status)
 values('a2000000-0000-4000-8000-000000000021','a2000000-0000-4000-8000-000000000013',false,true,180000,1,'Example City','flexible','yes');
insert into app.housing_cases(id,screening_id,assigned_to,status)
 values('a2000000-0000-4000-8000-000000000031','a2000000-0000-4000-8000-000000000021','a2000000-0000-4000-8000-000000000001','matched');
insert into app.landlords(id,display_name,state,verified_at,verified_by,verification_ref)
 values('a2000000-0000-4000-8000-000000000041','Example landlord','active',now(),
 'a2000000-0000-4000-8000-000000000001','Fixture landlord authority');
insert into app.properties(id,landlord_id,label,housing_type,address_line,city,region,postal_code,bedrooms,rent_cents,state,verified_at,verified_by,valid_until,verification_ref)
 values('a2000000-0000-4000-8000-000000000042','a2000000-0000-4000-8000-000000000041','Example rental','apartment','1 Test Way','Example City','DC','20001',1,150000,'verified',now(),
 'a2000000-0000-4000-8000-000000000001',now()+interval '1 day','Fixture availability');
insert into app.housing_matches(id,case_id,property_id,state,verified_at,presented_at,created_by,rationale)
 values('a2000000-0000-4000-8000-000000000043','a2000000-0000-4000-8000-000000000031','a2000000-0000-4000-8000-000000000042','presented',now(),now(),'a2000000-0000-4000-8000-000000000001','Fixture rationale');
insert into app.quotes(id,case_id,match_id,status,terms_version,terms_text,payment_instructions,manual_method,total_cents,expires_at,published_at,accepted_at,accepted_by,created_by)
 values('a2000000-0000-4000-8000-000000000044','a2000000-0000-4000-8000-000000000031','a2000000-0000-4000-8000-000000000043','accepted',
 'fixture-terms','Fixture terms','Fixture payment instructions','manual_transfer',22500,now()+interval '1 day',now(),now(),
 'a2000000-0000-4000-8000-000000000003','a2000000-0000-4000-8000-000000000001');
insert into app.invoices(id,quote_id,total_cents)
 values('a2000000-0000-4000-8000-000000000045','a2000000-0000-4000-8000-000000000044',22500);
select set_config('phs.fixture.invoice','a2000000-0000-4000-8000-000000000045',true);

set local role anon;
select throws_ok($$select public.rental_application_read(false)$$,'42501',null,'anonymous RPC denied');
reset role;
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"a2000000-0000-4000-8000-000000000003","aal":"aal1"}',true);
select is(public.rental_application_read(false,current_setting('phs.fixture.invoice')::uuid)->>'status','locked','unpaid invoice is locked');
select throws_ok($$select public.rental_application_command(false,current_setting('phs.fixture.invoice')::uuid,'start')$$,'22023',null,'unpaid start denied');
select throws_ok($$select * from app.applicant_details$$,'42501',null,'browser raw restricted details denied');
reset role;

insert into ops.application_policies(version,acknowledgement,active,landlord_verification,case_messages)
 values('fixture-v1','Fixture purpose acknowledgement',true,true,true);
select throws_ok($$update ops.application_policies set acknowledgement='Changed' where version='fixture-v1'$$,'22023',null,'acknowledgement wording is immutable');
insert into app.payments(id,invoice_id,method,evidence_ref,amount_cents,status,received_at,recorder_id,verifier_id,verified_at)
 values('a2000000-0000-4000-8000-000000000046',current_setting('phs.fixture.invoice')::uuid,'manual_transfer','test-application-settlement',22500,'verified',now(),
 'a2000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000002',now());
update app.invoices set status='paid',verified_cents=total_cents,settled_at=now() where id=current_setting('phs.fixture.invoice')::uuid;

set local role authenticated;
select set_config('request.jwt.claims','{"sub":"a2000000-0000-4000-8000-000000000004","aal":"aal1"}',true);
select throws_ok($$select public.rental_application_read(false,current_setting('phs.fixture.invoice')::uuid)$$,'P0002',null,'cross-customer lookup denied');
select throws_ok($$select public.rental_application_command(false,current_setting('phs.fixture.invoice')::uuid,'start')$$,'P0002',null,'cross-customer mutation denied');
select set_config('request.jwt.claims','{"sub":"a2000000-0000-4000-8000-000000000001","aal":"aal1"}',true);
select throws_ok($$select public.rental_application_read(true)$$,'42501',null,'staff AAL1 denied');
select set_config('request.jwt.claims','{"sub":"a2000000-0000-4000-8000-000000000002","aal":"aal2"}',true);
select throws_ok($$select public.rental_application_read(true)$$,'42501',null,'finance role lacks application access');
select set_config('request.jwt.claims','{"sub":"a2000000-0000-4000-8000-000000000003","aal":"aal1"}',true);
select is(public.rental_application_read(false,current_setting('phs.fixture.invoice')::uuid)->>'status','awaiting_information','settled eligible invoice unlocks');
select is(public.rental_application_command(false,current_setting('phs.fixture.invoice')::uuid,'start')->>'version','1','start creates application');
select is(public.rental_application_command(false,current_setting('phs.fixture.invoice')::uuid,'start')->>'version','1','start retry returns the same application');
select throws_ok($$select public.rental_application_command(false,current_setting('phs.fixture.invoice')::uuid,'save',1,'{"birthDate":"2000-01-01"}')$$,'22023',null,'unapproved field rejected');
select is(public.rental_application_command(false,current_setting('phs.fixture.invoice')::uuid,'save',1,'{"legalName":"Sample Tenant","phone":"+12025550101"}')->>'status','draft','draft saves');
select is(public.rental_application_read(false,current_setting('phs.fixture.invoice')::uuid)->'details'->>'email','application-tenant@example.test','prefill uses verified Auth email');
select throws_ok($$select public.rental_application_command(false,current_setting('phs.fixture.invoice')::uuid,'save',1,'{}')$$,'40001',null,'stale draft cannot overwrite current data');
select throws_ok($$select public.rental_application_command(false,current_setting('phs.fixture.invoice')::uuid,'submit',2,'{"policyVersion":"old","acknowledged":true}')$$,'22023',null,'stale acknowledgement denied');
select is(public.rental_application_command(false,current_setting('phs.fixture.invoice')::uuid,'submit',2,'{"policyVersion":"fixture-v1","acknowledged":true}')->>'status','submitted','customer submits with acknowledgement');

select set_config('request.jwt.claims','{"sub":"a2000000-0000-4000-8000-000000000001","aal":"aal2"}',true);
select is(public.rental_application_read(true,current_setting('phs.fixture.invoice')::uuid)->'details'->>'legal_name','Sample Tenant','authorized staff reads submitted details');
select is(public.rental_application_command(true,current_setting('phs.fixture.invoice')::uuid,'review',3)->>'status','staff_review','staff starts review');
select lives_ok($$select public.rental_application_command(true,current_setting('phs.fixture.invoice')::uuid,'require_verification',4,'{"code":"identity"}')$$,'staff requests a landlord verification');
select throws_ok($$select public.rental_application_command(true,current_setting('phs.fixture.invoice')::uuid,'refer',5)$$,'22023',null,'pending verification blocks referral');
select lives_ok($$select public.rental_application_command(true,current_setting('phs.fixture.invoice')::uuid,'verify',5,'{"code":"identity","result":"verified","reference":"fixture-reference"}')$$,'verified landlord outcome is recorded');
select is(public.rental_application_read(true,current_setting('phs.fixture.invoice')::uuid)->'requirements'->0->'history'->0->>'reference',
 'fixture-reference','restricted reviewer can see the non-secret evidence reference');
select set_config('request.jwt.claims','{"sub":"a2000000-0000-4000-8000-000000000003","aal":"aal1"}',true);
select ok(public.rental_application_read(false,current_setting('phs.fixture.invoice')::uuid)->'requirements'->0->'history'->0->'reference'='null'::jsonb,
 'customer verification history omits internal evidence references');

select set_config('request.jwt.claims','{"sub":"a2000000-0000-4000-8000-000000000002","aal":"aal2"}',true);
select lives_ok($$select public.billing_command('payment.review','a2000000-0000-4000-8000-000000000046',
 '{"expectedStatus":"verified","decision":"reversed","reason":"fixture reversal"}',gen_random_uuid())$$,'existing billing workflow reverses settlement');
select set_config('request.jwt.claims','{"sub":"a2000000-0000-4000-8000-000000000003","aal":"aal1"}',true);
select is(public.rental_application_read(false,current_setting('phs.fixture.invoice')::uuid)->>'status','suspended','reopened invoice suspends the application');
select ok(public.rental_application_read(false,current_setting('phs.fixture.invoice')::uuid)->'details'='null'::jsonb,'suspended application hides personal details');
select set_config('request.jwt.claims','{"sub":"a2000000-0000-4000-8000-000000000001","aal":"aal2"}',true);
select throws_ok($$select public.rental_application_command(true,current_setting('phs.fixture.invoice')::uuid,'refer',6)$$,'22023',null,'suspension blocks staff referral');
select lives_ok($$select public.billing_command('payment.record',current_setting('phs.fixture.invoice')::uuid,
 jsonb_build_object('amountCents',22500,'evidenceRef','test-application-replacement','receivedAt',now()),'a2000000-0000-4000-8000-000000000047')$$,'staff records a replacement payment');
select set_config('request.jwt.claims','{"sub":"a2000000-0000-4000-8000-000000000002","aal":"aal2"}',true);
select lives_ok($$select public.billing_command('payment.review','a2000000-0000-4000-8000-000000000047',
 '{"expectedStatus":"pending","decision":"verified","reason":"fixture verification"}',gen_random_uuid())$$,'independent verifier restores settlement');
select set_config('request.jwt.claims','{"sub":"a2000000-0000-4000-8000-000000000001","aal":"aal2"}',true);
select is(public.rental_application_command(true,current_setting('phs.fixture.invoice')::uuid,'refer',6)->>'status','awaiting_landlord','eligible application can be referred');
select is(public.rental_application_command(true,current_setting('phs.fixture.invoice')::uuid,'decision',7,'{"decision":"declined_by_landlord","reference":"landlord-record"}')->>'status','declined_by_landlord','decision explicitly attributed to landlord');
select is(public.rental_application_command(true,current_setting('phs.fixture.invoice')::uuid,'complete',8)->>'status','completed','staff closes after landlord decision');

select is(public.operations_report(current_date,current_date)->>'verified_payments','1','reports exclude reversed payments');
select is(public.operations_report(current_date,current_date)->>'service_revenue_cents','22500','reports use independently verified cents');
select is(public.operations_report(current_date,current_date)->>'outstanding_cents','0','settled invoice has zero outstanding');
select throws_ok($$select public.operations_report(current_date-366,current_date)$$,'22023',null,'reports bound date range');
select ok(public.staff_management_read()->'roles' ? 'finance_officer','supervisor sees current role permissions');
select throws_ok($$select public.staff_management_command('a2000000-0000-4000-8000-000000000001','admin',true,'Fixture owner')$$,
 '42501',null,'supervisor cannot change own roles');
select throws_ok($$select public.staff_management_command('a2000000-0000-4000-8000-000000000005','super_admin',true,'Fixture user')$$,
 '42501',null,'browser cannot grant supervisor privilege');
select ok(public.staff_management_command('a2000000-0000-4000-8000-000000000005','finance_officer',true,'Fixture user'),
 'verified separate Auth account receives a scoped role');
select ok(public.staff_management_command('a2000000-0000-4000-8000-000000000005','admin',true,'Fixture user'),
 'supervisor can add a second scoped role');
select ok(public.staff_management_command('a2000000-0000-4000-8000-000000000005','all_staff_roles',false),
 'supervisor can atomically revoke all staff roles');
select set_config('request.jwt.claims','{"sub":"a2000000-0000-4000-8000-000000000005","aal":"aal2"}',true);
select is(public.admin_access()->>'staff','false','last revoked role removes staff access immediately');
select set_config('request.jwt.claims','{"sub":"a2000000-0000-4000-8000-000000000002","aal":"aal2"}',true);
select throws_ok($$select public.operations_report(current_date,current_date)$$,'42501',null,'finance role cannot read global reports');
select throws_ok($$select public.staff_management_read()$$,'42501',null,'finance cannot view staff management directory');
select set_config('request.jwt.claims','{"sub":"a2000000-0000-4000-8000-000000000003","aal":"aal1"}',true);
select is(jsonb_array_length(public.rental_portal_section('invoices')),1,'customer billing index includes own invoice');
select ok(public.case_messages_send(false,'a2000000-0000-4000-8000-000000000031',
 'a2000000-0000-4000-8000-000000000071','case_update'),'customer can post an approved case message');
select ok(public.case_messages_send(false,'a2000000-0000-4000-8000-000000000031',
 'a2000000-0000-4000-8000-000000000071','case_update'),'message retry is idempotent');
select throws_ok($$select public.case_messages_send(false,'a2000000-0000-4000-8000-000000000031',gen_random_uuid(),'unapproved-text')$$,
 '22023',null,'free text is not a supported message');
select is(jsonb_array_length(public.case_messages_read(false,'a2000000-0000-4000-8000-000000000031')->'messages'),1,'owner sees one message');
select ok(not public.notification_email_preference(),'email preference is off by default');
select ok(public.notification_email_preference(true),'verified customer can opt into email');
select throws_ok($$select public.notification_email_claim()$$,'42501',null,'customer cannot claim delivery queue');
select set_config('request.jwt.claims','{"sub":"a2000000-0000-4000-8000-000000000004","aal":"aal1"}',true);
select is(jsonb_array_length(public.rental_portal_section('invoices')),0,'another customer cannot see the invoice');
select throws_ok($$select public.case_messages_read(false,'a2000000-0000-4000-8000-000000000031')$$,
 '42501',null,'another customer cannot read case messages');
reset role;

select is((select count(*) from ops.email_outbox),0::bigint,'disabled email configuration enqueues nothing');
update ops.email_delivery_configuration set enabled=true;
insert into app.notifications(recipient_id,kind,entity_id)
 values('a2000000-0000-4000-8000-000000000003','application_status_updated',current_setting('phs.fixture.invoice')::uuid),
   ('a2000000-0000-4000-8000-000000000004','application_status_updated',current_setting('phs.fixture.invoice')::uuid);
select is((select count(*) from ops.email_outbox),1::bigint,'queue captures only opted-in recipient');
set local role service_role;
select set_config('phs.fixture.email_job',(public.notification_email_claim(1)->0)::text,true);
select is(jsonb_array_length(public.notification_email_claim(1)),0,'worker lease prevents duplicate claim');
select ok(not public.notification_email_finish((current_setting('phs.fixture.email_job')::jsonb->>'id')::uuid,gen_random_uuid(),'sent','fixture-provider-id'),
 'wrong lease cannot finalize delivery');
select ok(public.notification_email_finish((current_setting('phs.fixture.email_job')::jsonb->>'id')::uuid,
 (current_setting('phs.fixture.email_job')::jsonb->>'lease_token')::uuid,'sent','fixture-provider-id'),'matching lease finalizes once');
reset role;

select * from finish();
rollback;

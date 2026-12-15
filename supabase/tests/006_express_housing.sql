begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions;
select plan(22);

insert into auth.users(id,email,email_confirmed_at) values
 ('ef000000-0000-4000-8000-000000000001','express-operations@example.test',now()),
 ('ef000000-0000-4000-8000-000000000002','express-customer@example.test',now()),
 ('ef000000-0000-4000-8000-000000000003','express-other@example.test',now()),
 ('ef000000-0000-4000-8000-000000000004','express-supervisor@example.test',now()),
 ('ef000000-0000-4000-8000-000000000005','express-finance@example.test',now());
select ops.provision_staff('ef000000-0000-4000-8000-000000000004','super_admin','Express supervisor fixture',true);
select ops.provision_staff('ef000000-0000-4000-8000-000000000001','admin','Express operations fixture',true);
select ops.provision_staff('ef000000-0000-4000-8000-000000000005','finance_officer','Express finance fixture',true);
insert into app.profiles(user_id,display_name) values
 ('ef000000-0000-4000-8000-000000000002','Express customer fixture'),
 ('ef000000-0000-4000-8000-000000000003','Express other fixture');
insert into app.customers(id,auth_user_id,first_name,last_name,email,preference,status) values
 ('ef000000-0000-4000-8000-000000000012','ef000000-0000-4000-8000-000000000002','Customer','Fixture','express-customer@example.test','email','active'),
 ('ef000000-0000-4000-8000-000000000013','ef000000-0000-4000-8000-000000000003','Other','Fixture','express-other@example.test','email','active');
insert into app.screening_requests(id,customer_id,assigned_to,prior_evictions,verifiable_income,budget_cents,bedrooms,city_or_area,move_timeframe,funds_status) values
 ('ef000000-0000-4000-8000-000000000021','ef000000-0000-4000-8000-000000000012',null,false,true,180000,1,'Example City','flexible','yes'),
 ('ef000000-0000-4000-8000-000000000022','ef000000-0000-4000-8000-000000000013','ef000000-0000-4000-8000-000000000004',false,true,180000,1,'Example City','flexible','yes');
insert into app.landlords(id,display_name,state,verified_at,verified_by,verification_ref) values
 ('ef000000-0000-4000-8000-000000000031','Landlord fixture','active',now(),'ef000000-0000-4000-8000-000000000004','Authority fixture');
insert into app.properties(id,landlord_id,label,housing_type,address_line,city,region,postal_code,bedrooms,rent_cents,state,verified_at,verified_by,valid_until,verification_ref)
values('ef000000-0000-4000-8000-000000000032','ef000000-0000-4000-8000-000000000031','Rental fixture','apartment',
 '1 Test Way','Example City','DC','20001',1,150000,'verified',now(),'ef000000-0000-4000-8000-000000000004',now()+interval '1 day','Availability fixture');
select ops.configure_billing_policy('{"termsVersion":"express-fixture","termsText":"Fixture only","manualMethod":"manual_transfer","paymentInstructions":"Fixture only"}');
select set_config('phs.express.services',(select array_agg(id order by code)::text from app.service_catalog where code in ('STUDIO_1BR','INCOME_ASSISTANCE')),true);

create function pg_temp.approve_express(p_request uuid default 'ef000000-0000-4000-8000-000000000041',p_verified boolean default true)
returns jsonb language sql as $$
  select public.express_screening_command('ef000000-0000-4000-8000-000000000021',1,p_request,'approve',
    'ef000000-0000-4000-8000-000000000032',current_setting('phs.express.services')::uuid[],p_verified,'Fixture contact',repeat('e',64))
$$;

set local role anon;
select throws_ok('select public.express_customer_summary()','42501',null,'anonymous cannot read the summary');
reset role;
set local role authenticated;
set local request.jwt.claims='{"sub":"ef000000-0000-4000-8000-000000000001","aal":"aal1"}';
select throws_ok('select pg_temp.approve_express()','42501',null,'staff approval requires AAL2');
set local request.jwt.claims='{"sub":"ef000000-0000-4000-8000-000000000001","aal":"aal2"}';
select is(public.express_operations()->'counts'->>'pending_review','1','queue and counts obey screening assignment scope');
select is(public.express_screening_command('ef000000-0000-4000-8000-000000000021',1,gen_random_uuid(),'awaiting_availability')->>'availability',
 'awaiting_availability','staff record unconfirmed availability without approval');
select throws_ok('select pg_temp.approve_express(gen_random_uuid(),false)','22023',null,'approval requires explicit availability confirmation');
select throws_ok('select pg_temp.approve_express()','23514',null,'disabled offer policy blocks approval');
reset role;
select is((select count(*) from app.housing_cases),0::bigint,'blocked approval rolls back case creation');
update ops.service_offer_policy set enabled=true,terms_version='express-fixture',deposit_kind='percentage',deposit_value=2000;
set local role authenticated;
select set_config('phs.express.result',pg_temp.approve_express()::text,true);
select ok((current_setting('phs.express.result')::jsonb->>'quoteId') is not null,'one operation creates and approves the service offer');
select is(pg_temp.approve_express(),current_setting('phs.express.result')::jsonb,'matching retry returns the original result');
select throws_ok($$select public.express_screening_command('ef000000-0000-4000-8000-000000000021',3,gen_random_uuid(),'unavailable')$$,
  '23505',null,'a separate request cannot override an active offer');
select is(public.express_operations()->'counts'->>'approved','1','approved offer updates scoped counts');
select ok(not (public.admin_access()->'permissions' ?| array['customers.invite','payments.verify','staff.manage']),'Express adds no invitation, finance or staff grants');
reset role;
select is((select count(*) from app.housing_matches where state='presented'),1::bigint,'existing match record is verified and presented exactly once');
select is((select count(*) from ops.customer_invitation_dispatches),0::bigint,'approval alone sends no email');
set local role authenticated;
set local request.jwt.claims='{"sub":"ef000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(public.express_customer_summary()->>'quote_id',null,'another customer sees no published offer for this screening');
set local request.jwt.claims='{"sub":"ef000000-0000-4000-8000-000000000002","aal":"aal1"}';
select is(public.express_customer_summary()->>'total_cents','30000','fee comes from server-side catalog prices');
select set_config('phs.express.invoice',public.accept_quote((current_setting('phs.express.result')::jsonb->>'quoteId')::uuid,2,'express-fixture')->>'invoiceId',true);
select is(public.express_customer_summary()->>'stage','awaiting_payment','terms acceptance uses the existing invoice workflow');
set local request.jwt.claims='{"sub":"ef000000-0000-4000-8000-000000000004","aal":"aal2"}';
select set_config('phs.express.payment',public.billing_command('payment.record',current_setting('phs.express.invoice')::uuid,
  jsonb_build_object('amountCents',6000,'evidenceRef','express-manual-fixture','receivedAt',now()),gen_random_uuid())->>'id',true);
set local request.jwt.claims='{"sub":"ef000000-0000-4000-8000-000000000002","aal":"aal1"}';
select is(public.express_customer_summary()->>'verified_cents','0','unverified manual evidence cannot affect paid amount');
set local request.jwt.claims='{"sub":"ef000000-0000-4000-8000-000000000005","aal":"aal2"}';
select public.billing_command('payment.review',current_setting('phs.express.payment')::uuid,
  '{"expectedStatus":"pending","decision":"verified","reason":"Fixture reconciliation"}',gen_random_uuid());
set local request.jwt.claims='{"sub":"ef000000-0000-4000-8000-000000000002","aal":"aal1"}';
select is(public.express_customer_summary()->>'stage','partially_paid','independently verified deposit is only partial payment');
select is(jsonb_array_length(public.express_customer_summary()->'receipts'),1,'customer sees the verified payment receipt');
set local request.jwt.claims='{"sub":"ef000000-0000-4000-8000-000000000004","aal":"aal2"}';
select set_config('phs.express.balance_payment',public.billing_command('payment.record',current_setting('phs.express.invoice')::uuid,
  jsonb_build_object('amountCents',24000,'evidenceRef','express-balance-fixture','receivedAt',now()),gen_random_uuid())->>'id',true);
set local request.jwt.claims='{"sub":"ef000000-0000-4000-8000-000000000005","aal":"aal2"}';
select public.billing_command('payment.review',current_setting('phs.express.balance_payment')::uuid,
  '{"expectedStatus":"pending","decision":"verified","reason":"Fixture balance reconciliation"}',gen_random_uuid());
set local request.jwt.claims='{"sub":"ef000000-0000-4000-8000-000000000002","aal":"aal1"}';
select is(public.express_customer_summary()->>'stage','paid','only full verified settlement marks the service paid');
select is(public.express_customer_summary()->>'payment_open','false','paid service offers no further checkout action');
reset role;
select * from finish();
rollback;

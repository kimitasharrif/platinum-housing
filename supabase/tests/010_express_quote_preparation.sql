begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions;
select plan(37);

insert into auth.users(id,email,email_confirmed_at) values
 ('e9000000-0000-4000-8000-000000000001','policy-owner@example.test',now()),
 ('e9000000-0000-4000-8000-000000000002','policy-operations@example.test',now()),
 ('e9000000-0000-4000-8000-000000000003','policy-customer@example.test',now());
select ops.provision_staff('e9000000-0000-4000-8000-000000000001','super_admin','Policy supervisor fixture',true);
select ops.provision_staff('e9000000-0000-4000-8000-000000000002','admin','Policy operations fixture',true);
insert into app.profiles(user_id,display_name)
 values('e9000000-0000-4000-8000-000000000003','Policy customer fixture');
insert into app.customers(id,auth_user_id,first_name,last_name,email,preference,status)
 values('e9000000-0000-4000-8000-000000000013','e9000000-0000-4000-8000-000000000003','Policy','Fixture','policy-customer@example.test','email','active');
insert into app.screening_requests(id,customer_id,assigned_to,prior_evictions,verifiable_income,budget_cents,bedrooms,housing_type,city_or_area,move_timeframe,funds_status)
 values('e9000000-0000-4000-8000-000000000023','e9000000-0000-4000-8000-000000000013','e9000000-0000-4000-8000-000000000002',
 false,true,180000,1,'studio','Example City','flexible','yes');


select set_config('phs.prepare.base',(select id::text from app.service_catalog where code='STUDIO_1BR'),true);
create function pg_temp.prepare(p_key uuid,p_screen_version integer default 1,p_quote uuid default null,p_quote_version integer default null,p_discount integer default 2500)
returns jsonb language sql as $$
  select public.express_prepare_catalog('e9000000-0000-4000-8000-000000000023',p_screen_version,p_key,'available',
    true,array[current_setting('phs.prepare.base')::uuid],p_discount_kind=>'fixed',p_discount_value=>p_discount,
    p_discount_reason=>'Fixture concession',p_revision=>p_quote,p_revision_version=>p_quote_version)
$$;

select is((select count(*) from app.properties),0::bigint,'preparation fixture starts without registered properties');
select is((select enabled from ops.service_offer_policy),false,'payable publication starts paused');
select is((select checkout_enabled from ops.stripe_live_configuration),false,'live Stripe starts off');
select is((select enabled from ops.offer_invitation_policy),false,'automated invitation sending starts off');
set local role authenticated;
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000002","aal":"aal1"}';
select throws_ok($$select pg_temp.prepare(gen_random_uuid())$$,'42501',null,'preparation still enforces MFA');
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000003","aal":"aal1"}';
select throws_ok($$select pg_temp.prepare(gen_random_uuid())$$,'42501',null,'customers cannot prepare their own quotations');
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000002","aal":"aal2"}';
select throws_ok($$select pg_temp.prepare(gen_random_uuid(),p_discount=>23000)$$,'22023',null,'server rejects excessive draft discounts');
select set_config('phs.prepare.result',pg_temp.prepare('e9000000-0000-4000-8000-000000000051')::text,true);
select set_config('phs.prepare.quote',current_setting('phs.prepare.result')::jsonb->>'quoteId',true);
select ok(current_setting('phs.prepare.result')::jsonb->>'caseId' is not null,'screening approval returns a real case for invitation preview');
select is(pg_temp.prepare('e9000000-0000-4000-8000-000000000051')->>'quoteId',current_setting('phs.prepare.quote'),'duplicate preparation returns its existing draft');
select is(public.express_price_review('e9000000-0000-4000-8000-000000000023')->'row'->>'quote_status','draft','staff see the saved draft');
select is(public.express_price_review('e9000000-0000-4000-8000-000000000023')->>'approvalReady','false','preparation does not change payable readiness');
select is(public.express_customer_management('e9000000-0000-4000-8000-000000000013')->>'total_cents','20000','Customers sees the $200 draft');
select ok(exists(select 1 from jsonb_array_elements(public.billing_list('quotes',
  (current_setting('phs.prepare.result')::jsonb->>'caseId')::uuid)->'items') q where q->>'offer_kind'='catalog' and q->>'total_cents'='20000'
  and (q->'approval_blockers') ? 'billing_policy_missing'),'case billing shows the draft and its specific publication blockers');

set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(public.express_customer_summary()->>'approved_housing_type','Studio / one-bedroom','customer can read the approved service label');
select is(public.express_customer_summary()->>'original_cents','22500','customer sees original catalog price');
select is(public.express_customer_summary()->>'discount_cents','2500','customer sees the proposed discount');
select is(public.express_customer_summary()->>'total_cents','20000','customer sees final quoted amount');
select is(public.express_customer_summary()->>'payment_status','pending_configuration','customer gets a neutral payment state');
select is(public.express_customer_summary()->>'payment_open','false','draft customer summary never enables payment');
select throws_ok($$select public.portal_read('quote',current_setting('phs.prepare.quote')::uuid)$$,'P0002',null,'draft stays outside the payable quote route');
select throws_ok($$select public.accept_quote(current_setting('phs.prepare.quote')::uuid,1,'fixture')$$,'P0002',null,'customer cannot accept or invoice a draft');
reset role;
select is((select status from app.screening_requests where id='e9000000-0000-4000-8000-000000000023'),'reviewed','approval records the existing screening review');
select is((select count(*) from app.housing_cases),1::bigint,'one case is created');
select is((select count(*) from ops.service_offers),0::bigint,'preparation creates no service offer');
select is((select count(*) from app.invoices),0::bigint,'preparation issues no invoices');
select is((select count(*) from ops.customer_invitation_dispatches),0::bigint,'no email submission is queued just by preparing the case');

set local role authenticated;
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000002","aal":"aal2"}';
select throws_ok($$select public.approve_service_offer(current_setting('phs.prepare.quote')::uuid,1,gen_random_uuid(),repeat('a',64))$$,
 '23514',null,'payable publication stays blocked separately');
select throws_ok($$select public.billing_command('quote.publish',current_setting('phs.prepare.quote')::uuid,'{"expectedVersion":1}',gen_random_uuid())$$,
 '23514','Publish catalog quotations through service-offer approval','generic billing publication cannot bypass policy');
select is(pg_temp.prepare(gen_random_uuid(),3,current_setting('phs.prepare.quote')::uuid,1,1500)->>'quoteId',
 current_setting('phs.prepare.quote'),'editing an unaccepted draft reuses the existing quotation');
select throws_ok($$select pg_temp.prepare(gen_random_uuid(),3,current_setting('phs.prepare.quote')::uuid,1,1500)$$,
 '40001',null,'stale draft edits are rejected');
reset role;
select ops.configure_billing_policy('{"termsVersion":"prepare-fixture","termsText":"Fixture service terms","refundTerms":"Fixture refund conditions","manualMethod":"manual_transfer","paymentInstructions":"Fixture manual instructions"}');
update ops.service_offer_policy set enabled=true,terms_version='prepare-fixture';

set local role authenticated;
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000002","aal":"aal2"}';
select is(public.approve_service_offer(current_setting('phs.prepare.quote')::uuid,2,gen_random_uuid(),repeat('b',64))->>'id',
 current_setting('phs.prepare.quote'),'a separate publish action promotes the prepared quotation once policy is approved');
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(public.express_customer_summary()->>'payment_open','true','published offer is eligible for customer acceptance');
select is(public.express_customer_summary()->>'total_cents','21000','published total uses revised draft discount');
select set_config('phs.prepare.invoice',public.accept_quote(current_setting('phs.prepare.quote')::uuid,3,'prepare-fixture')->>'invoiceId',true);
select is(public.portal_read('invoice',current_setting('phs.prepare.invoice')::uuid)->>'payment_instructions','Fixture manual instructions','manual payment is available after terms acceptance');
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000002","aal":"aal2"}';
select throws_ok($$select pg_temp.prepare(gen_random_uuid(),3)$$,'23505',null,'accepted invoice remains locked against repricing');
reset role;
select is((select count(*) from app.invoices),1::bigint,'exactly one invoice followed terms acceptance');
select is((select state from ops.stripe_live_configuration cross join lateral (select case when checkout_enabled then 'on' else 'off' end as state) s),'off',
 'quote and invoice path left live Stripe off');
select * from finish();
rollback;

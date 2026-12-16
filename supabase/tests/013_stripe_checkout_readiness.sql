begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions;
select plan(20);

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



set local role authenticated;
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000002","aal":"aal2"}';
select set_config('phs.online.quote',pg_temp.prepare(gen_random_uuid())->>'quoteId',true);
select public.publish_quotation(current_setting('phs.online.quote')::uuid,1,gen_random_uuid());
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000001","aal":"aal2"}';
select is(public.approve_service_offer_settings(
 '{"termsVersion":"online-only","termsText":"Fixture service terms","refundTerms":"Fixture refund terms","manualMethod":null,"paymentInstructions":null}',
 true,true,public.service_offer_settings()->>'revision',gen_random_uuid())->>'termsVersion','online-only','approved billing can omit a manual method');
select ok((public.service_offer_settings()->'blockers') ? 'online_payment_not_ready','online-only policy reports its missing readiness');
select throws_ok($$select public.approve_service_offer_settings(
 '{"termsVersion":"incomplete","termsText":"Fixture service terms","refundTerms":"Fixture refund terms","manualMethod":null,"paymentInstructions":"Orphan instructions"}',
 true,true,public.service_offer_settings()->>'revision',gen_random_uuid())$$,'22023',null,'unpaired manual instructions are denied');
select throws_ok($$select public.approve_service_offer(current_setting('phs.online.quote')::uuid,2,gen_random_uuid(),repeat('b',64))$$,
 '23514',null,'online-only offer cannot activate without payment readiness');
reset role;

update ops.stripe_sandbox_configuration set enabled=true,account_id='acct_OnlineFixture';

set local role authenticated;
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000002","aal":"aal2"}';
select is(public.approve_service_offer(current_setting('phs.online.quote')::uuid,2,gen_random_uuid(),repeat('c',64))->>'id',
 current_setting('phs.online.quote'),'Stripe-only activation preserves the quotation');
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(public.express_customer_summary()->>'payment_open','true','online-only offer displays Pay Now');
select set_config('phs.online.invoice',public.accept_quote(current_setting('phs.online.quote')::uuid,3,'online-only')->>'invoiceId',true);
select is(public.portal_read('invoice',current_setting('phs.online.invoice')::uuid)->>'manual_method',null,'Stripe is not shown as a manual payment method');
select is(public.service_invoice_details(current_setting('phs.online.invoice')::uuid)->>'stripeLiveReady','false','sandbox cannot unlock live Checkout');
select is(public.service_invoice_details(current_setting('phs.online.invoice')::uuid)->>'stripeSandboxReady','true','isolated sandbox readiness is exposed separately');
select throws_ok($$select public.submit_manual_payment(current_setting('phs.online.invoice')::uuid,gen_random_uuid(),'DENIED-REF',1000,now(),'Fixture payment evidence')$$,
 'P0002',null,'an online-only invoice cannot accept a manual report');
reset role;
select is(public.stripe_checkout_reserve(current_setting('phs.online.invoice')::uuid,
 'e9000000-0000-4000-8000-000000000003','balance','acct_OnlineFixture')->>'amount','20000','Stripe uses the discounted invoice balance without a manual method');
select set_config('phs.online.session',(select id::text from ops.stripe_checkouts where invoice_id=current_setting('phs.online.invoice')::uuid),true);
select ok(public.stripe_checkout_bind(current_setting('phs.online.session')::uuid,'cs_test_OnlineOnlyFixture'),'checkout binds only the reserved session');
select is(public.stripe_record_event('evt_OnlineOnlyDecline','acct_OnlineFixture','payment_failed','pi_OnlineOnlyFixture',
 current_setting('phs.online.session')::uuid,current_setting('phs.online.invoice')::uuid,null,20000,'usd'),
 'review','a failed card attempt never settles an invoice');
select is(public.stripe_record_event('evt_OnlineOnlyExpired','acct_OnlineFixture','expired','cs_test_OnlineOnlyFixture',
 current_setting('phs.online.session')::uuid,current_setting('phs.online.invoice')::uuid,null,20000,'usd'),
 'handled','verified expiration closes an abandoned checkout');
select is(public.stripe_record_event('evt_OnlineOnlyExpired','acct_OnlineFixture','expired','cs_test_OnlineOnlyFixture',
 current_setting('phs.online.session')::uuid,current_setting('phs.online.invoice')::uuid,null,20000,'usd'),
 'duplicate','replayed expiration is idempotent');
select isnt(public.stripe_checkout_reserve(current_setting('phs.online.invoice')::uuid,
 'e9000000-0000-4000-8000-000000000003','balance','acct_OnlineFixture')->>'id',current_setting('phs.online.session'),
 'a fresh session can pay after expiration');
update ops.stripe_sandbox_configuration set enabled=false;
set local role authenticated;
select is(public.service_invoice_details(current_setting('phs.online.invoice')::uuid)->>'stripeSandboxReady','false','disabling online collection updates invoice readiness');
select is(public.express_customer_summary()->>'payment_open','false','online-only invoice hides Pay Now when its method is unavailable');
reset role;
select is((select verified_cents from app.invoices where id=current_setting('phs.online.invoice')::uuid),0::bigint,'a reserved session cannot settle the invoice');
select is((select count(*) from app.payments),0::bigint,'checkout readiness and reservation create no payment');
select * from finish();
rollback;

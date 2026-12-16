begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions;
select plan(32);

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


insert into auth.users(id,email,email_confirmed_at) values('e9000000-0000-4000-8000-000000000004','other-quote-customer@example.test',now());
insert into app.profiles(user_id,display_name) values('e9000000-0000-4000-8000-000000000004','Other quotation test customer');
insert into app.customers(id,auth_user_id,first_name,last_name,email,preference,status)
 values('e9000000-0000-4000-8000-000000000014','e9000000-0000-4000-8000-000000000004','Other','Fixture','other-quote-customer@example.test','email','active');

select is((select count(*) from app.properties),0::bigint,'publication fixture has no properties');
select is((select enabled from ops.service_offer_policy),false,'payment activation starts disabled');
select ok(not has_function_privilege('anon','public.publish_quotation(uuid,integer,uuid)','execute'),'anonymous cannot publish quotations');

set local role authenticated;
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000002","aal":"aal2"}';
select set_config('phs.share.result',pg_temp.prepare('e9000000-0000-4000-8000-000000000081')::text,true);
select set_config('phs.share.quote',current_setting('phs.share.result')::jsonb->>'quoteId',true);
select ok(exists(select 1 from jsonb_array_elements(public.billing_list('quotes',
 (current_setting('phs.share.result')::jsonb->>'caseId')::uuid)->'items') q
 where q->>'publication_eligible'='true' and q->>'status'='draft' and (q->'approval_blockers') ? 'billing_policy_missing'),
 'billing separates publication eligibility from missing payment terms');

set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000002","aal":"aal1"}';
select throws_ok($$select public.publish_quotation(current_setting('phs.share.quote')::uuid,1,gen_random_uuid())$$,'42501',null,'publication requires MFA');
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000003","aal":"aal1"}';
select throws_ok($$select public.publish_quotation(current_setting('phs.share.quote')::uuid,1,gen_random_uuid())$$,'42501',null,'a customer cannot publish');
select throws_ok($$select public.portal_read('quote',current_setting('phs.share.quote')::uuid)$$,'P0002',null,'the owning customer cannot open the draft URL');

set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000002","aal":"aal2"}';
select is(public.publish_quotation(current_setting('phs.share.quote')::uuid,1,'e9000000-0000-4000-8000-000000000082')->>'status',
 'quotation_published','authorized staff publish the saved draft independently of billing');
select is(public.publish_quotation(current_setting('phs.share.quote')::uuid,1,'e9000000-0000-4000-8000-000000000082')->>'version',
 '2','an identical publication retry is idempotent');
select throws_ok($$select public.publish_quotation(current_setting('phs.share.quote')::uuid,1,gen_random_uuid())$$,
 '40001',null,'a stale publication request cannot overwrite the published quotation');
select throws_ok($$select public.approve_service_offer(current_setting('phs.share.quote')::uuid,2,gen_random_uuid(),repeat('c',64))$$,
 '23514',null,'payable activation remains gated after publication');
reset role;
select is((select count(*) from app.housing_cases),1::bigint,'publication reuses the existing case');
select is((select count(*) from ops.service_offers),0::bigint,'publication creates no payable service offer');
select is((select count(*) from app.invoices),0::bigint,'publication does not issue an invoice');
select is((select count(*) from app.payments),0::bigint,'publication does not create a payment or charge');
select is((select count(*) from ops.customer_invitation_dispatches),0::bigint,'publication does not submit email');
select is((select count(*) from ops.audit_logs where action='quotation.published' and actor_id='e9000000-0000-4000-8000-000000000002'),
 1::bigint,'publication records a single accountable audit event');

set local role authenticated;
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000004","aal":"aal1"}';
select throws_ok($$select public.portal_read('quote',current_setting('phs.share.quote')::uuid)$$,'P0002',null,'another customer cannot open the published URL');
select is(public.express_customer_summary(),null::jsonb,'another customer cannot discover the quotation through the dashboard');
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(public.portal_read('quote',current_setting('phs.share.quote')::uuid)->>'approved_housing_type','Studio / one-bedroom','published quotation retains screening-based service');
select is(public.portal_read('quote',current_setting('phs.share.quote')::uuid)->>'original_cents','22500','published quotation retains the original catalog price');
select is(public.portal_read('quote',current_setting('phs.share.quote')::uuid)->>'discount_cents','2500','published quotation retains the administrator discount');
select is(public.portal_read('quote',current_setting('phs.share.quote')::uuid)->>'total_cents','20000','published quotation shows the final quoted amount');
select is(public.portal_read('quote',current_setting('phs.share.quote')::uuid)->>'can_accept','false','published nonpayable quotation has no acceptance action');
select is(public.express_customer_summary()->>'stage','quotation_published','published quotation is visible on the dashboard');
select is(public.express_customer_summary()->>'payment_open','false','published quotation has no Pay Now action');
select throws_ok($$select public.accept_quote(current_setting('phs.share.quote')::uuid,2,'fixture')$$,'P0002',null,'acceptance cannot issue an invoice for a nonpayable quotation');
select is(public.service_offer_payment_options(current_setting('phs.share.quote')::uuid),null::jsonb,'payment options remain unavailable');
reset role;

-- Repricing the current catalog must not change a quotation the customer has already seen.
update app.service_catalog set unit_cents=29500 where code='STUDIO_1BR';
select ops.configure_billing_policy('{"termsVersion":"publication-fixture","termsText":"Fixture service terms","refundTerms":"Fixture refunds","manualMethod":"manual_transfer","paymentInstructions":"Fixture bank transfer instructions"}');
update ops.service_offer_policy set enabled=true,terms_version='publication-fixture';
set local role authenticated;
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000002","aal":"aal2"}';
select is(public.approve_service_offer(current_setting('phs.share.quote')::uuid,2,gen_random_uuid(),repeat('d',64))->>'id',
 current_setting('phs.share.quote'),'payment activation promotes the same quotation once approved');
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(public.express_customer_summary()->>'payment_open','true','activating approved terms and manual payment enables Pay Now');
select is(public.portal_read('quote',current_setting('phs.share.quote')::uuid)->>'total_cents','20000','activation preserves the published amount after a catalog change');
select set_config('phs.share.invoice',public.accept_quote(current_setting('phs.share.quote')::uuid,3,'publication-fixture')->>'invoiceId',true);
select is(public.portal_read('invoice',current_setting('phs.share.invoice')::uuid)->>'total_cents','20000','customer acceptance issues an invoice at the published price');
reset role;
select * from finish();
rollback;

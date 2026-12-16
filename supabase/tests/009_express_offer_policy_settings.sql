begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions;
select plan(27);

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

select set_config('phs.owner.revision',ops.service_offer_settings_revision(),true);
select set_config('phs.owner.base',(select id::text from app.service_catalog where code='STUDIO_1BR'),true);
create function pg_temp.approve_policy(p_request uuid,p_revision text default current_setting('phs.owner.revision'),p_confirmed boolean default true,
 p_enabled boolean default true,p_refunds text default 'Fixture refund conditions')
returns jsonb language sql as $$
 select public.approve_service_offer_settings(jsonb_build_object('termsVersion','express-owner-fixture','termsText','Fixture assistance terms',
  'refundTerms',p_refunds,'manualMethod','manual_transfer','paymentInstructions','Fixture invoice instructions'),
  p_enabled,p_confirmed,p_revision,p_request)
$$;

select ok(not has_function_privilege('anon','public.service_offer_settings()','execute'),'anonymous users cannot read approval settings');
select ok(not has_function_privilege('anon','public.approve_service_offer_settings(jsonb,boolean,boolean,text,uuid)','execute'),'anonymous users cannot approve terms');
select ok(not has_function_privilege('authenticated','ops.express_approval_blockers()','execute'),'raw policy helper remains private');
select is((select count(*) from app.properties),0::bigint,'policy activation requires no property inventory');

set local role authenticated;
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000002","aal":"aal2"}';
select throws_ok($$select public.service_offer_settings()$$,'42501',null,'Operations cannot read supervisor settings');
select throws_ok($$select pg_temp.approve_policy(gen_random_uuid())$$,'42501',null,'Operations cannot approve billing policy');
select is(public.express_price_review('e9000000-0000-4000-8000-000000000023')->>'approvalReady','false','unconfigured Express approval is blocked');
select is(public.express_price_review('e9000000-0000-4000-8000-000000000023')->'approvalBlockers',
 '["offer_policy_disabled","billing_policy_missing","refund_terms_missing"]'::jsonb,'the supervisor receives distinct actionable policy blockers');
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000001","aal":"aal1"}';
select throws_ok($$select pg_temp.approve_policy(gen_random_uuid())$$,'42501',null,'Super Administrator needs MFA');
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000001","aal":"aal2"}';
select is(public.service_offer_settings()->>'liveCheckoutEnabled','false','Stripe gate is separately visible');
select throws_ok($$select pg_temp.approve_policy(gen_random_uuid(),p_confirmed=>false)$$,'22023',null,'owner attestation is required');
select throws_ok($$select pg_temp.approve_policy(gen_random_uuid(),p_refunds=>'')$$,'22023',null,'refund conditions cannot be blank');
select is(pg_temp.approve_policy('e9000000-0000-4000-8000-000000000051')->>'enabled','true','MFA supervisor can approve policies and enable offers');
select is(pg_temp.approve_policy('e9000000-0000-4000-8000-000000000051')->>'termsVersion','express-owner-fixture','identical retry returns original approval');
select throws_ok($$select pg_temp.approve_policy(gen_random_uuid())$$,'40001',null,'stale policy review cannot overwrite a newer approval');
select throws_ok($$select pg_temp.approve_policy(gen_random_uuid(),public.service_offer_settings()->>'revision',p_refunds=>'Changed terms')$$,
 '23514',null,'approved terms versions are immutable');
select is(public.service_offer_settings()->>'liveCheckoutEnabled','false','approval leaves the Stripe gate off');
select is(public.service_offer_settings()->>'termsVersion','express-owner-fixture','offer terms match the approved billing version');
select is(public.express_price_review('e9000000-0000-4000-8000-000000000023')->>'approvalReady','true','approval is ready with Stripe still disabled');

set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000002","aal":"aal2"}';
select set_config('phs.owner.quote',public.express_catalog_command('e9000000-0000-4000-8000-000000000023',1,gen_random_uuid(),
 'available',true,array[current_setting('phs.owner.base')::uuid],repeat('f',64))->>'quoteId',true);
reset role;
select is((select total_cents from app.quotes where id=current_setting('phs.owner.quote')::uuid),22500::bigint,'Operations can publish the $225 catalog offer without a property');
select is((select count(*) from app.housing_matches),0::bigint,'approval creates no property match');
select is((select enabled from ops.offer_invitation_policy),false,'automatic email delivery stays gated');
select is((select count(*) from ops.audit_logs where action='settings.offer_policy_approved'
  and actor_id='e9000000-0000-4000-8000-000000000001'),1::bigint,'the supervisor is recorded once in the audit log');
select is((select edited_by::text from app.business_settings where code='billing_policy'),'e9000000-0000-4000-8000-000000000001','billing tracks the approving administrator');

set local role authenticated;
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(public.portal_read('quote',current_setting('phs.owner.quote')::uuid)->>'can_accept','true','customer still has to accept terms before an invoice');
select ok((public.portal_read('quote',current_setting('phs.owner.quote')::uuid)->>'terms_text') like '%Fixture refund conditions','published quote snapshots approved refunds');
select set_config('phs.owner.invoice',public.accept_quote(current_setting('phs.owner.quote')::uuid,2,'express-owner-fixture')->>'invoiceId',true);
select is(public.portal_read('invoice',current_setting('phs.owner.invoice')::uuid)->>'payment_instructions','Fixture invoice instructions',
 'the authorized manual method works independently from Stripe');
reset role;
select * from finish();
rollback;

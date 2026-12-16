begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions;
select plan(45);

insert into auth.users(id,email,email_confirmed_at) values
 ('e8000000-0000-4000-8000-000000000001','express-admin@example.test',now()),
 ('e8000000-0000-4000-8000-000000000002','express-studio@example.test',now()),
 ('e8000000-0000-4000-8000-000000000003','express-larger@example.test',now()),
 ('e8000000-0000-4000-8000-000000000004','express-house@example.test',now()),
 ('e8000000-0000-4000-8000-000000000005','express-support@example.test',now()),
 ('e8000000-0000-4000-8000-000000000006','express-supervisor@example.test',now());
select ops.provision_staff('e8000000-0000-4000-8000-000000000006','super_admin','Express supervisor fixture',true);
select ops.provision_staff('e8000000-0000-4000-8000-000000000001','admin','Express operations fixture',true);
select ops.provision_staff('e8000000-0000-4000-8000-000000000005','finance_officer','Express finance fixture',true);
insert into app.profiles(user_id,display_name) values
 ('e8000000-0000-4000-8000-000000000002','Studio fixture'),
 ('e8000000-0000-4000-8000-000000000003','Larger fixture'),
 ('e8000000-0000-4000-8000-000000000004','House fixture');
insert into app.customers(id,auth_user_id,first_name,last_name,email,preference,status) values
 ('e8000000-0000-4000-8000-000000000012','e8000000-0000-4000-8000-000000000002','Studio','Fixture','express-studio@example.test','email','active'),
 ('e8000000-0000-4000-8000-000000000013','e8000000-0000-4000-8000-000000000003','Larger','Fixture','express-larger@example.test','email','active'),
 ('e8000000-0000-4000-8000-000000000014','e8000000-0000-4000-8000-000000000004','House','Fixture','express-house@example.test','email','active');
insert into app.screening_requests(id,customer_id,assigned_to,prior_evictions,verifiable_income,budget_cents,bedrooms,housing_type,city_or_area,move_timeframe,funds_status)
select ('e8000000-0000-4000-8000-00000000002'||n)::uuid,
 ('e8000000-0000-4000-8000-00000000001'||n)::uuid,'e8000000-0000-4000-8000-000000000001',false,true,
 budget,bedrooms,kind,'Fixture City','flexible','yes' from (values(2,195000,0,'studio'),(3,220000,2,'larger'),(4,295000,3,'house')) answers(n,budget,bedrooms,kind);

create function pg_temp.issue(p_screening integer,p_code text,p_kind text default 'none',p_value integer default 0,p_reason text default null,
 p_request uuid default gen_random_uuid(),p_override text default null,p_previous uuid default null)
returns jsonb language sql as $$
 select public.express_catalog_command(('e8000000-0000-4000-8000-00000000002'||p_screening)::uuid,
   case when p_previous is null then 1 else 3 end,p_request,'available',true,
   array[current_setting('phs.catalog.'||lower(p_code))::uuid],replace(p_request::text,'-','')||replace(p_request::text,'-',''),
   p_override,p_kind,p_value,p_reason,p_previous,case when p_previous is not null then 2 end)
$$;
select set_config('phs.catalog.studio_1br',(select id::text from app.service_catalog where code='STUDIO_1BR'),true);
select set_config('phs.catalog.two_plus_br',(select id::text from app.service_catalog where code='TWO_PLUS_BR'),true);
select set_config('phs.catalog.single_family',(select id::text from app.service_catalog where code='SINGLE_FAMILY'),true);
select ops.configure_billing_policy('{"termsVersion":"catalog-unapproved-refunds","termsText":"Fixture terms","manualMethod":"manual_transfer","paymentInstructions":"Fixture instructions"}');
update ops.service_offer_policy set enabled=true,terms_version='catalog-unapproved-refunds',deposit_kind='percentage',deposit_value=2000;
select is((select count(*) from app.properties),0::bigint,'catalog fixtures start without property inventory');

set local role authenticated;
set local request.jwt.claims='{"sub":"e8000000-0000-4000-8000-000000000005","aal":"aal2"}';
select throws_ok($$select pg_temp.issue(2,'STUDIO_1BR')$$,'42501',null,'finance staff cannot approve services');
set local request.jwt.claims='{"sub":"e8000000-0000-4000-8000-000000000001","aal":"aal1"}';
select throws_ok($$select pg_temp.issue(2,'STUDIO_1BR')$$,'42501',null,'staff without MFA cannot approve services');
set local request.jwt.claims='{"sub":"e8000000-0000-4000-8000-000000000001","aal":"aal2"}';
select is(public.express_price_review('e8000000-0000-4000-8000-000000000022')->>'approvalReady','false','approval screen requires approved refund conditions');
select throws_ok($$select pg_temp.issue(2,'STUDIO_1BR')$$,'23514','Approved refund conditions required','server denies approval without refund conditions');
reset role;
select ops.configure_billing_policy('{"termsVersion":"catalog-fixture","termsText":"Fixture assistance terms","manualMethod":"manual_transfer","paymentInstructions":"Fixture instructions","refundTerms":"Fixture refund conditions"}');
update ops.service_offer_policy set terms_version='catalog-fixture';

set local role authenticated;
set local request.jwt.claims='{"sub":"e8000000-0000-4000-8000-000000000001","aal":"aal2"}';
select is(public.express_price_review('e8000000-0000-4000-8000-000000000022')->'row'->>'base_code','STUDIO_1BR','studio maps to its active catalog base');
select is(public.express_price_review('e8000000-0000-4000-8000-000000000023')->'row'->>'base_code','TWO_PLUS_BR','two bedrooms map to the larger base');
select is(public.express_price_review('e8000000-0000-4000-8000-000000000024')->'row'->>'base_code','SINGLE_FAMILY','house maps to the single-family base');
select is(public.express_catalog_command('e8000000-0000-4000-8000-000000000024',1,gen_random_uuid(),'pending_review')->>'quoteId',null,'pending decision creates no payable offer');
select is(public.express_catalog_command('e8000000-0000-4000-8000-000000000024',1,gen_random_uuid(),'available')->>'quoteId',null,'availability alone creates no payable offer');
select throws_ok($$select public.express_catalog_command('e8000000-0000-4000-8000-000000000024',1,gen_random_uuid(),'unavailable',true)$$,
 '22023',null,'unavailable cannot be an approval');
select throws_ok($$select pg_temp.issue(4,'STUDIO_1BR')$$,'22023','Record why this base service was selected','a service override requires a reason');
select throws_ok($$select pg_temp.issue(2,'STUDIO_1BR','fixed',100)$$,'22023',null,'individual discounts require a reason');
select set_config('phs.catalog.studio_quote',pg_temp.issue(2,'STUDIO_1BR','fixed',2500,'Fixture adjustment',
 'e8000000-0000-4000-8000-000000000050')->>'quoteId',true);
select is(pg_temp.issue(2,'STUDIO_1BR','fixed',2500,'Fixture adjustment','e8000000-0000-4000-8000-000000000050')->>'quoteId',
 current_setting('phs.catalog.studio_quote'),'approval retry returns the original quote');
select set_config('phs.catalog.larger_previous',pg_temp.issue(3,'TWO_PLUS_BR')->>'quoteId',true);
select set_config('phs.catalog.larger_quote',pg_temp.issue(3,'TWO_PLUS_BR','percent',1000,'Fixture ten percent',gen_random_uuid(),
 null,current_setting('phs.catalog.larger_previous')::uuid)->>'quoteId',true);
select throws_ok($$select pg_temp.issue(3,'TWO_PLUS_BR','none',0,null,gen_random_uuid(),null,current_setting('phs.catalog.larger_previous')::uuid)$$,
 '40001',null,'a stale quote revision cannot replace the winner');
select set_config('phs.catalog.house_quote',pg_temp.issue(4,'SINGLE_FAMILY')->>'quoteId',true);
select is(public.express_customer_management('e8000000-0000-4000-8000-000000000012')->>'total_cents','20000','customer management shows the $200 payable fee');
select is(public.express_customer_management('e8000000-0000-4000-8000-000000000012')->>'budget_cents','195000','rental budget is preserved separately');
select ok(exists(select 1 from jsonb_array_elements(public.billing_list('quotes')->'items') q where q->>'id'=current_setting('phs.catalog.studio_quote')),
 'existing quotation queue includes catalog-only services');
reset role;
select is((select count(*) from app.properties),0::bigint,'approval created no property');
select is((select count(*) from app.housing_matches),0::bigint,'approval created no match');
select is((select count(*) from app.housing_cases),3::bigint,'one existing case per approved screening');
select is((select total_cents from app.quotes where id=current_setting('phs.catalog.studio_quote')::uuid),20000::bigint,'225 less 25 equals 200');
select is((select total_cents from app.quotes where id=current_setting('phs.catalog.larger_quote')::uuid),27000::bigint,'300 less ten percent equals 270');
select is((select total_cents from app.quotes where id=current_setting('phs.catalog.house_quote')::uuid),45000::bigint,'single-family service is priced at 450');

set local role authenticated;
set local request.jwt.claims='{"sub":"e8000000-0000-4000-8000-000000000003","aal":"aal1"}';
select throws_ok($$select public.portal_read('quote',current_setting('phs.catalog.studio_quote')::uuid)$$,'P0002',null,'another customer cannot read the quotation');
select throws_ok($$select public.accept_quote(current_setting('phs.catalog.larger_previous')::uuid,2,'catalog-fixture')$$,'P0002',null,'customer must accept the revised quote');
set local request.jwt.claims='{"sub":"e8000000-0000-4000-8000-000000000002","aal":"aal1"}';
select is(public.express_customer_summary()->>'payment_open','true','approved offer is payable in the correct customer dashboard');
select is(public.current_customer_service_offer()::text,current_setting('phs.catalog.studio_quote'),'portal continuation finds the catalog offer without a property');
select ok((public.portal_read('quote',current_setting('phs.catalog.studio_quote')::uuid)->>'terms_text') like '%Fixture refund conditions','approved refund terms are shown before acceptance');
select is(public.portal_read('quote',current_setting('phs.catalog.studio_quote')::uuid)->>'can_accept','true','customer may accept without a property');
select set_config('phs.catalog.invoice',public.accept_quote(current_setting('phs.catalog.studio_quote')::uuid,2,'catalog-fixture')->>'invoiceId',true);
select is(public.accept_quote(current_setting('phs.catalog.studio_quote')::uuid,2,'catalog-fixture')->>'invoiceId',
 current_setting('phs.catalog.invoice'),'duplicate acceptance returns the original invoice');
select is(public.portal_read('invoice',current_setting('phs.catalog.invoice')::uuid)->>'payment_instructions','Fixture instructions','approved manual payment instructions work without a match');
reset role;
select is((select count(*) from app.invoices),1::bigint,'exactly one invoice is issued');
select is((select sum(line_cents) from app.invoice_items where invoice_id=current_setting('phs.catalog.invoice')::uuid),20000::numeric,'invoice uses exact quote amount');
update ops.stripe_sandbox_configuration set enabled=true,account_id='acct_CatalogFixture';
select set_config('phs.catalog.checkout',public.stripe_checkout_reserve(current_setting('phs.catalog.invoice')::uuid,
 'e8000000-0000-4000-8000-000000000002','balance','acct_CatalogFixture')->>'id',true);
select is((select amount_cents from ops.stripe_checkouts where id=current_setting('phs.catalog.checkout')::uuid),20000::bigint,'Checkout charges the same amount');
select ok(public.stripe_checkout_bind(current_setting('phs.catalog.checkout')::uuid,'cs_test_CatalogFixture'),'session binds to provider reservation');
select is(public.stripe_record_event('evt_CatalogFixture','acct_CatalogFixture','paid','cs_test_CatalogFixture',
 current_setting('phs.catalog.checkout')::uuid,current_setting('phs.catalog.invoice')::uuid,'pi_CatalogFixture',20000,'usd'),
 'handled','verified provider evidence settles the catalog service');
select is(public.service_document(current_setting('phs.catalog.invoice')::uuid,
 (select id from app.payments where invoice_id=current_setting('phs.catalog.invoice')::uuid))->>'amountCents','20000','receipt agrees with the verified settled amount');
select is((select state from ops.service_bookings where invoice_id=current_setting('phs.catalog.invoice')::uuid),'fully_paid','settlement creates service processing without a match');

set local role authenticated;
set local request.jwt.claims='{"sub":"e8000000-0000-4000-8000-000000000002","aal":"aal1"}';
select is(public.portal_read('case',(public.portal_read('quote',current_setting('phs.catalog.studio_quote')::uuid)->>'case_id')::uuid)->>'next_step',
 'The housing team can now process your paid housing assistance service.','settled catalog offer shows service processing in the portal');
select throws_ok($$select public.rental_application_read(false,current_setting('phs.catalog.invoice')::uuid)$$,
 'P0002',null,'a paid catalog service does not unlock a rental application');
set local request.jwt.claims='{"sub":"e8000000-0000-4000-8000-000000000001","aal":"aal2"}';
select set_config('phs.catalog.house_revised',pg_temp.issue(4,'TWO_PLUS_BR','none',0,null,gen_random_uuid(),
 'Customer requested a different assistance package',current_setting('phs.catalog.house_quote')::uuid)->>'quoteId',true);
select is(public.express_price_review('e8000000-0000-4000-8000-000000000024')->'row'->>'service_override_reason',
 'Customer requested a different assistance package','authorized override reason is retained with the revised price');
select is(public.express_catalog_command('e8000000-0000-4000-8000-000000000024',3,gen_random_uuid(),'unavailable',
 p_revision=>current_setting('phs.catalog.house_revised')::uuid,p_revision_version=>2)->>'availability','unavailable','unavailable saves and supersedes the issued offer');
set local request.jwt.claims='{"sub":"e8000000-0000-4000-8000-000000000004","aal":"aal1"}';
select is(public.express_customer_summary()->>'payment_open','false','cancelled catalog offer cannot initiate payment');
set local request.jwt.claims='{"sub":"e8000000-0000-4000-8000-000000000003","aal":"aal1"}';
reset role;
update app.quotes set published_at=now()-interval '2 days',expires_at=now()-interval '1 day'
 where id=current_setting('phs.catalog.larger_quote')::uuid;
set local role authenticated;
select throws_ok($$select public.accept_quote(current_setting('phs.catalog.larger_quote')::uuid,2,'catalog-fixture')$$,'23514',null,'expired catalog offer cannot be accepted');
reset role;
select * from finish();
rollback;

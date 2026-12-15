begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions;
select plan(32);

insert into auth.users(id,email,email_confirmed_at) values
 ('e7000000-0000-4000-8000-000000000001','price-supervisor@example.test',now()),
 ('e7000000-0000-4000-8000-000000000002','price-operations@example.test',now()),
 ('e7000000-0000-4000-8000-000000000003','price-customer@example.test',now()),
 ('e7000000-0000-4000-8000-000000000004','price-other@example.test',now());
select ops.provision_staff('e7000000-0000-4000-8000-000000000001','super_admin','Pricing supervisor fixture',true);
select ops.provision_staff('e7000000-0000-4000-8000-000000000002','admin','Pricing operations fixture',true);
insert into app.profiles(user_id,display_name) values
 ('e7000000-0000-4000-8000-000000000003','Customer fixture'),('e7000000-0000-4000-8000-000000000004','Other fixture');
insert into app.customers(id,auth_user_id,first_name,last_name,email,preference,status) values
 ('e7000000-0000-4000-8000-000000000013','e7000000-0000-4000-8000-000000000003','Customer','Fixture','price-customer@example.test','email','active'),
 ('e7000000-0000-4000-8000-000000000014','e7000000-0000-4000-8000-000000000004','Other','Fixture','price-other@example.test','email','active');
insert into app.screening_requests(id,customer_id,assigned_to,prior_evictions,verifiable_income,budget_cents,bedrooms,housing_type,city_or_area,move_timeframe,funds_status) values
 ('e7000000-0000-4000-8000-000000000021','e7000000-0000-4000-8000-000000000013',null,false,true,180000,1,'studio','Example City','flexible','yes'),
 ('e7000000-0000-4000-8000-000000000022','e7000000-0000-4000-8000-000000000014','e7000000-0000-4000-8000-000000000001',false,true,230000,2,null,'Example City','flexible','yes');
insert into app.landlords(id,display_name,state,verified_at,verified_by,verification_ref) values
 ('e7000000-0000-4000-8000-000000000031','Landlord fixture','active',now(),'e7000000-0000-4000-8000-000000000001','Fixture authority');
insert into app.properties(id,landlord_id,label,housing_type,address_line,city,region,postal_code,bedrooms,rent_cents,state,verified_at,verified_by,valid_until,verification_ref)
values('e7000000-0000-4000-8000-000000000032','e7000000-0000-4000-8000-000000000031','Rental fixture','apartment','1 Test Way',
 'Example City','DC','20001',1,150000,'verified',now(),'e7000000-0000-4000-8000-000000000001',now()+interval '1 day','Fixture availability');
select ops.configure_billing_policy('{"termsVersion":"fixture-express-price","termsText":"Fixture terms","manualMethod":"manual_transfer","paymentInstructions":"Fixture transfer"}');
update ops.service_offer_policy set enabled=true,terms_version='fixture-express-price',deposit_kind='percentage',deposit_value=2000;

select is(ops.screening_base_service('studio',0),'STUDIO_1BR','studio maps to stable catalog code');
select is(ops.screening_base_service('larger',3),'TWO_PLUS_BR','larger housing maps to stable catalog code');
select is(ops.screening_base_service('house',1),'SINGLE_FAMILY','a house keeps its screening type');
select is(ops.screening_base_service('studio',2),null,'contradictory bedrooms require confirmation');
select is(ops.screening_base_service(null,2),null,'a missing type requires confirmation');

select set_config('phs.price.addon',(select id::text from app.service_catalog where code='INCOME_ASSISTANCE'),true);
select set_config('phs.price.other_base',(select id::text from app.service_catalog where code='TWO_PLUS_BR'),true);
create function pg_temp.issue_price(p_key uuid,p_kind text,p_value integer,p_reason text,p_revision uuid default null,p_version integer default null)
returns jsonb language sql as $$
  select public.express_price_command('e7000000-0000-4000-8000-000000000021',case when p_revision is null then 1 else 3 end,
    p_key,'approve','e7000000-0000-4000-8000-000000000032',array[current_setting('phs.price.addon')::uuid],true,
    'Availability fixture',replace(p_key::text,'-','')||replace(p_key::text,'-',''),false,p_kind,p_value,p_reason,p_revision,p_version)
$$;

set local role authenticated;
set local request.jwt.claims='{"sub":"e7000000-0000-4000-8000-000000000002","aal":"aal1"}';
select throws_ok($$select pg_temp.issue_price(gen_random_uuid(),'fixed',100,'Fixture concession')$$,'42501',null,'discount requires staff MFA');
set local request.jwt.claims='{"sub":"e7000000-0000-4000-8000-000000000001","aal":"aal2"}';
select throws_ok($$select public.express_price_command('e7000000-0000-4000-8000-000000000022',1,gen_random_uuid(),'approve',
 'e7000000-0000-4000-8000-000000000032',array[current_setting('phs.price.other_base')::uuid],true,'Fixture',repeat('d',64))$$,
 '22023','Confirm the base service for an ambiguous screening','staff must explicitly confirm an ambiguous screening');
set local request.jwt.claims='{"sub":"e7000000-0000-4000-8000-000000000002","aal":"aal2"}';
select is(public.express_price_review('e7000000-0000-4000-8000-000000000021')->'row'->>'base_code','STUDIO_1BR','staff review gets the mapped code');
select throws_ok($$select public.express_customer_management('e7000000-0000-4000-8000-000000000014')$$,'P0002',null,'other customer pricing remains out of scope');
select throws_ok($$select public.express_price_command('e7000000-0000-4000-8000-000000000021',1,gen_random_uuid(),'approve',
 'e7000000-0000-4000-8000-000000000032',array[current_setting('phs.price.other_base')::uuid],true,'Fixture',repeat('c',64))$$,
 '22023',null,'browser cannot override an unambiguous base type');
select throws_ok($$select pg_temp.issue_price(gen_random_uuid(),'fixed',100,null)$$,'22023',null,'discount requires a reason');
select throws_ok($$select pg_temp.issue_price(gen_random_uuid(),'fixed',30000,'Fixture excessive')$$,'22023',null,'discount cannot consume the total');
select throws_ok($$select pg_temp.issue_price(gen_random_uuid(),'percent',10000,'Fixture excessive')$$,'22023',null,'100 percent discount is rejected');
select set_config('phs.price.original_quote',pg_temp.issue_price('e7000000-0000-4000-8000-000000000051','fixed',2500,'Fixture fixed discount')->>'quoteId',true);
select is(public.express_price_review('e7000000-0000-4000-8000-000000000021')->'row'->>'original_cents','30000','catalog snapshot includes automatically selected base and add-on');
select is(public.express_customer_management('e7000000-0000-4000-8000-000000000013')->>'total_cents','27500','fixed discount is authoritative on the customer record');
select ok((public.list_express_customers(null,null,null)->'items'->0->'express') is not null,'compact customer list receives scoped pricing');
select set_config('phs.price.revision',pg_temp.issue_price('e7000000-0000-4000-8000-000000000052','percent',1000,'Fixture percentage',
 current_setting('phs.price.original_quote')::uuid,2)->>'quoteId',true);
select is(pg_temp.issue_price('e7000000-0000-4000-8000-000000000052','percent',1000,'Fixture percentage',
 current_setting('phs.price.original_quote')::uuid,2)->>'quoteId',current_setting('phs.price.revision'),'revision retries return the same offer');
select throws_ok($$select pg_temp.issue_price(gen_random_uuid(),'fixed',100,'Fixture stale',current_setting('phs.price.original_quote')::uuid,2)$$,
 '40001',null,'stale revision cannot replace the concurrent winner');
reset role;
select is((select status from app.quotes where id=current_setting('phs.price.original_quote')::uuid),'superseded','old offer remains in history');
select is((select total_cents from app.quotes where id=current_setting('phs.price.original_quote')::uuid),27500::bigint,'old offer fee snapshot stays immutable');
select is((select unit_cents from app.service_catalog where code='STUDIO_1BR'),22500::bigint,'discount leaves the catalog untouched');
select is((select sum(line_cents) from app.quote_items where quote_id=current_setting('phs.price.revision')::uuid),27000::numeric,'percentage is allocated to the published lines');
set local role authenticated;
set local request.jwt.claims='{"sub":"e7000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(public.express_customer_summary()->>'discount_cents','3000','customer sees the revised discount without staff metadata');
select throws_ok($$select public.accept_quote(current_setting('phs.price.original_quote')::uuid,2,'fixture-express-price')$$,
 'P0002',null,'replaced offer must be accepted again');
select set_config('phs.price.invoice',public.accept_quote(current_setting('phs.price.revision')::uuid,2,'fixture-express-price')->>'invoiceId',true);
select is(public.service_invoice_details(current_setting('phs.price.invoice')::uuid)->>'depositRemaining','5400','deposit derives from the discounted total');
reset role;
select is((select sum(line_cents) from app.invoice_items where invoice_id=current_setting('phs.price.invoice')::uuid),27000::numeric,'invoice line sum equals the revised quote');
update ops.stripe_sandbox_configuration set enabled=true,account_id='acct_PriceFixture';
select set_config('phs.price.checkout',public.stripe_checkout_reserve(current_setting('phs.price.invoice')::uuid,
 'e7000000-0000-4000-8000-000000000003','balance','acct_PriceFixture')->>'id',true);
select is((select amount_cents from ops.stripe_checkouts where id=current_setting('phs.price.checkout')::uuid),27000::bigint,
 'the Checkout reservation uses the net invoice amount');
select ok(public.stripe_checkout_bind(current_setting('phs.price.checkout')::uuid,'cs_test_PriceFixture'),'session is bound to its net reservation');
select is(public.stripe_record_event('evt_OldPrice','acct_PriceFixture','paid','cs_test_PriceFixture',
 current_setting('phs.price.checkout')::uuid,current_setting('phs.price.invoice')::uuid,'pi_PriceFixture',27500,'usd'),
 'mismatch','provider evidence for the former price cannot settle the invoice');
select is(public.stripe_record_event('evt_NetPrice','acct_PriceFixture','paid','cs_test_PriceFixture',
 current_setting('phs.price.checkout')::uuid,current_setting('phs.price.invoice')::uuid,'pi_PriceFixture',27000,'usd'),
 'handled','verified provider evidence for the net amount settles the invoice');
select is(public.service_document(current_setting('phs.price.invoice')::uuid,
 (select id from app.payments where invoice_id=current_setting('phs.price.invoice')::uuid))->>'amountCents',
 '27000','receipt shows the verified net settlement');
set local role authenticated;
set local request.jwt.claims='{"sub":"e7000000-0000-4000-8000-000000000002","aal":"aal2"}';
select throws_ok($$select pg_temp.issue_price(gen_random_uuid(),'fixed',100,'Fixture accepted',current_setting('phs.price.revision')::uuid,2)$$,
 '23505',null,'an accepted invoice cannot be repriced');
reset role;
select * from finish();
rollback;

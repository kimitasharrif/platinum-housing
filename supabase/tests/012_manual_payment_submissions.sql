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
    true,array[current_setting('phs.prepare.base')::uuid],p_discount_kind=>'none',
    p_revision=>p_quote,p_revision_version=>p_quote_version)
$$;


insert into auth.users(id,email,email_confirmed_at) values('e9000000-0000-4000-8000-000000000004','other-quote-customer@example.test',now());
insert into app.profiles(user_id,display_name) values('e9000000-0000-4000-8000-000000000004','Other quotation test customer');
insert into app.customers(id,auth_user_id,first_name,last_name,email,preference,status)
 values('e9000000-0000-4000-8000-000000000014','e9000000-0000-4000-8000-000000000004','Other','Fixture','other-quote-customer@example.test','email','active');


insert into auth.users(id,email,email_confirmed_at) values
 ('e9000000-0000-4000-8000-000000000005','manual-finance@example.test',now());
select ops.provision_staff('e9000000-0000-4000-8000-000000000005','finance_officer','Payment verifier fixture',true);

select ok(not has_function_privilege('anon','public.submit_manual_payment(uuid,uuid,text,bigint,timestamptz,text,text,text)','execute'),'anonymous reporting denied');
select ok(not has_table_privilege('authenticated','ops.manual_payment_evidence','SELECT'),'direct proof-table access denied');
select is((select checkout_enabled from ops.stripe_live_configuration),false,'Stripe starts off');
select is((select enabled from ops.offer_invitation_policy),false,'invitation sending stays off');

set local role authenticated;
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000002","aal":"aal2"}';
select set_config('phs.manual.quote',pg_temp.prepare('e9000000-0000-4000-8000-000000000091')->>'quoteId',true);
select public.publish_quotation(current_setting('phs.manual.quote')::uuid,1,gen_random_uuid());
select throws_ok($$select public.approve_service_offer(current_setting('phs.manual.quote')::uuid,2,gen_random_uuid(),repeat('e',64))$$,
 '23514',null,'activation waits for approved billing terms');
reset role;
select ops.configure_billing_policy('{"termsVersion":"manual-fixture","termsText":"Fixture service terms","refundTerms":"Fixture refund conditions","manualMethod":"manual_transfer","paymentInstructions":"Fixture transfer instructions"}');
update ops.service_offer_policy set enabled=true,terms_version='manual-fixture';
set local role authenticated;
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000002","aal":"aal2"}';
select is(public.approve_service_offer(current_setting('phs.manual.quote')::uuid,2,gen_random_uuid(),repeat('f',64))->>'id',
 current_setting('phs.manual.quote'),'activate existing published quotation with Stripe disabled');
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(public.express_customer_summary()->>'payment_open','true','approved manual method enables Pay Now for customer');
select ok((public.portal_read('quote',current_setting('phs.manual.quote')::uuid)->>'terms_text') like '%Fixture refund conditions',
 'customer sees refund terms before accepting');
select set_config('phs.manual.invoice',public.accept_quote(current_setting('phs.manual.quote')::uuid,3,'manual-fixture')->>'invoiceId',true);
select is(public.portal_read('invoice',current_setting('phs.manual.invoice')::uuid)->>'payment_instructions','Fixture transfer instructions','approved manual instructions appear on invoice');
select is(public.portal_read('invoice',current_setting('phs.manual.invoice')::uuid)->>'manual_method','manual_transfer','invoice displays the approved manual method');
select throws_ok($$select public.submit_manual_payment(current_setting('phs.manual.invoice')::uuid,gen_random_uuid(),'X-REF',1000,now())$$,
 '22023',null,'reference alone is insufficient evidence');
select throws_ok($$select public.submit_manual_payment(current_setting('phs.manual.invoice')::uuid,gen_random_uuid(),'X-REF',1000,now()+interval '1 day','Fixture evidence')$$,
 '22023',null,'future payment dates are rejected');
select throws_ok($$select public.submit_manual_payment(current_setting('phs.manual.invoice')::uuid,gen_random_uuid(),'X-IMAGE',1000,now(),null,'image/png','c29tZXRleHQ=')$$,
 '22023',null,'a false image content type is rejected');
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000004","aal":"aal1"}';
select throws_ok($$select public.submit_manual_payment(current_setting('phs.manual.invoice')::uuid,gen_random_uuid(),'OTHER-REF',1000,now(),'Other account proof')$$,
 'P0002',null,'a different customer cannot report on the invoice');
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000003","aal":"aal1"}';
select set_config('phs.manual.first','e9000000-0000-4000-8000-000000000092',true);
select set_config('phs.manual.image','iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+kvX8AAAAASUVORK5CYII=',true);
select is(public.submit_manual_payment(current_setting('phs.manual.invoice')::uuid,current_setting('phs.manual.first')::uuid,
 'TEST-MANUAL-1',10000,now(),'Fixture transaction details','image/png',current_setting('phs.manual.image'))->>'status','pending','customer reports the first partial payment');
select is(public.submit_manual_payment(current_setting('phs.manual.invoice')::uuid,current_setting('phs.manual.first')::uuid,
 'TEST-MANUAL-1',10000,now(),'Fixture transaction details','image/png',current_setting('phs.manual.image'))->>'id',
 current_setting('phs.manual.first'),'identical retry returns existing payment');
select is(public.portal_read('invoice',current_setting('phs.manual.invoice')::uuid)->>'verified_cents','0','payment report does not credit the invoice');
select is(public.service_document(current_setting('phs.manual.invoice')::uuid,current_setting('phs.manual.first')::uuid),null::jsonb,'customer cannot get a pending receipt');
select throws_ok($$select public.submit_manual_payment(current_setting('phs.manual.invoice')::uuid,gen_random_uuid(),'EXCESS-REF',13000,now(),'Fixture evidence')$$,
 '23514',null,'pending reports cannot collectively exceed the balance');
select throws_ok($$select public.submit_manual_payment(current_setting('phs.manual.invoice')::uuid,gen_random_uuid(),'TEST-MANUAL-1',100,now(),'Duplicate protected reference')$$,
 '23505',null,'duplicate references do not create a second payment');
select throws_ok($$select public.review_manual_payment_evidence(current_setting('phs.manual.first')::uuid)$$,'42501',null,'customer cannot access staff evidence endpoint');
select throws_ok($$select public.billing_command('payment.review',current_setting('phs.manual.first')::uuid,
 '{"expectedStatus":"pending","decision":"verified","reason":"Unauthorized self verification"}',gen_random_uuid())$$,
 '42501',null,'customer cannot verify their own payment');

set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000002","aal":"aal2"}';
select throws_ok($$select public.review_manual_payment_evidence(current_setting('phs.manual.first')::uuid)$$,'42501',null,'Operations cannot read financial proof without verifier permission');
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000005","aal":"aal1"}';
select throws_ok($$select public.review_manual_payment_evidence(current_setting('phs.manual.first')::uuid)$$,'42501',null,'Finance must use MFA for evidence access');
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000005","aal":"aal2"}';
select is(public.review_manual_payment_evidence(current_setting('phs.manual.first')::uuid)->>'mediaType','image/png','verifier can read supporting evidence');
select is(public.billing_command('payment.review',current_setting('phs.manual.first')::uuid,
 '{"expectedStatus":"pending","decision":"verified","reason":"Confirmed against fixture bank records"}',gen_random_uuid())->>'status',
 'verified','existing independent verifier approves payment');
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(public.portal_read('invoice',current_setting('phs.manual.invoice')::uuid)->>'status','part_paid','verified partial payment produces part-paid invoice');
select is(public.service_document(current_setting('phs.manual.invoice')::uuid,current_setting('phs.manual.first')::uuid)->>'amountCents',
 '10000','verified payment alone yields a receipt');
select is(public.service_document(current_setting('phs.manual.invoice')::uuid,current_setting('phs.manual.first')::uuid)->>'remainingCents',
 '12500','receipt shows the real outstanding balance');
select set_config('phs.manual.second',public.submit_manual_payment(current_setting('phs.manual.invoice')::uuid,gen_random_uuid(),
 'TEST-MANUAL-2',3000,now(),'Fixture evidence for the second payment')->>'id',true);
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000005","aal":"aal2"}';
select is(public.billing_command('payment.review',current_setting('phs.manual.second')::uuid,
 '{"expectedStatus":"pending","decision":"rejected","reason":"Fixture transaction missing from records"}',gen_random_uuid())->>'status',
 'rejected','verifier can reject a reported payment');
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(public.service_document(current_setting('phs.manual.invoice')::uuid,current_setting('phs.manual.second')::uuid),null::jsonb,'rejected report cannot generate a receipt');
select is(public.portal_read('invoice',current_setting('phs.manual.invoice')::uuid)->>'verified_cents','10000','rejection leaves verified balance intact');
select set_config('phs.manual.balance',public.submit_manual_payment(current_setting('phs.manual.invoice')::uuid,gen_random_uuid(),
 'TEST-MANUAL-BALANCE',12500,now(),'Fixture final balance evidence')->>'id',true);
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000005","aal":"aal2"}';
select public.billing_command('payment.review',current_setting('phs.manual.balance')::uuid,
 '{"expectedStatus":"pending","decision":"verified","reason":"Fixture remainder independently confirmed"}',gen_random_uuid());
set local request.jwt.claims='{"sub":"e9000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(public.portal_read('invoice',current_setting('phs.manual.invoice')::uuid)->>'status','paid','verified remainder settles the invoice');
reset role;
select is((select count(*) from ops.audit_logs where action='payment.submitted'),3::bigint,'each unique submission has an audit event');
select is((select count(*) from ops.audit_logs where action='payment.evidence_read'),1::bigint,'proof access is audited');
update app.payments set verified_at=now()-interval '31 days' where id=current_setting('phs.manual.first')::uuid;
select is(ops.purge_manual_payment_evidence(10),1,'operator can purge expired proof without deleting payments');
select is((select status from app.payments where id=current_setting('phs.manual.first')::uuid),'verified','proof cleanup preserves financial ledger');
select * from finish();
rollback;

begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions;
select plan(91);
insert into auth.users(id,email,email_confirmed_at) values
 ('a5000000-0000-4000-8000-000000000001','application-staff@example.test',now()),
 ('a5000000-0000-4000-8000-000000000002','application-finance@example.test',now()),
 ('a5000000-0000-4000-8000-000000000003','application-tenant@example.test',now()),
 ('a5000000-0000-4000-8000-000000000004','application-other@example.test',now()),
 ('a5000000-0000-4000-8000-000000000005','application-operator@example.test',now());
select ops.provision_staff('a5000000-0000-4000-8000-000000000001','super_admin','Application supervisor fixture',true);
select ops.provision_staff('a5000000-0000-4000-8000-000000000002','finance_officer','Application finance fixture',true);
insert into app.profiles(user_id,display_name) values
 ('a5000000-0000-4000-8000-000000000003','Applicant fixture'),
 ('a5000000-0000-4000-8000-000000000004','Other fixture');
insert into app.customers(id,auth_user_id,first_name,last_name,email,phone,preference,status) values
 ('a5000000-0000-4000-8000-000000000013','a5000000-0000-4000-8000-000000000003','Sample','Tenant','application-tenant@example.test','+12025550101','email','active'),
 ('a5000000-0000-4000-8000-000000000014','a5000000-0000-4000-8000-000000000004','Other','Tenant','application-other@example.test',null,'email','active');
insert into app.screening_requests(id,customer_id,prior_evictions,verifiable_income,budget_cents,bedrooms,city_or_area,move_timeframe,funds_status)
 values('a5000000-0000-4000-8000-000000000021','a5000000-0000-4000-8000-000000000013',false,true,180000,1,'Example City','flexible','yes');
insert into app.housing_cases(id,screening_id,assigned_to,status)
 values('a5000000-0000-4000-8000-000000000031','a5000000-0000-4000-8000-000000000021','a5000000-0000-4000-8000-000000000001','matched');
insert into app.landlords(id,display_name,state,verified_at,verified_by,verification_ref)
 values('a5000000-0000-4000-8000-000000000041','Example landlord','active',now(),
 'a5000000-0000-4000-8000-000000000001','Fixture landlord authority');
insert into app.properties(id,landlord_id,label,housing_type,address_line,city,region,postal_code,bedrooms,rent_cents,state,verified_at,verified_by,valid_until,verification_ref)
 values('a5000000-0000-4000-8000-000000000042','a5000000-0000-4000-8000-000000000041','Example rental','apartment','1 Test Way','Example City','DC','20001',1,150000,'verified',now(),
 'a5000000-0000-4000-8000-000000000001',now()+interval '1 day','Fixture availability');
insert into app.housing_matches(id,case_id,property_id,state,verified_at,presented_at,created_by,rationale)
 values('a5000000-0000-4000-8000-000000000043','a5000000-0000-4000-8000-000000000031','a5000000-0000-4000-8000-000000000042','presented',now(),now(),'a5000000-0000-4000-8000-000000000001','Fixture rationale');

select ops.configure_billing_policy('{"termsVersion":"offer-fixture","termsText":"Fixture only","manualMethod":"manual_transfer","paymentInstructions":"Fixture only"}');
insert into app.quotes(id,case_id,match_id,created_by)
values('a5000000-0000-4000-8000-000000000044','a5000000-0000-4000-8000-000000000031',
  'a5000000-0000-4000-8000-000000000043','a5000000-0000-4000-8000-000000000001');
insert into app.quote_items(quote_id,service_id,service_code,label,kind,unit_cents)
select 'a5000000-0000-4000-8000-000000000044',id,code,label,kind,1 from app.service_catalog
where code in ('STUDIO_1BR','INCOME_ASSISTANCE');

create function pg_temp.approve(request_id uuid default 'a5000000-0000-4000-8000-000000000045') returns jsonb
language sql as $$select public.approve_service_offer('a5000000-0000-4000-8000-000000000044',1,request_id,repeat('a',64))$$;

set local role anon;
select throws_ok($$select public.resolve_service_offer(repeat('a',64))$$,'42501',null,'anonymous cannot resolve');
reset role;
set local role authenticated;
set local request.jwt.claims='{"sub":"a5000000-0000-4000-8000-000000000001","aal":"aal1"}';
select throws_ok($$select pg_temp.approve()$$,'42501',null,'approval requires staff MFA');
set local request.jwt.claims='{"sub":"a5000000-0000-4000-8000-000000000001","aal":"aal2"}';
select throws_ok($$select pg_temp.approve()$$,'23514',null,'policy defaults disabled');
reset role;
update ops.service_offer_policy set enabled=true,terms_version='offer-fixture',deposit_kind='percentage',deposit_value=2000;
set local role authenticated;
select lives_ok($$select pg_temp.approve()$$,'authorized administrator approves the existing draft');
select lives_ok($$select pg_temp.approve()$$,'request retry is idempotent');
select throws_ok($$select pg_temp.approve(gen_random_uuid())$$,'23505',null,'independent approval cannot replace an approved offer');
select throws_ok($$select * from ops.service_offers$$,'42501',null,'offer hashes are private');
set local request.jwt.claims='{"sub":"a5000000-0000-4000-8000-000000000004","aal":"aal1"}';
select is(public.resolve_service_offer(repeat('a',64)),null::jsonb,'another customer with the link cannot discover the offer');
select is(public.service_offer_payment_options('a5000000-0000-4000-8000-000000000044'),null::jsonb,'another customer cannot discover amounts');
set local request.jwt.claims='{"sub":"a5000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(public.resolve_service_offer(repeat('0',64)),null::jsonb,'incorrect token is unavailable');
select is(public.resolve_service_offer(repeat('a',64))->>'state','available','verified owner can open the offer');
select is(public.service_offer_payment_options('a5000000-0000-4000-8000-000000000044'),
  '{"depositCents":6000,"totalCents":30000}'::jsonb,'prices and deposit use approved catalog and policy');
reset role;
select is((select extract(epoch from expires_at-published_at)::integer from app.quotes where id='a5000000-0000-4000-8000-000000000044'),259200,'configured expiry is applied');
update app.service_catalog set unit_cents=1 where code='STUDIO_1BR';
select is((select total_cents from app.quotes where id='a5000000-0000-4000-8000-000000000044'),30000::bigint,'price revisions preserve offer history');
set local role authenticated;
select lives_ok($$select public.accept_quote('a5000000-0000-4000-8000-000000000044',2,'offer-fixture')$$,'offer acceptance issues the existing invoice');
reset role;
select is((select count(*) from ops.service_offer_events where quote_id='a5000000-0000-4000-8000-000000000044'),2::bigint,'approval and acceptance preserve history');
select is((select count(*) from ops.service_offer_jobs where quote_id='a5000000-0000-4000-8000-000000000044'),4::bigint,'approval schedules three reminders and one expiration');
select is(public.run_service_offer_jobs(10),0,'automation defaults disabled');
select set_config('phs.offer.invoice',(select id::text from app.invoices where quote_id='a5000000-0000-4000-8000-000000000044'),true);
update ops.stripe_sandbox_configuration set enabled=true,account_id='acct_SandboxFixture';
create function pg_temp.reserve(actor uuid, kind text default 'deposit') returns jsonb
language sql as $$select public.stripe_checkout_reserve(current_setting('phs.offer.invoice')::uuid,actor,kind,'acct_SandboxFixture')$$;
select throws_ok($$select pg_temp.reserve('a5000000-0000-4000-8000-000000000004')$$,'P0002',null,'wrong owner cannot reserve checkout');
select set_config('phs.offer.checkout',(pg_temp.reserve('a5000000-0000-4000-8000-000000000003')->>'id'),true);
select is(pg_temp.reserve('a5000000-0000-4000-8000-000000000003')->>'id',current_setting('phs.offer.checkout'),'repeat request reuses reservation');
select throws_ok($$select pg_temp.reserve('a5000000-0000-4000-8000-000000000003','balance')$$,'23514',null,'concurrent payable mode is blocked');
select ok(public.stripe_checkout_bind(current_setting('phs.offer.checkout')::uuid,'cs_test_SandboxFixture'),'provider session binds to the reservation');
create function pg_temp.stripe(event_id text,amount bigint,currency text default 'usd') returns text
language sql as $$
  select public.stripe_record_event(event_id,'acct_SandboxFixture','paid','cs_test_SandboxFixture',
    current_setting('phs.offer.checkout')::uuid,current_setting('phs.offer.invoice')::uuid,'pi_SandboxFixture',amount,currency)
$$;
select is(pg_temp.stripe('evt_BadAmount',5999),'mismatch','wrong paid amount cannot settle');
select is(pg_temp.stripe('evt_BadCurrency',6000,'eur'),'mismatch','wrong currency cannot settle');
select is(pg_temp.stripe('evt_SandboxFixture',6000),'handled','verified deposit is reconciled into the existing ledger');
select is(pg_temp.stripe('evt_SandboxFixture',6000),'duplicate','webhook replay does not create another ledger entry');
select is((select state from ops.service_bookings where invoice_id=current_setting('phs.offer.invoice')::uuid),'booked','verified deposit books the housing assistance service');
select is((select status from app.invoices where id=current_setting('phs.offer.invoice')::uuid),'part_paid','verified deposit does not settle the invoice');
update ops.service_offer_schedule set enabled=true;
update ops.service_offer_jobs set due_at=now() where kind='reminder_6h';
select is(public.run_service_offer_jobs(10),1,'a due reminder is processed');
select is((select state from ops.service_offer_jobs where kind='reminder_6h'),'skipped','reminder is skipped after the deposit books the service');
select is(pg_temp.reserve('a5000000-0000-4000-8000-000000000003','balance')->>'amount','24000','balance excludes the verified deposit');
set local role authenticated;
select throws_ok($$select public.service_offer_operations()$$,'42501',null,'customer cannot inspect offer operations');
set local request.jwt.claims='{"sub":"a5000000-0000-4000-8000-000000000001","aal":"aal2"}';
select is(public.service_offer_operations()->>'booked','1','staff see the scoped verified booking');
select is(public.service_document(current_setting('phs.offer.invoice')::uuid)->>'kind','booking','scoped staff can retrieve a separate booking confirmation');
set local request.jwt.claims='{"sub":"a5000000-0000-4000-8000-000000000004","aal":"aal1"}';
select is(public.service_document(current_setting('phs.offer.invoice')::uuid),null::jsonb,'other customer cannot read a booking confirmation');
set local request.jwt.claims='{"sub":"a5000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(public.service_document(current_setting('phs.offer.invoice')::uuid)->>'invoiceStatus','part_paid','booking confirmation reflects current invoice settlement');
select throws_ok($$select public.claim_offer_invitation()$$,'42501',null,'browser cannot claim dispatch jobs');
reset role;
select is(public.service_document(current_setting('phs.offer.invoice')::uuid,
  (select id from app.payments where invoice_id=current_setting('phs.offer.invoice')::uuid))->>'amountCents',
  '6000','receipt reflects the actual verified ledger entry');

insert into app.customers(id,first_name,last_name,email,preference)
values('a5000000-0000-4000-8000-000000000055','Pending','Customer','offer-invite@example.test','email');
insert into app.screening_requests(id,customer_id,prior_evictions,verifiable_income,budget_cents,bedrooms,city_or_area,move_timeframe,funds_status)
values('a5000000-0000-4000-8000-000000000056','a5000000-0000-4000-8000-000000000055',false,true,180000,1,'Example City','flexible','yes');
insert into app.housing_cases(id,screening_id,assigned_to,status)
values('a5000000-0000-4000-8000-000000000057','a5000000-0000-4000-8000-000000000056',
  'a5000000-0000-4000-8000-000000000001','matched');
insert into app.housing_matches(id,case_id,property_id,state,verified_at,presented_at,created_by,rationale)
values('a5000000-0000-4000-8000-000000000058','a5000000-0000-4000-8000-000000000057',
  'a5000000-0000-4000-8000-000000000042','presented',now(),now(),'a5000000-0000-4000-8000-000000000001','Test dispatch');
insert into app.quotes(id,case_id,match_id,created_by)
values('a5000000-0000-4000-8000-000000000059','a5000000-0000-4000-8000-000000000057',
  'a5000000-0000-4000-8000-000000000058','a5000000-0000-4000-8000-000000000001');
update app.service_catalog set unit_cents=22500 where code='STUDIO_1BR';
insert into app.quote_items(quote_id,service_id,service_code,label,kind,unit_cents)
select 'a5000000-0000-4000-8000-000000000059',id,code,label,kind,unit_cents from app.service_catalog where code='STUDIO_1BR';
set local role authenticated;
set local request.jwt.claims='{"sub":"a5000000-0000-4000-8000-000000000001","aal":"aal2"}';
select lives_ok($$select public.approve_service_offer_with_invitation('a5000000-0000-4000-8000-000000000059',1,
 'a5000000-0000-4000-8000-000000000060',repeat('b',64),true)$$,'verified contact approval queues invitation');
select is(public.offer_invitation_queue()->0->>'state','queued','scoped staff can see queued status');
reset role;
select is(public.claim_offer_invitation(),null::jsonb,'invite claim defaults disabled');
update ops.offer_invitation_policy set enabled=true;
select set_config('phs.offer.invite',public.claim_offer_invitation()->>'request',true);
select ok(public.offer_invitation_current(current_setting('phs.offer.invite')::uuid),'the authorized destination is eligible just before dispatch');
select is(public.claim_offer_invitation(),null::jsonb,'active invitation lease prevents a duplicate dispatch');
update app.customers set email='offer-changed@example.test' where id='a5000000-0000-4000-8000-000000000055';
select ok(not public.offer_invitation_current(current_setting('phs.offer.invite')::uuid),'changing email invalidates the dispatch');

create function pg_temp.adjust(event_id text,object_id text,state text,amount bigint,offset_seconds int) returns text
language sql as $$
  select public.stripe_record_adjustment(event_id,'acct_SandboxFixture','pi_SandboxFixture',object_id,state,amount,
    now()+make_interval(secs=>offset_seconds))
$$;
select is(pg_temp.adjust('evt_RefundPending','re_PartialFixture','pending',1000,0),'handled','pending refund is recorded');
select is((select verified_cents from app.invoices where id=current_setting('phs.offer.invoice')::uuid),6000::bigint,'pending refund does not change settlement');
select is(pg_temp.adjust('evt_RefundFailed','re_FailedFixture','failed',500,1),'handled','failed refund is recorded without deducting funds');
select is(pg_temp.adjust('evt_RefundPartial','re_PartialFixture','succeeded',1000,2),'handled','partial refund settles against the existing payment');
select is(pg_temp.adjust('evt_RefundPartial','re_PartialFixture','succeeded',1000,2),'duplicate','provider event replay is idempotent');
select is(pg_temp.adjust('evt_RefundLate','re_PartialFixture','pending',1000,1),'handled','late older observation remains in audit history');
select is((select verified_cents from app.invoices where id=current_setting('phs.offer.invoice')::uuid),5000::bigint,'older pending event cannot undo the successful refund');
select is((select state from ops.service_bookings where invoice_id=current_setting('phs.offer.invoice')::uuid),'payment_reopened','refund below threshold reopens booking');
select is(pg_temp.adjust('evt_DisputeOpen','dp_DisputeFixture','needs_response',3000,3),'handled','dispute hold is recorded');
select is((select verified_cents from app.invoices where id=current_setting('phs.offer.invoice')::uuid),2000::bigint,'open dispute affects spendable settlement');
select is(pg_temp.adjust('evt_DisputeWon','dp_DisputeFixture','won',3000,4),'handled','won dispute removes the hold');
select is((select verified_cents from app.invoices where id=current_setting('phs.offer.invoice')::uuid),5000::bigint,'winning the dispute restores only held funds');
select is(pg_temp.adjust('evt_DisputeLost','du_DisputeLostFixture','lost',2000,5),'handled','lost dispute remains an effective deduction');
select is((select verified_cents from app.invoices where id=current_setting('phs.offer.invoice')::uuid),3000::bigint,'lost dispute reduces net settlement');
select is(pg_temp.adjust('evt_RefundFull','re_BalanceFixture','succeeded',5000,5),'handled','remaining refund settles in full');
select is((select status from app.invoices where id=current_setting('phs.offer.invoice')::uuid),'unpaid','full refund reopens invoice without erasing original payment');
set local role authenticated;
set local request.jwt.claims='{"sub":"a5000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(public.stripe_finance_exceptions(),null::jsonb,'customer cannot inspect finance queue');
set local request.jwt.claims='{"sub":"a5000000-0000-4000-8000-000000000001","aal":"aal2"}';
select ok(public.stripe_review_exception('evt_RefundFull','reviewed',gen_random_uuid()),'authorized finance reviewer can append a decision');
select is(public.operations_report(current_date,current_date)->>'service_revenue_cents','0','financial reporting uses the current net settlement');
reset role;
select is(public.service_document(current_setting('phs.offer.invoice')::uuid,
  (select id from app.payments where invoice_id=current_setting('phs.offer.invoice')::uuid))->>'adjustmentCents',
  '6000','receipt records the current deduction while retaining the original payment');
update ops.service_offer_jobs set state='failed',attempts=5,due_at=now()-interval '10 minutes'
where quote_id='a5000000-0000-4000-8000-000000000044' and kind='reminder_24h';
set local role authenticated;
set local request.jwt.claims='{"sub":"a5000000-0000-4000-8000-000000000003","aal":"aal1"}';
select throws_ok($$select public.service_automation_queue()$$,'42501',null,'customers cannot read automation jobs');
select throws_ok($$select public.retry_service_automation_job('a5000000-0000-4000-8000-000000000044','reminder_24h')$$,
  '42501',null,'customers cannot retry automation jobs');
set local request.jwt.claims='{"sub":"a5000000-0000-4000-8000-000000000001","aal":"aal2"}';
select is(public.service_automation_queue('failed')->'items'->0->'history'->0->>'state','failed','queue displays recorded failure');
select is(public.read_notifications()->'items'->0->>'kind','service_job_failed','supervisor sees a failed automation notice');
select is(public.read_notifications()->'items'->0->>'entity_id',null,'failure notice exposes no customer or case identifier');
select is(public.service_automation_queue('failed','UNMATCHED')->>'failed','0','case search narrows scoped metrics');
select ok(public.retry_service_automation_job('a5000000-0000-4000-8000-000000000044','reminder_24h'),'staff can safely requeue a current failed reminder');
select ok(not public.retry_service_automation_job('a5000000-0000-4000-8000-000000000044','reminder_24h'),'repeat request cannot reset the active job');
reset role;
update ops.service_offer_jobs set state='failed',attempts=5 where quote_id='a5000000-0000-4000-8000-000000000044' and kind='reminder_24h';
set local role authenticated;
select ok(not public.retry_service_automation_job('a5000000-0000-4000-8000-000000000044','reminder_24h'),'operator retry is capped after another failure');
reset role;
select is((select count(*) from app.notifications where kind='service_job_failed'),1::bigint,'repeated failure for the same job is deduplicated');
update ops.service_offer_invitation_jobs set decision='failed' where quote_id='a5000000-0000-4000-8000-000000000059';
select is((select count(*) from app.notifications where kind='offer_invitation_failed'),1::bigint,'terminal invitation failure alerts the supervisor');

update ops.email_delivery_configuration set enabled=true;
insert into app.email_preferences(profile_id,enabled) values('a5000000-0000-4000-8000-000000000003',true);
insert into ops.email_outbox(id,event_key,recipient_id,customer_id,record_id,kind,state,lease_token)
values('a5000000-0000-4000-8000-000000000070','booking-confirmed:fixture','a5000000-0000-4000-8000-000000000003',
  'a5000000-0000-4000-8000-000000000013',current_setting('phs.offer.invoice')::uuid,'service_booking_confirmed',
  'sending','a5000000-0000-4000-8000-000000000071');
select is(public.prepare_service_confirmation_email('a5000000-0000-4000-8000-000000000070',
  'a5000000-0000-4000-8000-000000000072')->>'state','retry','incorrect lease cannot dispatch');
select is(public.prepare_service_confirmation_email('a5000000-0000-4000-8000-000000000070',
  'a5000000-0000-4000-8000-000000000071')->>'state','cancelled','reopened booking cancels a stale confirmation');
select is((select count(*) from app.notifications where kind='business_email_failed'),0::bigint,'ordinary cancellation does not alert staff');
insert into ops.email_outbox(id,event_key,recipient_id,kind,state,lease_token,attempt)
values('a5000000-0000-4000-8000-000000000075','delivery-test:failure-fixture','a5000000-0000-4000-8000-000000000003',
  'delivery_test','sending','a5000000-0000-4000-8000-000000000076',5);
select ok(public.notification_email_finish('a5000000-0000-4000-8000-000000000075',
  'a5000000-0000-4000-8000-000000000076','retry'),'worker records exhausted delivery attempts');
select results_eq($$select recipient_id from app.notifications where kind='business_email_failed'$$,
  $$values ('a5000000-0000-4000-8000-000000000001'::uuid)$$,'only the supervisor receives an exhausted email alert');
select throws_ok($$select public.stripe_live_checkout_reserve(current_setting('phs.offer.invoice')::uuid,
  'a5000000-0000-4000-8000-000000000003','balance','acct_SandboxFixture')$$,'42501',null,'live checkout defaults closed');
select throws_ok($$update ops.stripe_live_configuration set account_id='acct_SandboxFixture',checkout_enabled=true$$,
  '23514',null,'live checkout requires all acceptance approvals');
update ops.stripe_live_configuration set account_id='acct_SandboxFixture',events_enabled=true,checkout_enabled=true,
  merchant_verified=true,sandbox_accepted=true,approved_terms_version='offer-fixture',webhook_verified=true;
update ops.stripe_checkouts set state='expired' where invoice_id=current_setting('phs.offer.invoice')::uuid and state='reserved';
select set_config('phs.offer.live_checkout', public.stripe_live_checkout_reserve(current_setting('phs.offer.invoice')::uuid,
  'a5000000-0000-4000-8000-000000000003','balance','acct_SandboxFixture')->>'id',true);
select is(public.stripe_checkout_bind(current_setting('phs.offer.live_checkout')::uuid,'cs_test_OtherFixture'),false,
  'sandbox RPC cannot bind a live checkout');
select ok(public.stripe_live_checkout_bind(current_setting('phs.offer.live_checkout')::uuid,'cs_live_PaymentFixture'),'live Checkout Session binds');
select is(public.stripe_record_event('evt_TestCrossMode','acct_SandboxFixture','paid','cs_live_PaymentFixture',
  current_setting('phs.offer.live_checkout')::uuid,current_setting('phs.offer.invoice')::uuid,'pi_LiveFixture',30000,'usd'),'mismatch',
  'sandbox event cannot settle a live reservation');
select is(public.stripe_live_record_event('evt_LiveFixture','acct_SandboxFixture','paid','cs_live_PaymentFixture',
  current_setting('phs.offer.live_checkout')::uuid,current_setting('phs.offer.invoice')::uuid,'pi_LiveFixture',30000,'usd'),'handled',
  'trusted live reconciliation writes a provider payment');
select is((select verified_cents from app.invoices where id=current_setting('phs.offer.invoice')::uuid),30000::bigint,'live payment settles the remaining balance');
select is(public.stripe_record_adjustment('evt_TestLiveRefund','acct_SandboxFixture','pi_LiveFixture','re_LiveFixture',
  'succeeded',500,now()),'awaiting_payment','sandbox refund cannot deduct a live payment');
select is(public.stripe_live_record_adjustment('evt_LiveRefundFixture','acct_SandboxFixture','pi_LiveFixture','re_LiveFixture',
  'succeeded',500,now()),'handled','trusted live refund follows the same ledger rules');
insert into app.customer_invitations(id,customer_id,expected_user_id,destination,claimed_at)
values('a5000000-0000-4000-8000-000000000081','a5000000-0000-4000-8000-000000000013',
  'a5000000-0000-4000-8000-000000000003','application-tenant@example.test',now());
insert into ops.customer_invitation_dispatches(id,customer_id,case_id,actor_id,destination,invitation_id,state)
values('a5000000-0000-4000-8000-000000000082','a5000000-0000-4000-8000-000000000013',
  'a5000000-0000-4000-8000-000000000031','a5000000-0000-4000-8000-000000000001','application-tenant@example.test',
  'a5000000-0000-4000-8000-000000000081','provider_accepted');
set local role authenticated;
set local request.jwt.claims='{"sub":"a5000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(public.customer_activation_destination()->>'caseId','a5000000-0000-4000-8000-000000000031',
  'verified customer activation resumes the authorized case');
set local request.jwt.claims='{"sub":"a5000000-0000-4000-8000-000000000004","aal":"aal1"}';
select is(public.customer_activation_destination(),null::jsonb,'unrelated customer sees no continuation');
reset role;
select * from finish();
rollback;

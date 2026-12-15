begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions;
select plan(47);
insert into auth.users(id,email,email_confirmed_at,encrypted_password,raw_app_meta_data) values
 ('c3000000-0000-4000-8000-000000000001','invite-supervisor@example.test',now(),'fixture','{}'),
 ('c3000000-0000-4000-8000-000000000002','invite-ordinary@example.test',now(),'fixture','{}'),
 ('c3000000-0000-4000-8000-000000000003','invite-target@example.test',null,null,'{"phs_customer":"c3000000-0000-4000-8000-000000000013"}'),
 ('c3000000-0000-4000-8000-000000000004','invite-other@example.test',now(),'fixture','{}');
select ops.provision_staff('c3000000-0000-4000-8000-000000000001','super_admin','Invitation supervisor',true);
insert into app.customers(id,first_name,last_name,email,preference) values
 ('c3000000-0000-4000-8000-000000000013','Invitation','Fixture','invite-target@example.test','email'),
 ('c3000000-0000-4000-8000-000000000014','Existing','Fixture','invite-other@example.test','email');
insert into app.screening_requests(customer_id,prior_evictions,verifiable_income,budget_cents,bedrooms,city_or_area,move_timeframe,funds_status)
 select id,false,true,125000,1,'Sample City','flexible','yes' from app.customers where id in (
 'c3000000-0000-4000-8000-000000000013','c3000000-0000-4000-8000-000000000014');
select set_config('phs.fixture.customer','c3000000-0000-4000-8000-000000000013',true);
select set_config('phs.fixture.worker','c3000000-0000-4000-8000-000000000001',true);
select set_config('phs.fixture.job','c3000000-0000-4000-8000-000000000021',true);
select set_config('phs.fixture.account','c3000000-0000-4000-8000-000000000003',true);

set local role authenticated;
select set_config('request.jwt.claims','{"sub":"c3000000-0000-4000-8000-000000000002","aal":"aal2"}',true);
select throws_ok($$select public.customer_invitation_manage(current_setting('phs.fixture.customer')::uuid)$$,'42501',null,'ordinary account cannot manage invitations');
select set_config('request.jwt.claims','{"sub":"c3000000-0000-4000-8000-000000000001","aal":"aal1"}',true);
select throws_ok($$select public.customer_invitation_manage(current_setting('phs.fixture.customer')::uuid)$$,'42501',null,'supervisor must use MFA');
select set_config('request.jwt.claims','{"sub":"c3000000-0000-4000-8000-000000000001","aal":"aal2"}',true);
select is(public.customer_invitation_manage(current_setting('phs.fixture.customer')::uuid)->>'state','not_invited','new profile has empty invitation state');
select throws_ok($$select public.customer_invitation_manage(current_setting('phs.fixture.customer')::uuid,'reserve',gen_random_uuid())$$,'22023',null,'staff must confirm identity and email');
select is(public.customer_invitation_manage(current_setting('phs.fixture.customer')::uuid,'reserve',current_setting('phs.fixture.job')::uuid,null,true)->>'state','reserved','staff reserves invitation using saved recipient');
select is(public.customer_invitation_manage(current_setting('phs.fixture.customer')::uuid,'reserve',current_setting('phs.fixture.job')::uuid,null,true)->>'state','sending','same request does not reserve twice');
select throws_ok($$select public.customer_invitation_manage(current_setting('phs.fixture.customer')::uuid,'reserve',gen_random_uuid(),null,true)$$,'P0001',null,'second pending send is blocked');
select throws_ok($$select public.customer_invitation_worker(current_setting('phs.fixture.job')::uuid,current_setting('phs.fixture.worker')::uuid,'resolve')$$,'42501',null,'browser cannot call Auth worker');
select is(public.customer_invitation_manage('c3000000-0000-4000-8000-000000000014','reserve','c3000000-0000-4000-8000-000000000022',null,true)->>'state','reserved','second customer scoped for conflict test');
reset role;

set local role service_role;
select throws_ok($$select public.customer_invitation_worker('c3000000-0000-4000-8000-000000000022',current_setting('phs.fixture.worker')::uuid,'resolve')$$,
 '42501',null,'a matching unreserved Auth account cannot be linked solely by email');
select is(public.customer_invitation_worker(current_setting('phs.fixture.job')::uuid,current_setting('phs.fixture.worker')::uuid,'resolve')->>'user',
 current_setting('phs.fixture.account'),'worker identifies only the dedicated Auth account');
select lives_ok($$select public.customer_invitation_worker(current_setting('phs.fixture.job')::uuid,current_setting('phs.fixture.worker')::uuid,'bind',current_setting('phs.fixture.account')::uuid)$$,'worker binds pending invitation');
select lives_ok($$select public.customer_invitation_worker(current_setting('phs.fixture.job')::uuid,current_setting('phs.fixture.worker')::uuid,'accepted')$$,'SMTP acceptance recorded as provider accepted');
reset role;

set local role authenticated;
select set_config('request.jwt.claims','{"sub":"c3000000-0000-4000-8000-000000000003","aal":"aal1"}',true);
select is(public.customer_portal_activate()->>'state','unavailable','unconfirmed Auth email cannot activate');
reset role;
update auth.users set email_confirmed_at=now() where id=current_setting('phs.fixture.account')::uuid;
set local role authenticated;
select is(public.customer_portal_activate()->>'state','pending','verified mailbox receives only pending state');
select throws_ok($$select public.customer_portal_activate(true)$$,'42501',null,'cannot bind activation without a password');
reset role;
update app.customer_invitations set created_at=now()-interval '2 hours',expires_at=now()-interval '1 hour'
  where expected_user_id=current_setting('phs.fixture.account')::uuid;
set local role authenticated;
select is(public.customer_portal_activate()->>'state','expired','expired invitation grants no access');
reset role;
update app.customer_invitations set expires_at=now()+interval '1 hour',revoked_at=now()
  where expected_user_id=current_setting('phs.fixture.account')::uuid;
set local role authenticated;
select is(public.customer_portal_activate(true)->>'state','unavailable','revoked invitation grants no access');
reset role;
update app.customer_invitations set revoked_at=null where expected_user_id=current_setting('phs.fixture.account')::uuid;
update auth.users set encrypted_password='fixture-hash' where id=current_setting('phs.fixture.account')::uuid;
set local role authenticated;
select throws_ok($$select public.customer_portal_activate(true)$$,'42501',null,'link-only session cannot bind even with an Auth password hash');
select set_config('request.jwt.claims','{"sub":"c3000000-0000-4000-8000-000000000003","aal":"aal1","amr":[{"method":"password"}]}',true);
select is(public.customer_portal_activate(true)->>'state','accepted','password and verified email activate exactly one customer');
select is(public.customer_portal_activate(true)->>'state','accepted','activation confirmation is safe to retry');
select set_config('request.jwt.claims','{"sub":"c3000000-0000-4000-8000-000000000001","aal":"aal2"}',true);
select public.customer_invitation_manage(current_setting('phs.fixture.customer')::uuid,'suspend');
select set_config('request.jwt.claims','{"sub":"c3000000-0000-4000-8000-000000000003","aal":"aal1"}',true);
select throws_ok($$select public.portal_read('summary')$$,'42501',null,'suspension removes portal rights immediately');
select set_config('request.jwt.claims','{"sub":"c3000000-0000-4000-8000-000000000001","aal":"aal2"}',true);
select is(public.customer_invitation_manage(current_setting('phs.fixture.customer')::uuid)->>'account','suspended','staff sees the suspended account');
select public.customer_invitation_manage(current_setting('phs.fixture.customer')::uuid,'restore');
select set_config('request.jwt.claims','{"sub":"c3000000-0000-4000-8000-000000000003","aal":"aal1"}',true);
select lives_ok($$select public.portal_read('summary')$$,'restored account can read its portal summary');
reset role;
update ops.customer_invitation_dispatches set state='failed',created_at=now()-interval '10 minutes'
where id='c3000000-0000-4000-8000-000000000022';
insert into app.housing_cases(id,screening_id,assigned_to,status)
select 'c3000000-0000-4000-8000-000000000031',id,current_setting('phs.fixture.worker')::uuid,'open' from app.screening_requests
where customer_id='c3000000-0000-4000-8000-000000000014';
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"c3000000-0000-4000-8000-000000000001","aal":"aal2"}',true);
select is(public.customer_invitation_request('c3000000-0000-4000-8000-000000000013',gen_random_uuid(),null,true)->>'state',
 'already_linked','linked portal goes to sign-in or recovery');
select is(public.customer_invitation_request('c3000000-0000-4000-8000-000000000014',gen_random_uuid(),gen_random_uuid(),true)->>'state',
 'case_conflict','unrelated case is rejected before identity resolution');
select is(public.customer_invitation_request('c3000000-0000-4000-8000-000000000014','c3000000-0000-4000-8000-000000000022',null,true)->>'state',
 'previous_failure','retry of a failed request reports a terminal state');
select is(public.customer_invitation_request('c3000000-0000-4000-8000-000000000014',gen_random_uuid(),null,true)->>'state',
 'identity_review','existing account requires explicit staff confirmation');
select is(public.customer_invitation_request('c3000000-0000-4000-8000-000000000014','c3000000-0000-4000-8000-000000000024',
 'c3000000-0000-4000-8000-000000000031',true,true)->>'state','reserved','confirmed association reserves the existing Auth identity and case');
select is(public.customer_invitation_request('c3000000-0000-4000-8000-000000000014','c3000000-0000-4000-8000-000000000024',null,true,true)->>'state',
 'duplicate_request','idempotency key cannot change the case');
select throws_ok($$select public.customer_invitation_existing_target('c3000000-0000-4000-8000-000000000024',
 current_setting('phs.fixture.worker')::uuid)$$,'42501',null,'browser cannot resolve the existing Auth identity');
reset role;
set local role service_role;
select is(public.customer_invitation_existing_target('c3000000-0000-4000-8000-000000000024',
 current_setting('phs.fixture.worker')::uuid)->>'user','c3000000-0000-4000-8000-000000000004','worker resolves exact authorized identity');
reset role;
update auth.users set raw_app_meta_data='{"phs_customer":"c3000000-0000-4000-8000-000000000014"}'
where id='c3000000-0000-4000-8000-000000000004';
set local role service_role;
select lives_ok($$select public.customer_invitation_worker('c3000000-0000-4000-8000-000000000024',
 current_setting('phs.fixture.worker')::uuid,'bind','c3000000-0000-4000-8000-000000000004')$$,'existing identity gets a pending invitation');
select public.customer_invitation_worker('c3000000-0000-4000-8000-000000000024',current_setting('phs.fixture.worker')::uuid,'accepted');
reset role;
select set_config('phs.fixture.reused_invitation',(select invitation_id::text from ops.customer_invitation_dispatches
 where id='c3000000-0000-4000-8000-000000000024'),true);
insert into auth.sessions(id,user_id,created_at) values
 ('c3000000-0000-4000-8000-000000000041','c3000000-0000-4000-8000-000000000004',now()-interval '10 minutes'),
 ('c3000000-0000-4000-8000-000000000042','c3000000-0000-4000-8000-000000000004',clock_timestamp());
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"c3000000-0000-4000-8000-000000000004","session_id":"c3000000-0000-4000-8000-000000000041","amr":[{"method":"password"}]}',true);
select is(public.customer_portal_activate(true)->>'state','verify_email','preexisting password session cannot activate');
select throws_ok($$select public.claim_customer(current_setting('phs.fixture.reused_invitation')::uuid)$$,'P0002',null,'legacy claim cannot bypass mailbox proof');
select set_config('request.jwt.claims','{"sub":"c3000000-0000-4000-8000-000000000004","session_id":"c3000000-0000-4000-8000-000000000042","amr":[{"method":"otp"}]}',true);
select set_config('phs.fixture.reuse_proof',public.customer_portal_activate()->>'proof',true) is not null;
select ok(length(current_setting('phs.fixture.reuse_proof'))=36,'fresh mailbox session receives a private activation proof');
reset role;
insert into auth.sessions(id,user_id,created_at) values
 ('c3000000-0000-4000-8000-000000000043','c3000000-0000-4000-8000-000000000004',clock_timestamp());
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"c3000000-0000-4000-8000-000000000004","session_id":"c3000000-0000-4000-8000-000000000043","amr":[{"method":"password"}]}',true);
select is(public.customer_portal_activate(true,current_setting('phs.fixture.reuse_proof'))->>'state','verify_email','old password cannot claim the invitation');
reset role;
update auth.users set encrypted_password='new-fixture-hash' where id='c3000000-0000-4000-8000-000000000004';
set local role authenticated;
select is(public.customer_portal_activate(true)->>'state','verify_email','password setup alone does not authorize binding');
select is(public.customer_portal_activate(true,current_setting('phs.fixture.reuse_proof'))->>'state','accepted','fresh mailbox proof and password setup activate the exact account');
select is(public.customer_activation_destination()->>'caseId','c3000000-0000-4000-8000-000000000031','activation continues to the authorized housing case');
select lives_ok($$select public.portal_read('summary')$$,'the new password session can read its own portal');
select set_config('request.jwt.claims','{"sub":"c3000000-0000-4000-8000-000000000004","session_id":"c3000000-0000-4000-8000-000000000041","amr":[{"method":"password"}]}',true);
select throws_ok($$select public.portal_read('summary')$$,'42501',null,'sessions that predate mailbox proof cannot read the newly linked portal');
reset role;
insert into auth.users(id,email,raw_app_meta_data) values
 ('c3000000-0000-4000-8000-000000000005','invite-unverified@example.test','{}');
insert into app.customers(id,first_name,last_name,email,preference) values
 ('c3000000-0000-4000-8000-000000000015','Unverified','Fixture','invite-unverified@example.test','email');
insert into app.screening_requests(customer_id,prior_evictions,verifiable_income,budget_cents,bedrooms,city_or_area,move_timeframe,funds_status)
values('c3000000-0000-4000-8000-000000000015',false,true,125000,1,'Sample City','flexible','yes');
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"c3000000-0000-4000-8000-000000000001","aal":"aal2"}',true);
select is(public.customer_invitation_request('c3000000-0000-4000-8000-000000000015','c3000000-0000-4000-8000-000000000026',null,true,true)->>'state',
 'reserved','verified staff can reserve an unverified existing account without a case');
reset role;
update auth.users set raw_app_meta_data='{"phs_customer":"c3000000-0000-4000-8000-000000000015"}'
where id='c3000000-0000-4000-8000-000000000005';
select public.customer_invitation_worker('c3000000-0000-4000-8000-000000000026',current_setting('phs.fixture.worker')::uuid,
 'bind','c3000000-0000-4000-8000-000000000005');
update ops.customer_invitation_dispatches set created_at=now()-interval '6 minutes' where id='c3000000-0000-4000-8000-000000000026';
set local role authenticated;
select is(public.customer_invitation_manage('c3000000-0000-4000-8000-000000000015')->>'state',
 'submission_unknown','prepared stale submission is surfaced as uncertain');
select is(public.customer_invitation_request('c3000000-0000-4000-8000-000000000015',gen_random_uuid(),null,true,true)->>'state',
 'submission_unknown','no replacement while a prepared submission outcome is unknown');
select is(public.customer_invitation_manage('c3000000-0000-4000-8000-000000000015','revoke')->>'state','updated','staff can explicitly revoke the uncertain link');
select is(public.customer_invitation_request('c3000000-0000-4000-8000-000000000015',gen_random_uuid(),null,true,true)->>'state',
 'reserved','explicit revocation allows a replacement under existing limits');
reset role;
select * from finish();
rollback;

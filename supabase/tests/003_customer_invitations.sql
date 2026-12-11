begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions;
select plan(24);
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
select * from finish();
rollback;

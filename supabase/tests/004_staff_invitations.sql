begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions;
select plan(62);

insert into auth.users(id,email,email_confirmed_at,encrypted_password,raw_app_meta_data) values
 ('d4000000-0000-4000-8000-000000000001','staff-supervisor@example.test',now(),'fixture','{}'),
 ('d4000000-0000-4000-8000-000000000002','staff-operator@example.test',now(),'fixture','{}'),
 ('d4000000-0000-4000-8000-000000000003','staff-customer@example.test',now(),'fixture','{}');
select ops.provision_staff('d4000000-0000-4000-8000-000000000001','super_admin','Staff supervisor',true);
select ops.provision_staff('d4000000-0000-4000-8000-000000000002','admin','Staff operator',true);

create function pg_temp.staff_claims(n text,a text,session text default null,methods jsonb default '[]') returns text
language sql as $$
  select set_config('request.jwt.claims',jsonb_build_object(
    'sub','d4000000-0000-4000-8000-0000000000' || n,'aal',a,
    'session_id',case when session is not null then 'd4000000-0000-4000-8000-0000000000' || session end,
    'amr',methods)::text,true)
$$;

set local role anon;
select throws_ok('select public.staff_directory_read()','42501',null,'anonymous cannot read the staff directory');
reset role;
set local role authenticated;
select pg_temp.staff_claims('01','aal1');
select throws_ok('select public.staff_directory_read()','42501',null,'supervisor must use MFA');
select pg_temp.staff_claims('02','aal2');
select throws_ok($$select public.staff_invitation_reserve(gen_random_uuid())$$,'42501',null,'administrator cannot invite staff');
select throws_ok('select email from ops.staff_accounts','42501',null,'browser cannot read private staff tables');
select throws_ok($$select public.staff_invitation_worker(gen_random_uuid(),gen_random_uuid(),'resolve')$$,'42501',null,'browser cannot call worker');
select pg_temp.staff_claims('01','aal2');
select is(public.staff_directory_read()->'counts'->>'active','2','directory includes existing staff');
select throws_ok($$select public.staff_invitation_reserve(gen_random_uuid(),null,
 '{"name":"Fixture","email":"staff-customer@example.test","role":"admin"}')$$,'23505',null,'existing Auth email is not converted');
select throws_ok($$select public.staff_invitation_reserve(gen_random_uuid(),null,
 '{"name":"Fixture","email":"test@example.test","role":"super_admin"}')$$,'22023',null,'cannot invite another supervisor');
select is(public.staff_invitation_reserve('d4000000-0000-4000-8000-000000000011',null,
 '{"name":"Fixture staff","email":" STAFF-FIXTURE@EXAMPLE.TEST ","role":"admin","phone":"+12025550123"}')->>'state',
 'reserved','supervisor reserves normalized staff invitation');
select is(public.staff_invitation_reserve('d4000000-0000-4000-8000-000000000011')->>'state','sending','retry is idempotent');
select is(public.staff_directory_read('FIXTURE','admin','pending')->'items'->0->>'email','staff-fixture@example.test','filters match normalized staff email');
select is(public.staff_directory_read()->'counts'->>'pending','1','pending invitation is counted');
select throws_ok($$select public.staff_account_manage('d4000000-0000-4000-8000-000000000001','suspend')$$,
 '42501',null,'existing supervisor is protected');
reset role;

insert into auth.users(id,email,email_confirmed_at,encrypted_password,raw_app_meta_data) values
 ('d4000000-0000-4000-8000-000000000004','staff-fixture@example.test',null,'fixture',
 '{"phs_staff_invite":"d4000000-0000-4000-8000-000000000011"}');
set local role service_role;
select is(public.staff_invitation_worker('d4000000-0000-4000-8000-000000000011','d4000000-0000-4000-8000-000000000001','resolve')->>'user',
 'd4000000-0000-4000-8000-000000000004','worker finds only reserved Auth user');
select is(public.staff_invitation_worker('d4000000-0000-4000-8000-000000000011','d4000000-0000-4000-8000-000000000001','bind',
 'd4000000-0000-4000-8000-000000000004')->>'state','bound','Auth identity securely bound');
select is(public.staff_invitation_worker('d4000000-0000-4000-8000-000000000011','d4000000-0000-4000-8000-000000000001','accepted')->>'state',
 'provider_accepted','provider acceptance creates no grant');
reset role;
set local role authenticated;
select pg_temp.staff_claims('04','aal2');
select is(public.staff_activate(true)->>'state','unavailable','unverified mailbox is rejected');
select is(public.admin_access()->>'staff','false','pending account has no staff role');
reset role;

update auth.users set email_confirmed_at=clock_timestamp() where id='d4000000-0000-4000-8000-000000000004';
insert into auth.sessions(id,user_id,created_at) values
 ('d4000000-0000-4000-8000-000000000021','d4000000-0000-4000-8000-000000000004',clock_timestamp());
update ops.staff_invitations set expires_at=now()-interval '1 second' where id='d4000000-0000-4000-8000-000000000011';
set local role authenticated;
select pg_temp.staff_claims('04','aal1','21','[{"method":"otp"}]');
select is(public.staff_activate()->>'state','expired','expired invitation cannot verify');
reset role;
update ops.staff_invitations set expires_at=now()+interval '1 hour' where id='d4000000-0000-4000-8000-000000000011';
set local role authenticated;
select is(public.staff_activate()->>'state','password','fresh email OTP allows password setup');
select is(public.staff_activate(true)->>'state','unavailable','email proof alone grants no role');
reset role;
insert into auth.sessions(id,user_id,created_at) values
 ('d4000000-0000-4000-8000-000000000022','d4000000-0000-4000-8000-000000000004',clock_timestamp());
insert into auth.mfa_factors(id,user_id,factor_type,status) values
 ('d4000000-0000-4000-8000-000000000031','d4000000-0000-4000-8000-000000000004','totp','verified');
set local role authenticated;
select pg_temp.staff_claims('04','aal1','22','[{"method":"password"}]');
select is(public.staff_activate(true)->>'state','mfa_required','password login alone cannot activate');
select pg_temp.staff_claims('04','aal2','22','[{"method":"password"},{"method":"phone"}]');
select is(public.staff_activate(true)->>'state','mfa_required','alternative AAL2 methods do not replace TOTP');
select pg_temp.staff_claims('04','aal2','22','[{"method":"password"},{"method":"totp"}]');
select is(public.staff_activate(true)->>'state','active','password and verified TOTP activate staff');
select is(public.staff_activate(true)->>'state','active','activation retry returns active');
select ok(public.admin_access()->'permissions' ? 'dashboard.read','activated administrator can open dashboard');
select ok(not (public.admin_access()->'permissions' ? 'staff.manage'),'activated administrator has no staff management privileges');
select pg_temp.staff_claims('01','aal2');
select ok(public.staff_account_manage('d4000000-0000-4000-8000-000000000011','suspend'),'supervisor suspends staff');
select pg_temp.staff_claims('04','aal2','22','[{"method":"password"},{"method":"totp"}]');
select is(public.admin_access()->>'staff','false','suspension removes live roles immediately');
select pg_temp.staff_claims('01','aal2');
select ok(public.staff_account_manage('d4000000-0000-4000-8000-000000000011','restore'),'supervisor restores saved role');
select pg_temp.staff_claims('04','aal2','22','[{"method":"password"},{"method":"totp"}]');
select is(public.admin_access()->'permissions','[]'::jsonb,'restoring staff does not restore an old session');
reset role;
insert into auth.sessions(id,user_id,created_at) values
 ('d4000000-0000-4000-8000-000000000023','d4000000-0000-4000-8000-000000000004',clock_timestamp());
set local role authenticated;
select pg_temp.staff_claims('04','aal2','23','[{"method":"password"},{"method":"totp"}]');
select ok(public.admin_access()->'permissions' ? 'dashboard.read','fresh authenticated MFA session restores access');
select pg_temp.staff_claims('01','aal2');
select ok(public.staff_account_manage('d4000000-0000-4000-8000-000000000011','revoke_sessions'),'supervisor revokes sessions');
select pg_temp.staff_claims('04','aal2','23','[{"method":"password"},{"method":"totp"}]');
select is(public.admin_access()->'permissions','[]'::jsonb,'revoked session is denied without awaiting token expiry');
select pg_temp.staff_claims('01','aal2');
select public.staff_invitation_reserve('d4000000-0000-4000-8000-000000000012',null,
 '{"name":"Revoked fixture","email":"staff-revoked@example.test","role":"finance_officer"}');
select public.staff_invitation_reserve('d4000000-0000-4000-8000-000000000013',null,
 '{"name":"Bounced fixture","email":"staff-bounced@example.test","role":"admin"}');
reset role;
insert into auth.users(id,email,email_confirmed_at,encrypted_password,raw_app_meta_data) values
 ('d4000000-0000-4000-8000-000000000005','staff-revoked@example.test',now(),'fixture',
 '{"phs_staff_invite":"d4000000-0000-4000-8000-000000000012"}');
set local role service_role;
select public.staff_invitation_worker('d4000000-0000-4000-8000-000000000012','d4000000-0000-4000-8000-000000000001','bind',
 'd4000000-0000-4000-8000-000000000005');
select public.staff_invitation_worker('d4000000-0000-4000-8000-000000000012','d4000000-0000-4000-8000-000000000001','accepted');
select is(public.staff_invitation_worker('d4000000-0000-4000-8000-000000000013','d4000000-0000-4000-8000-000000000001','failed')->>'state',
 'failed','SMTP failure produces a failed history record');
reset role;
set local role authenticated;
select is(public.staff_directory_read(p_staff=>'d4000000-0000-4000-8000-000000000013')->'history'->0->>'state',
 'failed','failed delivery is available to the supervisor');
select ok(public.staff_account_manage('d4000000-0000-4000-8000-000000000012','revoke'),'supervisor can revoke a pending invitation');
select is(public.staff_directory_read(p_staff=>'d4000000-0000-4000-8000-000000000012')->'history'->0->>'state',
 'revoked','revoked attempt stays in history');
select pg_temp.staff_claims('05','aal2','22','[{"method":"password"},{"method":"totp"}]');
select is(public.staff_activate(true)->>'state','unavailable','even a bound verified account cannot activate a revoked invitation');
select is(public.admin_access()->>'staff','false','revoked invitation never grants staff access');
reset role;
select is((select outcome from ops.audit_logs where entity_id='d4000000-0000-4000-8000-000000000013' and action='staff.invite_failed'),
 'denied','SMTP failure records a sanitized audit outcome');
reset role;
select is((select count(*) from ops.audit_logs where entity_id='d4000000-0000-4000-8000-000000000011'
 and action in ('staff.activated','staff.suspend','staff.restore','staff.revoke_sessions')),4::bigint,'managed lifecycle changes are audited');
insert into auth.users(id,email,email_confirmed_at,encrypted_password,raw_app_meta_data) values
 ('d4000000-0000-4000-8000-000000000006','existing-staff@example.test',now(),'old-password-fixture','{}'),
 ('d4000000-0000-4000-8000-000000000007','unverified-staff@example.test',null,'old-password-fixture','{}');
insert into app.customers(id,first_name,last_name,email,preference,status)
values('d4000000-0000-4000-8000-000000000053','Customer','Fixture','staff-customer@example.test','email','provisional');
set local role authenticated;
select pg_temp.staff_claims('06','aal1');
select is(public.account_workspace(),'unassigned','verified Auth identity alone has no workspace');
select pg_temp.staff_claims('02','aal2');
select throws_ok($$select public.staff_invitation_reserve_existing(gen_random_uuid(),
  '{"name":"Fixture","email":"existing-staff@example.test","role":"admin"}')$$,'42501',null,'operations staff cannot reuse existing identities');
select pg_temp.staff_claims('01','aal2');
select throws_ok($$select public.staff_invitation_reserve_existing(gen_random_uuid(),
  '{"name":"Fixture","email":"staff-customer@example.test","role":"admin"}')$$,'23505',null,'saved customer email cannot be converted');
select throws_ok($$select public.staff_invitation_reserve_existing(gen_random_uuid(),
  '{"name":"Fixture","email":"staff-supervisor@example.test","role":"admin"}')$$,'23505',null,'active supervisor cannot be adopted');
select is(public.staff_invitation_reserve_existing('d4000000-0000-4000-8000-000000000016',
  '{"name":"Fixture","email":"existing-staff@example.test","role":"admin"}')->>'state','reserved','supervisor can reserve reuse of a verified roleless identity');
select is(public.staff_invitation_reserve_existing('d4000000-0000-4000-8000-000000000017',
  '{"name":"Fixture","email":"unverified-staff@example.test","role":"admin"}')->>'state','reserved','supervisor can reserve reuse of an unverified roleless identity');
select is(public.staff_account_readiness('d4000000-0000-4000-8000-000000000016')->>'roleAssigned','false','reservation leaves role unassigned');
select is(public.staff_account_readiness('d4000000-0000-4000-8000-000000000016')->>'staffProfile','true','pending managed profile is visible to a supervisor');
select is(public.staff_account_readiness('d4000000-0000-4000-8000-000000000017')->>'emailVerified','false','reservation does not verify email');
reset role;
set local role service_role;
select is(public.staff_invitation_existing_target('d4000000-0000-4000-8000-000000000016',
  'd4000000-0000-4000-8000-000000000001')->>'user','d4000000-0000-4000-8000-000000000006','worker adopts the existing Auth UUID');
reset role;
update auth.users set raw_app_meta_data='{"phs_staff_invite":"d4000000-0000-4000-8000-000000000016"}'
where id='d4000000-0000-4000-8000-000000000006';
set local role service_role;
select public.staff_invitation_worker('d4000000-0000-4000-8000-000000000016','d4000000-0000-4000-8000-000000000001','bind',
  'd4000000-0000-4000-8000-000000000006');
select public.staff_invitation_worker('d4000000-0000-4000-8000-000000000016','d4000000-0000-4000-8000-000000000001','accepted');
reset role;
insert into auth.sessions(id,user_id,created_at) values
 ('d4000000-0000-4000-8000-000000000026','d4000000-0000-4000-8000-000000000006',clock_timestamp());
set local role authenticated;
select pg_temp.staff_claims('06','aal1','26','[{"method":"otp"}]');
select is(public.account_workspace(),'staff_verify_email','an invited identity sees email activation instructions');
select set_config('phs.test.staff_proof',public.staff_activate()->>'proof',true) is not null;
select ok(length(current_setting('phs.test.staff_proof'))=36,'mailbox proof produces a private activation continuation');
select is(public.account_workspace(),'staff_continue','pending staff sees activation resumption state');
reset role;
insert into auth.sessions(id,user_id,created_at) values
 ('d4000000-0000-4000-8000-000000000027','d4000000-0000-4000-8000-000000000006',clock_timestamp());
insert into auth.mfa_factors(id,user_id,factor_type,status) values
 ('d4000000-0000-4000-8000-000000000036','d4000000-0000-4000-8000-000000000006','totp','verified');
set local role authenticated;
select pg_temp.staff_claims('06','aal2','27','[{"method":"password"},{"method":"totp"}]');
select is(public.staff_activate(true,current_setting('phs.test.staff_proof'))->>'state','unavailable','old password cannot activate the reused identity');
reset role;
update auth.users set encrypted_password='new-password-fixture' where id='d4000000-0000-4000-8000-000000000006';
set local role authenticated;
select is(public.staff_activate(true)->>'state','unavailable','password and MFA without the private continuation cannot activate');
select pg_temp.staff_claims('06','aal1','27','[{"method":"password"}]');
select is(public.staff_activate(true,current_setting('phs.test.staff_proof'))->>'state','mfa_required','continuation requires verified MFA');
select pg_temp.staff_claims('06','aal2','27','[{"method":"password"},{"method":"totp"}]');
select is(public.staff_activate(true,current_setting('phs.test.staff_proof'))->>'state','active','approved existing identity activates after fresh password and MFA');
select ok(public.admin_access()->'permissions' ?& array['dashboard.read','screening.review','customers.manage',
  'cases.manage','inventory.manage','matches.manage','quotes.manage'],'Operations administrator receives approved operations permissions');
select ok(not (public.admin_access()->'permissions' ?| array['staff.manage','settings.manage','payments.verify','scope.all','customers.invite']),
  'Operations administrator retains restricted scope and separation of duties');
select is(public.account_workspace(),'staff','activated staff are routed to administration');
reset role;
select * from finish();
rollback;

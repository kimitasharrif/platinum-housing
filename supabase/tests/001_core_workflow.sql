begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

insert into auth.users (id,email,email_confirmed_at) values
  ('00000000-0000-4000-8000-000000000001','supervisor@example.test',now()),
  ('00000000-0000-4000-8000-000000000002','operator@example.test',now()),
  ('00000000-0000-4000-8000-000000000003','customer-a@example.test',now()),
  ('00000000-0000-4000-8000-000000000004','customer-b@example.test',now());
select ops.provision_staff('00000000-0000-4000-8000-000000000001','super_admin','Synthetic supervisor',true);
select ops.provision_staff('00000000-0000-4000-8000-000000000002','admin','Synthetic operator',true);

create temporary table fixture (
  payload jsonb not null, first_receipt jsonb, second_receipt jsonb, screening_id uuid, customer_id uuid, case_id uuid
);
grant all on fixture to service_role, authenticated;
insert into fixture(payload) values (
  '{"firstName":"Example","lastName":"Renter","email":"sample@example.test","preference":"email","priorEvictions":true,
  "verifiableIncome":false,"budgetCents":120050,"bedrooms":0,"cityOrArea":"Example City","moveTimeframe":"30_days",
  "fundsStatus":"partial","noticeVersion":"fixture-1","privacyAcknowledged":true}'
);

select plan(55);

select throws_ok(
  $$select ops.provision_staff('00000000-0000-4000-8000-000000000001','super_admin',null,false)$$,
  '22023','Another supervisor is required','operator cannot remove the final supervisor');

set local role anon;
select is(jsonb_array_length(public.publish_catalog()),5,'anonymous can read five published prices');
select throws_ok('select id from app.customers','42501',null,'anonymous raw customer access denied');
select throws_ok(
  $$select public.submit_screening('{}',repeat('a',64),repeat('b',64),gen_random_uuid())$$,
  '42501',null,'anonymous cannot call the service-only intake RPC'
);

set local role service_role;
select is(public.screening_rate_limit(repeat('a',64),repeat('c',64)),true,'first rate check accepted');
select is(public.screening_rate_limit(repeat('a',64),repeat('c',64)),true,'second rate check accepted');
select is(public.screening_rate_limit(repeat('a',64),repeat('c',64)),true,'third rate check accepted');
select is(public.screening_rate_limit(repeat('a',64),repeat('c',64)),false,'destination quota applies across requests');
update fixture set first_receipt=public.submit_screening(payload,repeat('b',64),repeat('c',64),gen_random_uuid());
select matches((select first_receipt->>'reference' from fixture),'^PHS-SCR-[0-9]{4}-[0-9]+$','intake returns an opaque sequence reference');
select is(public.submit_screening((select payload from fixture),repeat('b',64),repeat('c',64),gen_random_uuid()),
  (select first_receipt from fixture),'same intake request replays its receipt');
select throws_ok(
  $$select public.submit_screening((select payload from fixture),repeat('b',64),repeat('0',64),gen_random_uuid())$$,
  '23505','IDEMPOTENCY_CONFLICT','changed request digest cannot reuse the intake key'
);
select throws_ok(
  $$select public.submit_screening(jsonb_set((select payload from fixture),'{budgetCents}','0'),repeat('1',64),repeat('2',64),gen_random_uuid())$$,
  '23514',null,'database rejects invalid cents even when called by the Edge role'
);
update fixture set second_receipt=public.submit_screening(payload,repeat('d',64),repeat('c',64),gen_random_uuid());
select isnt((select first_receipt->>'reference' from fixture),(select second_receipt->>'reference' from fixture),'distinct receipts use distinct references');
select is((select first_receipt->>'status' from fixture),'submitted','eviction and income answers do not change manual review state');

reset role;
update fixture f set screening_id=r.id, customer_id=r.customer_id
from app.screening_requests r where r.reference=f.first_receipt->>'reference';
select is((select count(*) from app.customers where email='sample@example.test'),2::bigint,'retry and invalid intake are atomic; returning addresses create separate provisional requests');
select is((select count(*) from app.consent_records where screening_id in (
  select id from app.screening_requests where reference in (select first_receipt->>'reference' from fixture union select second_receipt->>'reference' from fixture))),2::bigint,'one acknowledgement per successful screening');
select is((select count(*) from app.notifications n where n.entity_id in (
  select id from app.screening_requests where reference in (select first_receipt->>'reference' from fixture union select second_receipt->>'reference' from fixture))),4::bigint,'entitled staff receive one notification per screening');
update app.customers set auth_user_id='00000000-0000-4000-8000-000000000003' where id=(select customer_id from fixture);
update app.customers set auth_user_id='00000000-0000-4000-8000-000000000004' where id=(
  select customer_id from app.screening_requests where reference=(select second_receipt->>'reference' from fixture));

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-000000000003","role":"authenticated","aal":"aal2","user_metadata":{"role":"super_admin"}}';
select is((public.admin_access()->>'staff')::boolean,false,'customer metadata cannot become a staff role');
select throws_ok($$select public.get_screening((select screening_id from fixture))$$,'42501',null,'customer cannot use staff projection for own request');
set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-000000000004","role":"authenticated","aal":"aal2"}';
select throws_ok($$select public.get_customer((select customer_id from fixture))$$,'42501',null,'second customer cannot see another profile');
select throws_ok($$insert into app.user_roles(user_id,role_code) values ('00000000-0000-4000-8000-000000000004','super_admin')$$,
  '42501',null,'ordinary authenticated client cannot grant roles');

set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1"}';
select is(public.admin_access()->>'aal','aal1','staff can discover MFA step');
select throws_ok('select public.admin_dashboard()','42501',null,'backend requires AAL2 even with a staff grant');
set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2"}';
select throws_ok(
  $$select ops.provision_staff('00000000-0000-4000-8000-000000000002','super_admin','Forbidden elevation',true)$$,
  '42501',null,'a signed-in administrator cannot call operator provisioning');
select is((public.admin_dashboard()->'screening'->>'total')::int,2,'AAL2 dashboard reads actual queue');
select is(jsonb_array_length(public.list_screenings(p_limit=>1)->'items'),1,'screening list enforces server pagination');
select throws_ok(
  $$select public.admin_command('case.create',(select screening_id from fixture),'{"expectedVersion":1,"assigneeId":"00000000-0000-4000-8000-000000000002","reason":"Example"}',gen_random_uuid())$$,
  '23514',null,'case cannot open before eligible manual review'
);
select lives_ok(
  $$select public.admin_command('screening.begin',(select screening_id from fixture),'{"expectedVersion":1}',gen_random_uuid())$$,'staff starts review');
select throws_ok(
  $$select public.admin_command('screening.begin',(select screening_id from fixture),'{"expectedVersion":1}',gen_random_uuid())$$,
  '40001','VERSION_CONFLICT','stale operations are rejected'
);
select lives_ok(
  $$select public.admin_command('screening.review',(select screening_id from fixture),'{"expectedVersion":2,"outcome":"case_ready","note":"Fictional review"}',gen_random_uuid())$$,'staff records separate review');
select is((public.get_screening((select screening_id from fixture))->>'prior_evictions')::boolean,true,'review preserves original answers');
update fixture set case_id=(public.admin_command('case.create',screening_id,
  '{"expectedVersion":3,"assigneeId":"00000000-0000-4000-8000-000000000002","reason":"Example case"}',
  '00000000-0000-4000-8000-000000000050')->>'id')::uuid;
select is(public.admin_command('case.create',(select screening_id from fixture),
  '{"expectedVersion":3,"assigneeId":"00000000-0000-4000-8000-000000000002","reason":"Example case"}',
  '00000000-0000-4000-8000-000000000050')->>'id',(select case_id::text from fixture),'case creation replay preserves the case');
select throws_ok(
  $$select public.admin_command('case.transition',(select case_id from fixture),'{"expectedVersion":1,"to":"assisting","reason":"Example"}',gen_random_uuid())$$,
  '23514',null,'case cannot skip verified matching and payment stages'
);
select lives_ok(
  $$select public.admin_command('case.transition',(select case_id from fixture),'{"expectedVersion":1,"to":"searching","reason":"Manual search"}',gen_random_uuid())$$,'case enters searching with history'
);
select lives_ok(
  $$select public.admin_command('case.note',(select case_id from fixture),'{"expectedVersion":2,"note":"Fictional confidential note"}',gen_random_uuid())$$,'case notes append separately');
select is(jsonb_array_length(public.get_case((select case_id from fixture))->'history'),2,'case history keeps opening and search transition');
select is(jsonb_array_length(public.get_case((select case_id from fixture))->'notes'),1,'case detail reads authorized private note');
select lives_ok(
  $$select public.admin_command('customer.update',(select customer_id from fixture),jsonb_build_object('firstName','Updated','lastName','Renter','email','other@example.test','preference','email','status','active',
    'expectedUpdatedAt',public.get_customer((select customer_id from fixture))->>'updated_at'),gen_random_uuid())$$,'authorized staff update contact details');
select is(public.get_customer((select customer_id from fixture))->>'email','sample@example.test','staff cannot overwrite a linked customer email');
select lives_ok(
  $$select public.admin_command('customer.note',(select customer_id from fixture),'{"note":"Fictional customer note"}',gen_random_uuid())$$,'private customer note can be added');
select lives_ok(
  $$select public.admin_command('case.assign',(select case_id from fixture),'{"expectedVersion":3,"assigneeId":"00000000-0000-4000-8000-000000000001","reason":"Coverage handoff"}',gen_random_uuid())$$,'scoped staff can hand off an assigned case');
select throws_ok($$select public.get_case((select case_id from fixture))$$,'P0002',null,'former case assignee loses case detail access');
select lives_ok(
  $$select public.admin_command('screening.assign',(select screening_id from fixture),'{"expectedVersion":3,"assigneeId":"00000000-0000-4000-8000-000000000001","reason":"Coverage handoff"}',gen_random_uuid())$$,'staff can hand off an assigned request');
select throws_ok($$select public.get_screening((select screening_id from fixture))$$,'P0002',null,'former reviewer loses access after both assignments change');
select throws_ok('select public.read_admin_settings()','42501',null,'operations role cannot read management settings');
select throws_ok('delete from ops.audit_logs','42501',null,'ordinary authenticated client cannot modify audit evidence');
set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}';
select is(jsonb_array_length(public.list_screenings(p_query=>'sample@example.test',p_status=>'reviewed',p_assigned=>'00000000-0000-4000-8000-000000000001',p_sort=>'oldest')->'items'),1,
  'screening search, state and assignment filters are enforced together');
select ok((public.get_case((select case_id from fixture))->'activity') @> '[{"action":"case.transition"}]'::jsonb,
  'case history is backed by audited transitions');
select lives_ok(
  $$select public.admin_command('case.next_step',(select case_id from fixture),'{"expectedVersion":4,"nextStep":"Wait for staff contact"}',gen_random_uuid())$$,
  'customer-facing next step uses its own field');
select is(public.get_case((select case_id from fixture))->>'next_step','Wait for staff contact','customer-facing copy stays separate from confidential case notes');
select lives_ok(
  $$select public.admin_command('case.transition',(select case_id from fixture),'{"expectedVersion":5,"to":"closed","reason":"Customer withdrew"}',gen_random_uuid())$$,
  'authorized staff can close a searching case');
select is(public.get_case((select case_id from fixture))->>'status','closed','case closure is persisted');
select lives_ok(
  $$select public.admin_command('settings.update',null,'{"code":"screening_follow_up_days","value":6,"expectedVersion":1}',gen_random_uuid())$$,'supervisor can update an allowlisted versioned setting');
select ok(jsonb_array_length(public.read_admin_settings()->'catalog')=5,'supervisor reads actual seeded service catalog');
reset role;
select ok(exists(select 1 from ops.audit_logs where action='settings.update'
  and actor_id='00000000-0000-4000-8000-000000000001'::uuid),'settings update writes a supervisor audit event');

select * from finish();
rollback;

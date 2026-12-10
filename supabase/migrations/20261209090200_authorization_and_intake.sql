begin;

grant create on schema app, ops, public to phs_authz, phs_staff, phs_ingress, phs_catalog;

-- The authorization executor can resolve live memberships and ownership through
-- narrow private functions. It has no write privileges or public table access.
grant select on app.profiles, app.user_roles, app.role_permissions, app.screening_requests, app.housing_cases to phs_authz;
create policy authz_profiles on app.profiles for select to phs_authz using (true);
create policy authz_roles on app.user_roles for select to phs_authz using (true);
create policy authz_permissions on app.role_permissions for select to phs_authz using (true);
create policy authz_screening on app.screening_requests for select to phs_authz using (true);
create policy authz_cases on app.housing_cases for select to phs_authz using (true);

create function ops.has_permission(permission text) returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce(ops.actor_aal() = 'aal2', false) and exists (
    select 1 from app.user_roles r join app.role_permissions p on p.role_code = r.role_code
    where r.user_id = ops.actor_id() and p.permission_code = permission
  )
$$;
alter function ops.has_permission(text) owner to phs_authz;
revoke all on function ops.has_permission(text) from public;
grant execute on function ops.has_permission(text) to phs_staff;

create function ops.screening_visible(screening uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from app.screening_requests r where r.id = screening and (
      ops.has_permission('scope.all')
      or (ops.has_permission('screening.read') and (r.assigned_to is null or r.assigned_to = ops.actor_id()))
      or (ops.has_permission('cases.manage') and exists (
        select 1 from app.housing_cases c where c.screening_id = r.id and c.assigned_to = ops.actor_id()
      ))
    )
  )
$$;
alter function ops.screening_visible(uuid) owner to phs_authz;
revoke all on function ops.screening_visible(uuid) from public;
grant execute on function ops.screening_visible(uuid) to phs_staff;

create function ops.case_visible(case_id uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select ops.has_permission('cases.manage') and exists (
    select 1 from app.housing_cases c where c.id = case_id and
      (c.assigned_to = ops.actor_id() or ops.has_permission('scope.all'))
  )
$$;
alter function ops.case_visible(uuid) owner to phs_authz;
revoke all on function ops.case_visible(uuid) from public;
grant execute on function ops.case_visible(uuid) to phs_staff;

create function ops.customer_visible(customer uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select (ops.has_permission('customers.manage') or ops.has_permission('screening.read') or ops.has_permission('cases.manage'))
    and exists (select 1 from app.screening_requests r where r.customer_id = customer and ops.screening_visible(r.id))
$$;
alter function ops.customer_visible(uuid) owner to phs_authz;
revoke all on function ops.customer_visible(uuid) from public;
grant execute on function ops.customer_visible(uuid) to phs_staff;

create function ops.staff_eligible(user_to_check uuid, permission text) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from app.user_roles r join app.role_permissions p on p.role_code = r.role_code
    where r.user_id = user_to_check and p.permission_code = permission)
$$;
alter function ops.staff_eligible(uuid,text) owner to phs_authz;
revoke all on function ops.staff_eligible(uuid,text) from public;
grant execute on function ops.staff_eligible(uuid,text) to phs_staff;

create function ops.intake_recipients() returns table(user_id uuid)
language sql stable security definer set search_path = ''
as $$
  select distinct r.user_id from app.user_roles r join app.role_permissions p on p.role_code = r.role_code
  where p.permission_code = 'screening.read'
$$;
alter function ops.intake_recipients() owner to phs_authz;
revoke all on function ops.intake_recipients() from public;
grant execute on function ops.intake_recipients() to phs_ingress;

create function public.admin_access() returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'staff', exists (select 1 from app.user_roles r where r.user_id = ops.actor_id()),
    'aal', case when ops.actor_aal() = 'aal2' then 'aal2' else 'aal1' end,
    'displayName', (select display_name from app.profiles p where p.user_id = ops.actor_id()),
    'permissions', coalesce((
      select jsonb_agg(distinct p.permission_code) from app.user_roles r join app.role_permissions p on p.role_code = r.role_code
      where r.user_id = ops.actor_id() and ops.actor_aal() = 'aal2'
    ), '[]'::jsonb)
  )
$$;
alter function public.admin_access() owner to phs_authz;
revoke all on function public.admin_access() from public, anon, authenticated, service_role;
grant execute on function public.admin_access() to authenticated;

create function ops.provision_staff(p_user uuid, p_role text, p_name text, p_grant boolean) returns void
language plpgsql set search_path = ''
as $$
begin
  if current_user <> 'postgres' or p_grant is null then
    raise exception 'Operator authorization required' using errcode = '42501';
  end if;
  lock table app.user_roles in share row exclusive mode;
  if p_grant then
    if not exists (select 1 from auth.users where id = p_user and email_confirmed_at is not null and deleted_at is null) then
      raise exception 'Verified Auth identity required' using errcode = '22023';
    end if;
    if not exists (select 1 from app.user_roles where role_code = 'super_admin') and p_role <> 'super_admin' then
      raise exception 'Provision a supervisor first' using errcode = '22023';
    end if;
    insert into app.profiles(user_id,display_name) values (p_user,btrim(p_name))
      on conflict (user_id) do nothing;
    insert into app.user_roles(user_id,role_code) values (p_user,p_role) on conflict do nothing;
  else
    if p_role = 'super_admin' and exists (select 1 from app.user_roles where user_id = p_user and role_code = p_role)
      and (select count(*) from app.user_roles where role_code = 'super_admin') <= 1 then
      raise exception 'Another supervisor is required' using errcode = '22023';
    end if;
    delete from app.user_roles where user_id = p_user and role_code = p_role;
  end if;
  insert into ops.audit_logs(actor_kind,action,entity_type,entity_id,correlation_id,outcome,details)
  values ('operator','staff.role_changed','staff',p_user,gen_random_uuid(),'success',jsonb_build_object('role',p_role,'grant',p_grant));
end;
$$;
revoke all on function ops.provision_staff(uuid,text,text,boolean) from public, anon, authenticated, service_role;

grant select on app.profiles, app.customers, app.screening_requests, app.screening_reviews, app.housing_cases,
  app.case_notes, app.customer_notes, app.case_status_history, app.service_catalog, app.notifications, app.business_settings, ops.audit_logs to phs_staff;
grant update (first_name,last_name,email,phone,preference,status,updated_at) on app.customers to phs_staff;
grant update (status,assigned_to,version) on app.screening_requests to phs_staff;
grant insert on app.screening_reviews, app.housing_cases, app.case_notes, app.customer_notes, app.case_status_history,
  app.notifications, ops.audit_logs to phs_staff;
grant update (assigned_to,status,next_step,version,updated_at) on app.housing_cases to phs_staff;
grant update (read_at) on app.notifications to phs_staff;
grant update (value,version,edited_by,updated_at) on app.business_settings to phs_staff;
grant update (label,unit_cents,active,updated_at) on app.service_catalog to phs_staff;
grant select, insert, update on ops.idempotency_keys to phs_staff, phs_ingress;
grant select, insert, update on ops.rate_buckets to phs_ingress;

create policy staff_profiles on app.profiles for select to phs_staff using (
  user_id = ops.actor_id() or ((ops.has_permission('screening.review') or ops.has_permission('cases.assign'))
  and (ops.staff_eligible(user_id,'screening.review') or ops.staff_eligible(user_id,'cases.manage')))
);
create policy staff_customers_read on app.customers for select to phs_staff using (ops.customer_visible(id));
create policy staff_customers_update on app.customers for update to phs_staff
  using (ops.has_permission('customers.manage') and ops.customer_visible(id))
  with check (ops.has_permission('customers.manage') and ops.customer_visible(id));
create policy staff_screening_read on app.screening_requests for select to phs_staff using (ops.screening_visible(id));
create policy staff_screening_update on app.screening_requests for update to phs_staff
  using (ops.has_permission('screening.review') and ops.screening_visible(id))
  with check (ops.has_permission('screening.review'));
create policy staff_reviews_read on app.screening_reviews for select to phs_staff using (ops.has_permission('screening.read') and ops.screening_visible(screening_id));
create policy staff_reviews_append on app.screening_reviews for insert to phs_staff
  with check (reviewer_id = ops.actor_id() and ops.has_permission('screening.review') and ops.screening_visible(screening_id));
create policy staff_cases_read on app.housing_cases for select to phs_staff using (ops.case_visible(id));
create policy staff_cases_create on app.housing_cases for insert to phs_staff
  with check (ops.has_permission('cases.manage') and ops.screening_visible(screening_id));
create policy staff_cases_change on app.housing_cases for update to phs_staff
  using (ops.case_visible(id)) with check (ops.has_permission('cases.manage'));
create policy staff_case_notes_read on app.case_notes for select to phs_staff using (ops.case_visible(case_id));
create policy staff_case_notes_append on app.case_notes for insert to phs_staff with check (ops.case_visible(case_id) and author_id = ops.actor_id());
create policy staff_customer_notes_read on app.customer_notes for select to phs_staff
  using (ops.has_permission('customers.manage') and ops.customer_visible(customer_id));
create policy staff_customer_notes_append on app.customer_notes for insert to phs_staff
  with check (ops.has_permission('customers.manage') and ops.customer_visible(customer_id) and author_id = ops.actor_id());
create policy staff_case_history_read on app.case_status_history for select to phs_staff using (ops.case_visible(case_id));
create policy staff_case_history_append on app.case_status_history for insert to phs_staff
  with check (actor_id = ops.actor_id() and ops.has_permission('cases.manage'));
create policy staff_notifications_read on app.notifications for select to phs_staff
  using (recipient_id = ops.actor_id() and (ops.has_permission('screening.read') or ops.has_permission('cases.manage')));
create policy staff_notifications_read_at on app.notifications for update to phs_staff
  using (recipient_id = ops.actor_id() and ops.has_permission('screening.read'))
  with check (recipient_id = ops.actor_id() and ops.has_permission('screening.read'));
create policy staff_notifications_append on app.notifications for insert to phs_staff
  with check (ops.has_permission('screening.review') and kind = 'screening_assigned' and ops.staff_eligible(recipient_id,'screening.review'));
create policy staff_settings_read on app.business_settings for select to phs_staff using (ops.has_permission('settings.manage'));
create policy staff_settings_update on app.business_settings for update to phs_staff
  using (ops.has_permission('settings.manage')) with check (ops.has_permission('settings.manage') and edited_by = ops.actor_id());
create policy staff_catalog_read on app.service_catalog for select to phs_staff using (ops.has_permission('catalog.manage'));
create policy staff_catalog_update on app.service_catalog for update to phs_staff
  using (ops.has_permission('catalog.manage')) with check (ops.has_permission('catalog.manage'));
create policy staff_audit_read on ops.audit_logs for select to phs_staff using (
  ops.has_permission('audit.read') or (ops.has_permission('dashboard.read') and actor_id = ops.actor_id())
);
create policy staff_audit_append on ops.audit_logs for insert to phs_staff
  with check (actor_kind = 'staff' and actor_id = ops.actor_id() and ops.actor_aal() = 'aal2');
create policy staff_idempotency on ops.idempotency_keys for all to phs_staff
  using (scope = 'staff:' || ops.actor_id()::text and ops.actor_aal() = 'aal2')
  with check (scope = 'staff:' || ops.actor_id()::text and ops.actor_aal() = 'aal2');

grant insert on app.customers, app.screening_requests, app.consent_records, app.notifications, ops.audit_logs to phs_ingress;
grant select (id, reference) on app.screening_requests to phs_ingress;
create policy intake_customers on app.customers for insert to phs_ingress with check (auth_user_id is null and status = 'provisional');
create policy intake_requests on app.screening_requests for insert to phs_ingress with check (assigned_to is null and status = 'submitted');
create policy intake_reference on app.screening_requests for select to phs_ingress using (true);
create policy intake_ack on app.consent_records for insert to phs_ingress
  with check (kind = 'privacy_acknowledgement' and actor_id is null and screening_id is not null);
create policy intake_notifications on app.notifications for insert to phs_ingress with check (kind = 'screening_received');
create policy intake_audit on ops.audit_logs for insert to phs_ingress
  with check (actor_kind = 'intake' and actor_id is null and action = 'screening.submitted');
create policy intake_idempotency on ops.idempotency_keys for all to phs_ingress using (scope = 'screening.submit') with check (scope = 'screening.submit');
create policy intake_rate on ops.rate_buckets for all to phs_ingress
  using (scope in ('screening.source','screening.destination')) with check (scope in ('screening.source','screening.destination'));

grant select on app.service_catalog to phs_catalog;
create policy public_published_catalog on app.service_catalog for select to phs_catalog using (active);
create function public.publish_catalog() returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('code',code,'label',label,'kind',kind,'unitCents',unit_cents,'currency',currency)
    order by kind desc, unit_cents, code),'[]'::jsonb) from app.service_catalog
$$;
alter function public.publish_catalog() owner to phs_catalog;
revoke all on function public.publish_catalog() from public, anon, authenticated, service_role;
grant execute on function public.publish_catalog() to anon, authenticated;

create function public.screening_rate_limit(p_source text, p_destination text) returns boolean
language plpgsql security definer set search_path = ''
as $$
declare b record; affected int;
begin
  for b in select * from (values
      ('screening.source',p_source,'15 minutes'::interval,5),
      ('screening.destination',p_destination,'1 hour'::interval,3)
    ) as windows(scope, subject, width, maximum)
  loop
    insert into ops.rate_buckets as bucket (scope,subject_hash,window_start,hits,expires_at)
      values (b.scope,b.subject,date_bin(b.width,now(),'2000-01-01 UTC'::timestamptz),1,now()+interval '24 hours')
      on conflict (scope,subject_hash,window_start) do update set hits = bucket.hits + 1
      where bucket.hits < b.maximum;
    get diagnostics affected = row_count;
    if affected = 0 then return false; end if;
  end loop;
  return true;
end;
$$;
alter function public.screening_rate_limit(text,text) owner to phs_ingress;
revoke all on function public.screening_rate_limit(text,text) from public, anon, authenticated, service_role;
grant execute on function public.screening_rate_limit(text,text) to service_role;

create function public.submit_screening(p_payload jsonb, p_key_hash text, p_digest text, p_request_id uuid) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare receipt ops.idempotency_keys%rowtype;
  customer_id uuid := gen_random_uuid();
  screening_id uuid := gen_random_uuid();
  ref text;
  result jsonb;
begin
  if (p_payload->'privacyAcknowledged') is distinct from 'true'::jsonb then
    raise exception 'Privacy acknowledgement required' using errcode = '22023';
  end if;
  insert into ops.idempotency_keys as existing(scope,key_hash,request_digest,expires_at)
    values ('screening.submit',p_key_hash,p_digest,now()+interval '24 hours')
    on conflict(scope,key_hash) do update set request_digest=excluded.request_digest,
      expires_at=excluded.expires_at, outcome_ref=null, response=null, created_at=now()
    where existing.expires_at <= now();
  select * into strict receipt from ops.idempotency_keys
    where scope='screening.submit' and key_hash=p_key_hash for update;
  if receipt.request_digest is distinct from p_digest then
    raise exception 'IDEMPOTENCY_CONFLICT' using errcode = '23505';
  end if;
  if receipt.response is not null then return receipt.response; end if;

  insert into app.customers(id,first_name,last_name,email,phone,preference)
    values (customer_id,p_payload->>'firstName',p_payload->>'lastName',p_payload->>'email',p_payload->>'phone',p_payload->>'preference');
  insert into app.screening_requests(id,customer_id,prior_evictions,verifiable_income,budget_cents,bedrooms,
      city_or_area,state,housing_type,move_timeframe,desired_move_on,funds_status,notes)
    values (screening_id,customer_id,(p_payload->>'priorEvictions')::boolean,(p_payload->>'verifiableIncome')::boolean,
      (p_payload->>'budgetCents')::bigint,(p_payload->>'bedrooms')::smallint,p_payload->>'cityOrArea',p_payload->>'state',
      p_payload->>'housingType',p_payload->>'moveTimeframe',(p_payload->>'desiredMoveOn')::date,p_payload->>'fundsStatus',p_payload->>'notes')
    returning reference into ref;
  insert into app.consent_records(customer_id,screening_id,kind,policy_version)
    values (customer_id,screening_id,'privacy_acknowledgement',p_payload->>'noticeVersion');
  insert into app.notifications(recipient_id,kind,entity_id)
    select user_id,'screening_received',screening_id from ops.intake_recipients();
  insert into ops.audit_logs(actor_kind,action,entity_type,entity_id,correlation_id,outcome)
    values ('intake','screening.submitted','screening',screening_id,p_request_id,'success');
  result := jsonb_build_object('reference',ref,'status','submitted');
  update ops.idempotency_keys set outcome_ref=screening_id,response=result
    where scope='screening.submit' and key_hash=p_key_hash;
  return result;
end;
$$;
alter function public.submit_screening(jsonb,text,text,uuid) owner to phs_ingress;
revoke all on function public.submit_screening(jsonb,text,text,uuid) from public, anon, authenticated, service_role;
grant execute on function public.submit_screening(jsonb,text,text,uuid) to service_role;

revoke create on schema app, ops, public from phs_authz, phs_staff, phs_ingress, phs_catalog;
commit;

begin;
set local lock_timeout='5s';

insert into app.permissions(code,description) values
  ('reports.read','Read and export organization-wide financial and operational totals'),
  ('staff.manage','Review and manage non-supervisor staff assignments');
insert into app.role_permissions(role_code,permission_code) values
  ('super_admin','reports.read'),('super_admin','staff.manage');

create role phs_reporting nologin nobypassrls;
grant phs_reporting to postgres;
grant usage on schema app,ops to phs_reporting;
grant create on schema public to phs_reporting;
grant execute on function ops.has_permission(text) to phs_reporting;
grant select(submitted_at) on app.screening_requests to phs_reporting;
grant select(created_at) on app.customers,app.housing_cases,app.landlords,app.properties,app.quotes to phs_reporting;
grant select(unlocked_at) on app.rental_applications to phs_reporting;
grant select(issued_at,total_cents,verified_cents) on app.invoices to phs_reporting;
grant select(verified_at,status,amount_cents,recorder_id,verifier_id) on app.payments to phs_reporting;
do $$
declare relation regclass;
begin
  foreach relation in array array['app.screening_requests','app.customers','app.housing_cases','app.landlords','app.properties',
    'app.quotes','app.rental_applications','app.invoices','app.payments']::regclass[] loop
    execute format('create policy reporting_source on %s for select to phs_reporting using (true)',relation);
  end loop;
end $$;

create function public.operations_report(p_from date,p_through date) returns jsonb
language plpgsql stable security definer set search_path='' set jit=off as $$
declare
  start_at timestamptz := p_from::timestamp at time zone 'UTC';
  end_at timestamptz := (p_through+1)::timestamp at time zone 'UTC';
  paid record;
begin
  if not ops.has_permission('reports.read') then raise exception 'Reporting permission or MFA required' using errcode='42501'; end if;
  if p_from is null or p_through is null or p_through<p_from or p_through-p_from>365 then
    raise exception 'Supply a reporting interval of at most 366 days' using errcode='22023';
  end if;
  select count(p.verified_at) as count,coalesce(sum(p.amount_cents),0) as amount into paid from app.payments p
    where p.verified_at>=start_at and p.verified_at<end_at and p.status='verified' and p.verifier_id<>p.recorder_id;
  return jsonb_build_object(
    'screenings',(select count(submitted_at) from app.screening_requests where submitted_at>=start_at and submitted_at<end_at),
    'customers',(select count(created_at) from app.customers where created_at>=start_at and created_at<end_at),
    'cases',(select count(created_at) from app.housing_cases where created_at>=start_at and created_at<end_at),
    'landlords',(select count(created_at) from app.landlords where created_at>=start_at and created_at<end_at),
    'properties',(select count(created_at) from app.properties where created_at>=start_at and created_at<end_at),
    'applications',(select count(unlocked_at) from app.rental_applications where unlocked_at>=start_at and unlocked_at<end_at),
    'quotes',(select count(created_at) from app.quotes where created_at>=start_at and created_at<end_at),
    'invoices',(select count(issued_at) from app.invoices where issued_at>=start_at and issued_at<end_at),
    'verified_payments',paid.count,'service_revenue_cents',paid.amount,
    'outstanding_cents',(select coalesce(sum(total_cents-verified_cents),0) from app.invoices where issued_at>=start_at and issued_at<end_at));
end
$$;
alter function public.operations_report(date,date) owner to phs_reporting;
revoke all on function public.operations_report(date,date) from public,anon,service_role;
grant execute on function public.operations_report(date,date) to authenticated;
revoke create on schema public from phs_reporting;

create function ops.staff_management_actor() returns uuid
language plpgsql stable set search_path='' as $$
declare actor uuid := ops.actor_id();
begin
  if ops.actor_aal() is distinct from 'aal2' or not exists(select 1 from app.user_roles u
    join app.role_permissions r on r.role_code=u.role_code where u.user_id=actor and r.permission_code='staff.manage') then
    raise exception 'Staff management permission or MFA required' using errcode='42501';
  end if;
  return actor;
end
$$;
revoke all on function ops.staff_management_actor() from public,anon,authenticated,service_role;

create function public.staff_management_read(p_after uuid default null) returns jsonb
language plpgsql stable security definer set search_path='' set jit=off as $$
declare items jsonb; actor uuid;
begin
  actor := ops.staff_management_actor();
  select coalesce(jsonb_agg(to_jsonb(s) order by s.id),'[]') into items from (
    select p.user_id as id,p.display_name as name,jsonb_agg(r.role_code order by r.role_code) as roles
    from app.user_roles r join app.profiles p on p.user_id=r.user_id
    where p_after is null or p.user_id>p_after group by p.user_id,p.display_name order by p.user_id limit 26) s;
  return jsonb_build_object('items',(select coalesce(jsonb_agg(item order by ord),'[]') from
    jsonb_array_elements(items) with ordinality as page(item,ord) where ord<=25),
    'nextCursor',case when jsonb_array_length(items)>25 then items->24->>'id' end,'viewerId',actor,
    'roles',(select coalesce(jsonb_object_agg(t.role_code,t.permissions),'{}') from (
      select role_code,jsonb_agg(permission_code order by permission_code) permissions from app.role_permissions group by role_code) t));
end
$$;
revoke all on function public.staff_management_read(uuid) from public,anon,service_role;
grant execute on function public.staff_management_read(uuid) to authenticated;

create function public.staff_management_command(p_user uuid,p_role text,p_grant boolean,p_name text default null) returns boolean
language plpgsql security definer set search_path='' as $$
declare actor uuid; granted_role text;
begin
  perform ops.staff_management_actor();
  lock table app.user_roles in share row exclusive mode;
  actor := ops.staff_management_actor();
  if p_user is null or p_user=actor or p_grant is null
    or exists(select 1 from app.user_roles where user_id=p_user and role_code='super_admin') then
    raise exception 'This staff assignment requires an authorized operator' using errcode='42501';
  end if;
  if p_role='all_staff_roles' and not p_grant then
    for granted_role in select role_code from app.user_roles where user_id=p_user loop
      perform ops.provision_staff(p_user,granted_role,null,false);
    end loop;
    insert into ops.audit_logs(actor_kind,actor_id,action,entity_type,entity_id,correlation_id,outcome)
      values('staff',actor,'staff.access_revoked','staff',p_user,gen_random_uuid(),'success');
    return true;
  end if;
  if not exists(select 1 from app.roles where code=p_role and code<>'super_admin') then
    raise exception 'This role requires an authorized operator' using errcode='42501';
  end if;
  if p_grant and (not coalesce(char_length(btrim(p_name)) between 1 and 120,false)
    or exists(select 1 from app.customers where auth_user_id=p_user and status='active')) then
    raise exception 'An eligible staff identity and display name are required' using errcode='22023';
  end if;
  if exists(select 1 from app.user_roles where user_id=p_user and role_code=p_role)=p_grant then return true; end if;
  perform ops.provision_staff(p_user,p_role,p_name,p_grant);
  insert into ops.audit_logs(actor_kind,actor_id,action,entity_type,entity_id,correlation_id,outcome,details)
    values('staff',actor,'staff.role_updated','staff',p_user,gen_random_uuid(),'success',jsonb_build_object('role',p_role,'granted',p_grant));
  return true;
end
$$;
revoke all on function public.staff_management_command(uuid,text,boolean,text) from public,anon,service_role;
grant execute on function public.staff_management_command(uuid,text,boolean,text) to authenticated;

commit;

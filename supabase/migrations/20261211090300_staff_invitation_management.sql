begin;
set local lock_timeout='5s';

create table ops.staff_accounts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid unique references auth.users(id),
  email text not null unique check (char_length(email)<=254 and email=lower(btrim(email)) and email ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'),
  name text not null check (char_length(btrim(name)) between 1 and 120),
  phone text check (phone ~ '^\+[1-9][0-9]{7,14}$'),
  title text check (char_length(title) between 1 and 100),
  department text check (char_length(department) between 1 and 100),
  proposed_role text references app.roles(code) check (proposed_role is distinct from 'super_admin'),
  status text not null default 'pending' check (status in ('pending','active','suspended','revoked')),
  suspended_roles text[] not null default '{}',
  activated_at timestamptz,
  sessions_after timestamptz,
  created_at timestamptz not null default now(),
  check (status not in ('active','suspended') or user_id is not null)
);
create table ops.staff_invitations (
  id uuid primary key,
  staff_id uuid not null references ops.staff_accounts(id),
  actor_id uuid not null references app.profiles(user_id),
  state text not null check (state in ('sending','provider_accepted','failed','revoked','accepted')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now()+interval '1 hour'
);
create index staff_invitation_history_idx on ops.staff_invitations(staff_id,created_at desc);
create index staff_invitation_actor_idx on ops.staff_invitations(actor_id,created_at desc);
create unique index staff_invitation_current_idx on ops.staff_invitations(staff_id) where state in ('sending','provider_accepted');
alter table ops.staff_accounts enable row level security;
alter table ops.staff_accounts force row level security;
alter table ops.staff_invitations enable row level security;
alter table ops.staff_invitations force row level security;
revoke all on ops.staff_accounts,ops.staff_invitations from public,anon,authenticated,service_role;

-- Existing staff with no managed session cutoff keep their original Auth behavior.
-- A cutoff is tied to the immutable Auth session start, so refreshing an old token cannot bypass it.
create or replace function ops.actor_aal() returns text
language sql stable security definer set search_path='' as $$
  with claims as (select nullif(current_setting('request.jwt.claims',true),'')::jsonb as jwt)
  select case when exists(select 1 from ops.staff_accounts a where a.user_id=ops.actor_id() and
    (a.status<>'active' or (a.sessions_after is not null and not exists(
      select 1 from auth.sessions s where s.user_id=a.user_id and s.id::text=claims.jwt->>'session_id' and s.created_at>a.sessions_after))))
    then null else claims.jwt->>'aal' end from claims
$$;

create or replace function ops.staff_management_actor() returns uuid
language plpgsql stable set search_path='' as $$
begin
  if not ops.has_permission('staff.manage') or not exists(select 1 from app.user_roles
    where user_id=ops.actor_id() and role_code='super_admin') then
    raise exception 'Super Administrator and MFA required' using errcode='42501';
  end if;
  return ops.actor_id();
end
$$;

-- Guard legacy operator/RPC paths as well as the new UI.
create function ops.guard_managed_staff_grant() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if exists(select 1 from ops.staff_accounts a where a.user_id=new.user_id and a.status<>'active')
    or exists(select 1 from app.customers c where c.auth_user_id=new.user_id) then
    raise exception 'Account is unavailable for a staff grant' using errcode='42501';
  end if;
  return new;
end
$$;
revoke all on function ops.guard_managed_staff_grant() from public,anon,authenticated,service_role;
create trigger staff_managed_grant before insert or update of user_id on app.user_roles
  for each row execute function ops.guard_managed_staff_grant();

create function ops.guard_staff_customer_binding() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if new.auth_user_id is distinct from old.auth_user_id and new.auth_user_id is not null and (
    exists(select 1 from ops.staff_accounts where user_id=new.auth_user_id)
    or exists(select 1 from auth.users u where u.id=new.auth_user_id and u.raw_app_meta_data ? 'phs_staff_invite')
  ) then raise exception 'This Auth identity is unavailable for a customer binding' using errcode='42501'; end if;
  return new;
end
$$;
revoke all on function ops.guard_staff_customer_binding() from public,anon,authenticated,service_role;
create trigger staff_customer_binding before update of auth_user_id on app.customers
  for each row execute function ops.guard_staff_customer_binding();

create view ops.staff_directory_v as
select coalesce(a.id,p.user_id) as id,coalesce(a.user_id,p.user_id) as auth_id,
  coalesce(a.name,p.display_name) as name,coalesce(a.email,lower(u.email)) as email,a.phone,a.title,a.department,
  coalesce(a.status,'active') as status,a.proposed_role,a.activated_at,u.last_sign_in_at,
  exists(select 1 from auth.mfa_factors f where f.user_id=u.id and f.factor_type='totp' and f.status='verified') as mfa,
  coalesce((select array_agg(r.role_code order by r.role_code) from app.user_roles r where r.user_id=u.id),
    case when a.status='suspended' then a.suspended_roles when a.status in ('pending','revoked') then array[a.proposed_role] end,'{}') as roles
from (select distinct r.user_id from app.user_roles r) existing
join app.profiles p on p.user_id=existing.user_id
full join ops.staff_accounts a on a.user_id=p.user_id
left join auth.users u on u.id=coalesce(a.user_id,p.user_id)
where u.deleted_at is null;
revoke all on ops.staff_directory_v from public,anon,authenticated,service_role;

create function public.staff_directory_read(p_query text default null,p_role text default null,p_status text default null,
  p_after uuid default null,p_staff uuid default null) returns jsonb
language plpgsql stable security definer set search_path='' set jit=off as $$
declare actor uuid:=ops.staff_management_actor(); info record; items jsonb; history jsonb; activity jsonb;
begin
  if char_length(p_query)>120 or char_length(p_role)>40 or char_length(p_status)>20 then
    raise exception 'Invalid staff filter' using errcode='22023';
  end if;
  if p_staff is not null then
    select * into info from ops.staff_directory_v where id=p_staff;
    if not found then raise exception 'Staff account unavailable' using errcode='P0002'; end if;
    select coalesce(jsonb_agg(to_jsonb(t) order by t.created_at desc),'[]') into history from (
      select created_at,expires_at,case when state='sending' and created_at<now()-interval '5 minutes' then 'failed'
        when state='provider_accepted' and expires_at<=now() then 'expired' else state end as state
      from ops.staff_invitations where staff_id=p_staff order by created_at desc limit 20
    ) t;
    select coalesce(jsonb_agg(to_jsonb(t) order by t.created_at desc),'[]') into activity from (
      select action,created_at from ops.audit_logs where entity_type='staff' and entity_id in (p_staff,info.auth_id)
        order by created_at desc limit 20
    ) t;
    return (to_jsonb(info)-'auth_id') || jsonb_build_object('editable',info.auth_id is distinct from actor and not ('super_admin'=any(info.roles)),
      'history',history,'activity',activity);
  end if;
  select coalesce(jsonb_agg(to_jsonb(t) order by t.id),'[]') into items from (
    select id,name,email,status,roles,mfa from ops.staff_directory_v
    where (p_query is null or strpos(lower(concat_ws(' ',name,email)),lower(btrim(p_query)))>0)
      and (p_role is null or p_role=any(roles)) and (p_status is null or p_status=status)
      and (p_after is null or id>p_after) order by id limit 26
  ) t;
  return jsonb_build_object('items',(select coalesce(jsonb_agg(item order by ord),'[]') from jsonb_array_elements(items)
    with ordinality as page(item,ord) where ord<=25),
    'nextCursor',case when jsonb_array_length(items)>25 then items->24->>'id' end,
    'counts',(select jsonb_build_object('total',count(*),'active',count(*) filter(where status='active'),
      'pending',count(*) filter(where status='pending'),
      'suspended',count(*) filter(where status='suspended')) from ops.staff_directory_v),
    'roles',(select jsonb_agg(jsonb_build_object('code',r.code,'label',r.label,'permissions',
      coalesce((select jsonb_agg(jsonb_build_object('code',p.code,'description',p.description) order by p.code)
      from app.role_permissions m join app.permissions p on p.code=m.permission_code where m.role_code=r.code),'[]'))
      order by r.code) from app.roles r));
end
$$;
revoke all on function public.staff_directory_read(text,text,text,uuid,uuid) from public,anon,service_role;
grant execute on function public.staff_directory_read(text,text,text,uuid,uuid) to authenticated;

create function ops.staff_event(p_actor uuid,p_staff uuid,p_action text,p_id uuid,p_outcome text default 'success') returns void
language sql set search_path='' as $$
  insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome)
  values(p_actor,'staff',p_action,'staff',p_staff,p_id,p_outcome)
$$;
revoke all on function ops.staff_event(uuid,uuid,text,uuid,text) from public,anon,authenticated,service_role;

create function public.staff_invitation_reserve(p_request uuid,p_staff uuid default null,p_profile jsonb default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid:=ops.staff_management_actor(); a ops.staff_accounts%rowtype; job ops.staff_invitations%rowtype; e text;
begin
  if p_request is null then raise exception 'Invitation request required' using errcode='22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended('phs.staff:' || actor::text,0));
  select * into job from ops.staff_invitations where id=p_request;
  if found then
    if job.actor_id<>actor or job.staff_id<>coalesce(p_staff,p_request) then raise exception 'Invitation conflict' using errcode='23505'; end if;
    return jsonb_build_object('state',job.state);
  end if;
  if (select count(*) from ops.staff_invitations where actor_id=actor and created_at>now()-interval '1 hour')>=20 then
    raise exception 'Invitation limit reached' using errcode='P0001';
  end if;
  if p_staff is null then
    if p_profile is null or jsonb_typeof(p_profile)<>'object' or octet_length(p_profile::text)>1200 or
       p_profile-array['email','name','role','phone','title','department']<>'{}' or
       not exists(select 1 from app.roles where code=p_profile->>'role' and code<>'super_admin') then
      raise exception 'Valid staff profile and role required' using errcode='22023';
    end if;
    e:=lower(btrim(p_profile->>'email'));
    if exists(select 1 from auth.users where lower(email)=e and deleted_at is null) then
      raise exception 'Email is unavailable for automatic staff provisioning' using errcode='23505';
    end if;
    insert into ops.staff_accounts(id,email,name,phone,title,department,proposed_role)
      values(p_request,e,btrim(p_profile->>'name'),nullif(btrim(p_profile->>'phone'),''),nullif(btrim(p_profile->>'title'),''),
        nullif(btrim(p_profile->>'department'),''),p_profile->>'role') returning * into a;
  else
    select * into a from ops.staff_accounts where id=p_staff and status in ('pending','revoked') for update;
    if not found then raise exception 'Pending staff account unavailable' using errcode='P0002'; end if;
    if exists(select 1 from ops.staff_invitations where staff_id=a.id and
      (created_at>now()-interval '2 minutes' or (state='sending' and created_at>now()-interval '5 minutes')))
      or (select count(*) from ops.staff_invitations where staff_id=a.id and created_at>now()-interval '1 day')>=5 then
      raise exception 'Invitation resend limit reached' using errcode='P0001';
    end if;
    update ops.staff_accounts set status='pending' where id=a.id;
    update ops.staff_invitations set state='revoked' where staff_id=a.id and state in ('sending','provider_accepted');
  end if;
  insert into ops.staff_invitations(id,staff_id,actor_id,state) values(p_request,a.id,actor,'sending');
  perform ops.staff_event(actor,a.id,'staff.invite_requested',p_request);
  return jsonb_build_object('state','reserved','actor',actor);
end
$$;
revoke all on function public.staff_invitation_reserve(uuid,uuid,jsonb) from public,anon,service_role;
grant execute on function public.staff_invitation_reserve(uuid,uuid,jsonb) to authenticated;

alter table ops.staff_invitations add column email_verified_at timestamptz;

create function public.staff_invitation_worker(p_request uuid,p_actor uuid,p_action text,p_user uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a ops.staff_accounts%rowtype; job ops.staff_invitations%rowtype; u auth.users%rowtype;
begin
  select s.* into a from ops.staff_accounts s join ops.staff_invitations i on i.staff_id=s.id
    where i.id=p_request and i.actor_id=p_actor for update of s;
  if not found then raise exception 'Invitation unavailable' using errcode='P0002'; end if;
  select * into job from ops.staff_invitations where id=p_request for update;
  if job.state<>'sending' or a.status<>'pending' then
    raise exception 'Invitation unavailable' using errcode='P0002';
  end if;
  if p_action='failed' then
    update ops.staff_invitations set state='failed' where id=job.id;
    perform ops.staff_event(p_actor,a.id,'staff.invite_failed',job.id,'denied');
    return jsonb_build_object('state','failed');
  end if;
  if job.created_at<=now()-interval '5 minutes' or not exists(select 1 from app.user_roles
    where user_id=p_actor and role_code='super_admin') or not ops.staff_eligible(p_actor,'staff.manage') then
    raise exception 'Invitation unavailable' using errcode='42501';
  end if;
  select * into u from auth.users where lower(email)=a.email and deleted_at is null;
  if u.id is not null and (u.raw_app_meta_data->>'phs_staff_invite' is distinct from a.id::text
    or u.raw_app_meta_data ? 'phs_customer' or (a.user_id is not null and a.user_id<>u.id)
    or exists(select 1 from app.user_roles where user_id=u.id)
    or exists(select 1 from app.customers where auth_user_id=u.id)) then
    raise exception 'Account unavailable for staff provisioning' using errcode='23505';
  end if;
  if p_action='resolve' then
    if a.user_id is not null and u.id is null then raise exception 'Account unavailable' using errcode='P0002'; end if;
    return jsonb_build_object('email',a.email,'staff',a.id,'user',u.id,'verified',u.email_confirmed_at is not null,
      'name',a.name,'roleLabel',(select label from app.roles where code=a.proposed_role));
  elsif p_action='bind' and p_user is not null and p_user=u.id then
    update ops.staff_accounts set user_id=p_user where id=a.id;
    return jsonb_build_object('state','bound');
  elsif p_action='accepted' and a.user_id is not null and a.user_id=u.id then
    update ops.staff_invitations set state='provider_accepted' where id=job.id;
    perform ops.staff_event(p_actor,a.id,'staff.invite_provider_accepted',job.id);
    return jsonb_build_object('state','provider_accepted');
  end if;
  raise exception 'Invitation operation unavailable' using errcode='22023';
end
$$;
revoke all on function public.staff_invitation_worker(uuid,uuid,text,uuid) from public,anon,authenticated;
grant execute on function public.staff_invitation_worker(uuid,uuid,text,uuid) to service_role;

create function public.staff_activate(p_accept boolean default false) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid:=ops.actor_id(); a ops.staff_accounts%rowtype; job ops.staff_invitations%rowtype;
  jwt jsonb:=nullif(current_setting('request.jwt.claims',true),'')::jsonb;
  started timestamptz;
begin
  if coalesce(p_accept,false) then lock table app.user_roles in share row exclusive mode; end if;
  select * into a from ops.staff_accounts where user_id=actor for update;
  if not found or not exists(select 1 from auth.users u where u.id=actor and u.deleted_at is null
    and u.email_confirmed_at is not null and lower(u.email)=a.email and u.raw_app_meta_data->>'phs_staff_invite'=a.id::text
    and not (u.raw_app_meta_data ? 'phs_customer')) or exists(select 1 from app.customers where auth_user_id=actor) then
    return jsonb_build_object('state','unavailable');
  end if;
  if a.status='active' then return jsonb_build_object('state','active'); end if;
  if a.status<>'pending' then return jsonb_build_object('state','unavailable'); end if;
  select * into job from ops.staff_invitations where staff_id=a.id and state in ('sending','provider_accepted') for update;
  if not found then return jsonb_build_object('state','unavailable'); end if;
  if job.expires_at<=now() then return jsonb_build_object('state','expired'); end if;
  if job.state='sending' then return jsonb_build_object('state','sending'); end if;
  select s.created_at into started from auth.sessions s where s.user_id=actor and s.id::text=jwt->>'session_id';
  if started is null or started<job.created_at then return jsonb_build_object('state','unavailable'); end if;
  if not coalesce(p_accept,false) and (jwt->'amr' @> '[{"method":"otp"}]' or jwt->'amr' @> '[{"method":"invite"}]'
    or jwt->'amr' @> '[{"method":"magiclink"}]') then
    if job.email_verified_at is null then
      update ops.staff_invitations set email_verified_at=clock_timestamp() where id=job.id;
    end if;
    return jsonb_build_object('state','password');
  end if;
  if job.email_verified_at is null or started<=job.email_verified_at
    or not coalesce(jwt->'amr' @> '[{"method":"password"}]',false) then
    return jsonb_build_object('state','unavailable');
  end if;
  if not coalesce(p_accept,false) or jwt->>'aal' is distinct from 'aal2' or not coalesce(jwt->'amr' @> '[{"method":"totp"}]',false)
    or not exists(select 1 from auth.mfa_factors where user_id=actor and factor_type='totp' and status='verified') then
    return jsonb_build_object('state','mfa_required');
  end if;
  update ops.staff_accounts set status='active',activated_at=clock_timestamp(),sessions_after=job.email_verified_at where id=a.id;
  perform ops.provision_staff(actor,a.proposed_role,a.name,true);
  update ops.staff_invitations set state='accepted' where id=job.id;
  perform ops.staff_event(actor,a.id,'staff.activated',job.id);
  return jsonb_build_object('state','active');
end
$$;
revoke all on function public.staff_activate(boolean) from public,anon,service_role;
grant execute on function public.staff_activate(boolean) to authenticated;

create function public.staff_account_manage(p_staff uuid,p_action text,p_profile jsonb default '{}') returns boolean
language plpgsql security definer set search_path='' as $$
declare actor uuid:=ops.staff_management_actor(); target record; a ops.staff_accounts%rowtype; r text;
begin
  lock table app.user_roles in share row exclusive mode;
  actor:=ops.staff_management_actor();
  select * into target from ops.staff_directory_v where id=p_staff;
  if not found then raise exception 'Staff account unavailable' using errcode='P0002'; end if;
  if target.auth_id=actor or 'super_admin'=any(target.roles) then
    raise exception 'Protected supervisor account' using errcode='42501';
  end if;
  select * into a from ops.staff_accounts where id=p_staff for update;
  if not found then
    insert into ops.staff_accounts(id,user_id,email,name,status)
      values(p_staff,target.auth_id,target.email,target.name,'active') returning * into a;
  end if;
  case p_action
    when 'edit' then
      if p_profile is null or jsonb_typeof(p_profile)<>'object' or octet_length(p_profile::text)>800
        or p_profile-array['name','phone','title','department']<>'{}' then
        raise exception 'Invalid staff profile' using errcode='22023';
      end if;
      update ops.staff_accounts set name=btrim(p_profile->>'name'),phone=nullif(btrim(p_profile->>'phone'),''),
        title=nullif(btrim(p_profile->>'title'),''),department=nullif(btrim(p_profile->>'department'),'') where id=a.id;
      update app.profiles set display_name=btrim(p_profile->>'name') where user_id=a.user_id;
    when 'role' then
      r:=p_profile->>'role';
      if not exists(select 1 from app.roles where code=r and code<>'super_admin') then
        raise exception 'Role cannot be assigned here' using errcode='42501';
      end if;
      if a.status='active' then
        for r in select role_code from app.user_roles where user_id=a.user_id and role_code<>p_profile->>'role' loop
          perform ops.provision_staff(a.user_id,r,null,false);
        end loop;
        perform ops.provision_staff(a.user_id,p_profile->>'role',a.name,true);
      end if;
      update ops.staff_accounts set proposed_role=p_profile->>'role',
        suspended_roles=case when a.status='suspended' then array[p_profile->>'role'] else suspended_roles end
        where id=a.id;
    when 'suspend' then
      if a.status<>'active' or cardinality(target.roles)=0 then raise exception 'Staff is not active' using errcode='22023'; end if;
      update ops.staff_accounts set status='suspended',suspended_roles=target.roles,sessions_after=clock_timestamp() where id=a.id;
      foreach r in array target.roles loop perform ops.provision_staff(a.user_id,r,null,false); end loop;
    when 'restore' then
      if a.status<>'suspended' or cardinality(a.suspended_roles)=0 then
        raise exception 'Staff is not suspended' using errcode='22023';
      end if;
      update ops.staff_accounts set status='active',suspended_roles='{}',sessions_after=clock_timestamp() where id=a.id;
      foreach r in array a.suspended_roles loop perform ops.provision_staff(a.user_id,r,a.name,true); end loop;
    when 'revoke_sessions' then
      if a.status<>'active' then raise exception 'Staff is not active' using errcode='22023'; end if;
      update ops.staff_accounts set sessions_after=clock_timestamp() where id=a.id;
    when 'revoke' then
      if a.status<>'pending' then raise exception 'Staff invitation is not pending' using errcode='22023'; end if;
      update ops.staff_accounts set status='revoked' where id=a.id;
      update ops.staff_invitations set state='revoked' where staff_id=a.id and state in ('sending','provider_accepted');
    else raise exception 'Invalid staff account action' using errcode='22023';
  end case;
  perform ops.staff_event(actor,a.id,'staff.' || p_action,gen_random_uuid());
  return true;
end
$$;
revoke all on function public.staff_account_manage(uuid,text,jsonb) from public,anon,service_role;
grant execute on function public.staff_account_manage(uuid,text,jsonb) to authenticated;

-- Managed accounts have a single authoritative mutation path.
create or replace function public.staff_management_command(p_user uuid,p_role text,p_grant boolean,p_name text default null) returns boolean
language plpgsql security definer set search_path='' as $$
declare actor uuid; granted_role text;
begin
  perform ops.staff_management_actor();
  lock table app.user_roles in share row exclusive mode;
  actor := ops.staff_management_actor();
  if p_user is null or p_user=actor or p_grant is null or exists(select 1 from ops.staff_accounts where user_id=p_user)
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

commit;

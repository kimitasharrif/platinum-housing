begin;
set local lock_timeout='5s';

create table ops.customer_invitation_dispatches (
  id uuid primary key,
  customer_id uuid not null references app.customers(id),
  case_id uuid references app.housing_cases(id),
  actor_id uuid not null references app.profiles(user_id),
  destination text not null,
  invitation_id uuid unique references app.customer_invitations(id),
  state text not null default 'sending' check (state in ('sending','provider_accepted','failed','cancelled')),
  created_at timestamptz not null default now(),
  finished_at timestamptz
);
create index customer_invitation_dispatch_recent on ops.customer_invitation_dispatches(customer_id,created_at desc);
create index customer_invitation_staff_recent on ops.customer_invitation_dispatches(actor_id,created_at desc);
create unique index customer_invitation_one_send on ops.customer_invitation_dispatches(customer_id) where state='sending';
alter table ops.customer_invitation_dispatches enable row level security;
alter table ops.customer_invitation_dispatches force row level security;
revoke all on ops.customer_invitation_dispatches from public,anon,authenticated,service_role;

create function ops.invitation_staff(p_customer uuid) returns uuid
language plpgsql stable set search_path='' as $$
begin
  if not (ops.has_permission('customers.invite') and ops.customer_visible(p_customer)) then
    raise exception 'Invitation access required' using errcode='42501';
  end if;
  return ops.actor_id();
end
$$;
revoke all on function ops.invitation_staff(uuid) from public,anon,authenticated,service_role;

create function public.customer_invitation_manage(p_customer uuid,p_action text default 'status',p_request uuid default null,
  p_case uuid default null,p_confirmed boolean default false) returns jsonb
language plpgsql security definer set search_path='' set jit=off as $$
declare
  actor uuid := ops.invitation_staff(p_customer);
  customer app.customers%rowtype;
  dispatch ops.customer_invitation_dispatches%rowtype;
  latest record;
  identity record;
  history jsonb;
begin
  if p_action='reserve' then perform pg_advisory_xact_lock(hashtextextended('phs.invite:' || actor::text,0)); end if;
  select * into customer from app.customers where id=p_customer for update;
  if not found then raise exception 'Customer unavailable' using errcode='P0002'; end if;
  if p_action='reserve' then
    if p_request is null or p_confirmed is distinct from true or customer.status<>'provisional'
      or customer.auth_user_id is not null or customer.email is null then
      raise exception 'Eligible customer, saved email and identity confirmation are required' using errcode='22023';
    end if;
    if p_case is not null and not exists(select 1 from app.housing_cases h join app.screening_requests s on s.id=h.screening_id
      where h.id=p_case and s.customer_id=p_customer and ops.case_visible(h.id)) then
      raise exception 'Housing case unavailable' using errcode='P0002';
    end if;
    select * into dispatch from ops.customer_invitation_dispatches where id=p_request;
    if found then
      if dispatch.customer_id<>p_customer or dispatch.actor_id<>actor or dispatch.case_id is distinct from p_case then
        raise exception 'IDEMPOTENCY_CONFLICT' using errcode='23505';
      end if;
      return jsonb_build_object('state',dispatch.state);
    end if;
    update ops.customer_invitation_dispatches set state='failed',finished_at=now()
      where customer_id=p_customer and state='sending' and created_at<now()-interval '5 minutes';
    if exists(select 1 from ops.customer_invitation_dispatches where customer_id=p_customer and
      (state='sending' or created_at>now()-interval '2 minutes'))
      or (select count(*) from ops.customer_invitation_dispatches where customer_id=p_customer and created_at>now()-interval '1 day')>=5
      or (select count(*) from ops.customer_invitation_dispatches where actor_id=actor and created_at>now()-interval '1 hour')>=20 then
      raise exception 'Invitation resend limit reached' using errcode='P0001';
    end if;
    insert into ops.customer_invitation_dispatches(id,customer_id,case_id,actor_id,destination)
      values(p_request,p_customer,p_case,actor,customer.email);
    insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome)
      values(actor,'staff','customer.invite_requested','customer',p_customer,p_request,'success');
    return jsonb_build_object('state','reserved','actor',actor);
  elsif p_action in ('revoke','suspend','restore') then
    if p_action='revoke' then
      update app.customer_invitations set revoked_at=now() where customer_id=p_customer and claimed_at is null and revoked_at is null;
      update ops.customer_invitation_dispatches set state='cancelled',finished_at=now()
        where customer_id=p_customer and state='sending';
    else
      if customer.auth_user_id is null or (p_action='restore' and (not exists(select 1 from auth.users where id=customer.auth_user_id
        and deleted_at is null and email_confirmed_at is not null and lower(email)=customer.email)
        or exists(select 1 from app.user_roles where user_id=customer.auth_user_id))) then
        raise exception 'Verified customer account required' using errcode='22023';
      end if;
      update app.customers set status=case when p_action='suspend' then 'inactive' else 'active' end,updated_at=clock_timestamp()
        where id=p_customer;
    end if;
    insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome)
      values(actor,'staff','customer.portal_' || p_action,'customer',p_customer,gen_random_uuid(),'success');
    return jsonb_build_object('state','updated');
  elsif p_action is distinct from 'status' then
    raise exception 'Invalid invitation action' using errcode='22023';
  end if;

  select i.* into latest from app.customer_invitations i where i.customer_id=p_customer order by i.created_at desc,i.id desc limit 1;
  select * into dispatch from ops.customer_invitation_dispatches where customer_id=p_customer order by created_at desc,id desc limit 1;
  select u.email_confirmed_at,u.last_sign_in_at,lower(u.email)=customer.email as email_matches into identity
    from auth.users u where u.id=coalesce(customer.auth_user_id,latest.expected_user_id) and u.deleted_at is null;
  select coalesce(jsonb_agg(to_jsonb(h) order by h.created_at desc),'[]') into history from (
    select d.created_at,case when i.claimed_at is not null then 'accepted' when d.state='cancelled' then 'revoked'
      when d.state='failed' or (d.state='sending' and d.created_at<=now()-interval '5 minutes') then 'delivery_failed'
      when i.revoked_at is not null then 'revoked' when i.expires_at<=now() then 'expired' else d.state end as state
    from ops.customer_invitation_dispatches d left join app.customer_invitations i on i.id=d.invitation_id
    where d.customer_id=p_customer order by d.created_at desc limit 20
  ) h;
  return jsonb_build_object('account',case when customer.auth_user_id is null then 'unlinked'
    when customer.status='active' then 'active' else 'suspended' end,
    'emailVerified',coalesce(identity.email_matches and identity.email_confirmed_at is not null,false),
    'state',case when latest.claimed_at is not null then 'accepted'
      when dispatch.state='failed' or (dispatch.state='sending' and dispatch.created_at<=now()-interval '5 minutes') then 'delivery_failed'
      when dispatch.state='sending' then 'sending' when dispatch.state='cancelled' or latest.revoked_at is not null then 'revoked'
      when latest.expires_at<=now() then 'expired' when latest.id is not null then 'pending' else 'not_invited' end,
    'lastInvitation',coalesce(dispatch.created_at,latest.created_at),'activatedAt',latest.claimed_at,
    'lastSignIn',case when customer.auth_user_id is not null then identity.last_sign_in_at end,'history',history);
end
$$;
revoke all on function public.customer_invitation_manage(uuid,text,uuid,uuid,boolean) from public,anon,service_role;
grant execute on function public.customer_invitation_manage(uuid,text,uuid,uuid,boolean) to authenticated;

create function ops.check_invitation_dispatch(p_request uuid,p_actor uuid) returns ops.customer_invitation_dispatches
language plpgsql set search_path='' as $$
declare job ops.customer_invitation_dispatches%rowtype;
begin
  select * into job from ops.customer_invitation_dispatches where id=p_request;
  if not found or job.actor_id is distinct from p_actor then
    raise exception 'Invitation unavailable' using errcode='P0002';
  end if;
  perform 1 from app.customers where id=job.customer_id and status='provisional' and auth_user_id is null
    and email=job.destination for update;
  if not found or not ops.staff_eligible(p_actor,'customers.invite') then
    raise exception 'Customer or staff access changed' using errcode='42501';
  end if;
  select * into job from ops.customer_invitation_dispatches where id=p_request and state='sending'
    and created_at>now()-interval '5 minutes' for update;
  if not found then raise exception 'Invitation unavailable' using errcode='P0002'; end if;
  return job;
end
$$;
revoke all on function ops.check_invitation_dispatch(uuid,uuid) from public,anon,authenticated,service_role;

create function public.customer_invitation_worker(p_request uuid,p_actor uuid,p_action text,p_user uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  job ops.customer_invitation_dispatches%rowtype;
  account auth.users%rowtype;
  invite uuid;
begin
  if p_action='failed' then
    perform 1 from app.customers c join ops.customer_invitation_dispatches d on d.customer_id=c.id
      where d.id=p_request and d.actor_id=p_actor for update of c;
    update ops.customer_invitation_dispatches set state='failed',finished_at=now()
      where id=p_request and actor_id=p_actor and state='sending' returning * into job;
    if found then
      update app.customer_invitations set revoked_at=now() where id=job.invitation_id and claimed_at is null and revoked_at is null;
      insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome)
        values(p_actor,'staff','customer.invite_failed','customer',job.customer_id,p_request,'denied');
    end if;
    return '{}'::jsonb;
  end if;
  job := ops.check_invitation_dispatch(p_request,p_actor);
  if p_action='resolve' then
    select * into account from auth.users where lower(email)=job.destination and deleted_at is null limit 1;
    if found and (account.raw_app_meta_data->>'phs_customer' is distinct from job.customer_id::text
      or exists(select 1 from app.user_roles where user_id=account.id)
      or exists(select 1 from app.customers where auth_user_id=account.id)) then
      raise exception 'Account requires operator review' using errcode='42501';
    end if;
    return jsonb_build_object('customer',job.customer_id,'email',job.destination,'user',account.id,
      'verified',account.email_confirmed_at is not null);
  elsif p_action='bind' then
    if not exists(select 1 from auth.users where id=p_user and lower(email)=job.destination and deleted_at is null
      and raw_app_meta_data->>'phs_customer'=job.customer_id::text)
      or exists(select 1 from app.user_roles where user_id=p_user)
      or exists(select 1 from app.customers where auth_user_id=p_user) then
      raise exception 'Account requires operator review' using errcode='42501';
    end if;
    if job.invitation_id is not null then raise exception 'Already prepared' using errcode='22023'; end if;
    update app.customer_invitations set revoked_at=now() where customer_id=job.customer_id and claimed_at is null and revoked_at is null;
    insert into app.customer_invitations(customer_id,expected_user_id,destination,expires_at)
      values(job.customer_id,p_user,job.destination,now()+interval '1 hour') returning id into invite;
    update ops.customer_invitation_dispatches set invitation_id=invite where id=p_request;
  elsif p_action='accepted' and job.invitation_id is not null then
    update ops.customer_invitation_dispatches set state='provider_accepted',finished_at=now() where id=p_request;
    insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome)
      values(p_actor,'staff','customer.invite_submitted','customer',job.customer_id,p_request,'success');
  else
    raise exception 'Invalid invitation dispatch' using errcode='22023';
  end if;
  return '{}'::jsonb;
end
$$;
revoke all on function public.customer_invitation_worker(uuid,uuid,text,uuid) from public,anon,authenticated;
grant execute on function public.customer_invitation_worker(uuid,uuid,text,uuid) to service_role;

create function ops.is_managed_customer_portal(p_user uuid,p_customer uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select exists(select 1 from auth.users where id=p_user and raw_app_meta_data->>'phs_customer'=p_customer::text)
$$;
revoke all on function ops.is_managed_customer_portal(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function ops.is_managed_customer_portal(uuid,uuid) to phs_staff;

create function ops.enforce_customer_portal_binding() returns trigger
language plpgsql set search_path='' as $$
begin
  if old.auth_user_id is not null and new.status is distinct from old.status and current_user<>'postgres'
    and ops.is_managed_customer_portal(old.auth_user_id,old.id) then
    raise exception 'Use portal access management to change linked account status' using errcode='42501';
  end if;
  if old.auth_user_id is null and new.auth_user_id is not null then
    if current_user<>'postgres' then
      raise exception 'Pending customer invitation required' using errcode='42501';
    end if;
    if exists(select 1 from app.user_roles where user_id=new.auth_user_id)
      or exists(select 1 from auth.users u where u.id=new.auth_user_id and u.raw_app_meta_data ? 'phs_customer'
        and (u.raw_app_meta_data->>'phs_customer' is distinct from new.id::text or not exists(
          select 1 from app.customer_invitations i join ops.customer_invitation_dispatches d on d.invitation_id=i.id
          where i.customer_id=new.id and i.expected_user_id=new.auth_user_id and i.claimed_at is null
            and i.revoked_at is null and i.expires_at>now() and d.state='provider_accepted'
            and nullif(u.encrypted_password,'') is not null
            and coalesce(nullif(current_setting('request.jwt.claims',true),'')::jsonb->'amr','[]')
              @> '[{"method":"password"}]'::jsonb))) then
      raise exception 'Pending customer invitation required' using errcode='42501';
    end if;
  end if;
  return new;
end
$$;
revoke all on function ops.enforce_customer_portal_binding() from public,anon,authenticated,service_role;
-- The trigger checks Auth and staff membership only for an actual new binding.
create trigger customer_portal_binding before update of auth_user_id,status on app.customers
  for each row execute function ops.enforce_customer_portal_binding();

create function public.customer_portal_activate(p_accept boolean default false) returns jsonb
language plpgsql security definer set search_path='' set jit=off as $$
declare
  actor uuid := ops.actor_id();
  invite record;
  account auth.users%rowtype;
begin
  if actor is null then raise exception 'Activation unavailable' using errcode='42501'; end if;
  select * into account from auth.users where id=actor and email_confirmed_at is not null and deleted_at is null;
  if not found or exists(select 1 from app.user_roles where user_id=actor) then
    return jsonb_build_object('state','unavailable');
  end if;
  select i.id,i.destination,i.expires_at,i.claimed_at,i.revoked_at,c.email,c.status,c.auth_user_id,d.state
  into invite from app.customer_invitations i join app.customers c on c.id=i.customer_id
    join ops.customer_invitation_dispatches d on d.invitation_id=i.id
    where i.expected_user_id=actor and account.raw_app_meta_data->>'phs_customer'=c.id::text
    order by i.created_at desc,i.id desc limit 1;
  if not found then return jsonb_build_object('state','unavailable'); end if;
  if invite.claimed_at is not null then
    return jsonb_build_object('state',case when invite.auth_user_id=actor and invite.status='active' then 'accepted' else 'unavailable' end);
  end if;
  if invite.revoked_at is not null or invite.state not in ('sending','provider_accepted') or invite.email is distinct from lower(account.email)
    or invite.destination is distinct from lower(account.email) or invite.status<>'provisional' then
    return jsonb_build_object('state','unavailable');
  end if;
  if invite.expires_at<=now() then return jsonb_build_object('state','expired'); end if;
  if invite.state='sending' then return jsonb_build_object('state','sending'); end if;
  if p_accept then
    perform public.claim_customer(invite.id);
    return jsonb_build_object('state','accepted');
  end if;
  return jsonb_build_object('state','pending');
end
$$;
revoke all on function public.customer_portal_activate(boolean) from public,anon,service_role;
grant execute on function public.customer_portal_activate(boolean) to authenticated;

commit;

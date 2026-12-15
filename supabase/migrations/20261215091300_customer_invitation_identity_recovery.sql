begin;
set local lock_timeout='5s';

alter table ops.customer_invitation_dispatches
  add column reused_identity uuid references auth.users(id),
  add column activation_proof_hash bytea,
  add column previous_password_hash bytea,
  add column mailbox_verified_at timestamptz,
  add column activation_session_cutoff timestamptz;
create index customer_invitation_reused_identity on ops.customer_invitation_dispatches(reused_identity)
  where reused_identity is not null;

create function ops.customer_identity_reusable(p_user uuid,p_customer uuid,p_email text) returns boolean
language sql stable set search_path='' as $$
  select exists(select 1 from auth.users u where u.id=p_user and lower(u.email)=p_email and u.deleted_at is null
    and u.is_anonymous is not true and not coalesce(u.raw_app_meta_data ? 'phs_staff_invite',false)
    and (u.raw_app_meta_data->>'phs_customer' is null or u.raw_app_meta_data->>'phs_customer'=p_customer::text))
  and not exists(select 1 from app.user_roles where user_id=p_user)
  and not exists(select 1 from app.profiles where user_id=p_user)
  and not exists(select 1 from ops.staff_accounts where user_id=p_user or email=p_email)
  and not exists(select 1 from app.customers where id<>p_customer and (auth_user_id=p_user or lower(email)=p_email))
  and not exists(select 1 from app.customer_invitations where expected_user_id=p_user and customer_id<>p_customer
    and revoked_at is null and (claimed_at is not null or expires_at>now()))
$$;
revoke all on function ops.customer_identity_reusable(uuid,uuid,text) from public,anon,authenticated,service_role;

create function public.customer_invitation_request(p_customer uuid,p_request uuid,p_case uuid default null,
  p_confirmed boolean default false,p_reuse boolean default false,p_replace boolean default false) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid:=ops.invitation_staff(p_customer); target app.customers%rowtype;
  prior ops.customer_invitation_dispatches%rowtype; existing uuid; needs_reuse boolean; result jsonb;
begin
  if p_request is null or p_confirmed is distinct from true then return '{"state":"confirmation_required"}'; end if;
  perform pg_advisory_xact_lock(hashtextextended('phs.invite:'||actor::text,0));
  select * into target from app.customers where id=p_customer for update;
  if target.auth_user_id is not null then return '{"state":"already_linked"}'; end if;
  if target.status is distinct from 'provisional' then return '{"state":"ineligible_status"}'; end if;
  if target.email is null or length(target.email)>254 or target.email<>lower(btrim(target.email))
    or target.email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then return '{"state":"invalid_email"}'; end if;
  if p_case is not null and not exists(select 1 from app.housing_cases h join app.screening_requests s on s.id=h.screening_id
    where h.id=p_case and s.customer_id=p_customer and h.status not in ('closed','completed') and ops.case_visible(h.id)) then
    return '{"state":"case_conflict"}';
  end if;
  select * into prior from ops.customer_invitation_dispatches where id=p_request;
  if found then
    if prior.customer_id<>p_customer or prior.actor_id<>actor or prior.case_id is distinct from p_case then
      return '{"state":"duplicate_request"}';
    end if;
    if exists(select 1 from app.customer_invitations where id=prior.invitation_id and expires_at<=now()) then
      return '{"state":"expired_invitation"}';
    end if;
    if prior.state='sending' and prior.created_at<=now()-interval '5 minutes' and prior.invitation_id is not null then
      return '{"state":"submission_unknown"}';
    end if;
    return jsonb_build_object('state',case when prior.state='failed' then 'previous_failure' else prior.state end);
  end if;
  if exists(select 1 from ops.customer_invitation_dispatches d where d.customer_id=p_customer and d.state='sending'
    and d.invitation_id is not null and d.created_at<=now()-interval '5 minutes') then return '{"state":"submission_unknown"}'; end if;
  if p_replace is distinct from true and exists(select 1 from app.customer_invitations i
    join ops.customer_invitation_dispatches d on d.invitation_id=i.id
    where i.customer_id=p_customer and i.claimed_at is null and i.revoked_at is null and i.expires_at>now()
    and d.state='provider_accepted') then return '{"state":"pending_invitation"}'; end if;

  perform pg_advisory_xact_lock(hashtextextended('phs.customer.invite.email:'||target.email,0));
  select u.id, u.raw_app_meta_data->>'phs_customer' is distinct from p_customer::text
    or exists(select 1 from ops.customer_invitation_dispatches d where d.customer_id=p_customer and d.reused_identity=u.id)
    into existing,needs_reuse from auth.users u where lower(u.email)=target.email and u.deleted_at is null limit 1;
  if existing is not null and not ops.customer_identity_reusable(existing,p_customer,target.email) then
    return '{"state":"identity_conflict"}';
  end if;
  if needs_reuse and p_reuse is distinct from true then return '{"state":"identity_review"}'; end if;
  result:=public.customer_invitation_manage(p_customer,'reserve',p_request,p_case,p_confirmed);
  if result->>'state'='reserved' and needs_reuse then
    update ops.customer_invitation_dispatches set reused_identity=existing where id=p_request;
    insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome)
      values(actor,'staff','customer.invite_existing_identity','customer',p_customer,p_request,'success');
  end if;
  return result;
end
$$;
revoke all on function public.customer_invitation_request(uuid,uuid,uuid,boolean,boolean,boolean) from public,anon,authenticated,service_role;
grant execute on function public.customer_invitation_request(uuid,uuid,uuid,boolean,boolean,boolean) to authenticated;

create function public.customer_invitation_existing_target(p_request uuid,p_actor uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare job ops.customer_invitation_dispatches%rowtype;
begin
  job:=ops.check_invitation_dispatch(p_request,p_actor);
  if job.reused_identity is null then return null; end if;
  if not ops.customer_identity_reusable(job.reused_identity,job.customer_id,job.destination) then
    raise exception 'Account requires operator review' using errcode='42501';
  end if;
  return jsonb_build_object('user',job.reused_identity,'customer',job.customer_id);
end
$$;
revoke all on function public.customer_invitation_existing_target(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.customer_invitation_existing_target(uuid,uuid) to service_role;

create function ops.check_reused_customer_preparation() returns trigger
language plpgsql set search_path='' as $$
declare expected uuid;
begin
  select expected_user_id into expected from app.customer_invitations where id=new.invitation_id;
  if (new.reused_identity is not null and new.reused_identity is distinct from expected)
    or (new.reused_identity is null and exists(select 1 from ops.customer_invitation_dispatches
      where customer_id=new.customer_id and reused_identity=expected)) then
    raise exception 'Explicit account association required' using errcode='42501';
  end if;
  return new;
end
$$;
revoke all on function ops.check_reused_customer_preparation() from public,anon,authenticated,service_role;
create trigger customer_invitation_reused_preparation before update of invitation_id on ops.customer_invitation_dispatches
for each row when (new.invitation_id is not null) execute function ops.check_reused_customer_preparation();

alter function public.customer_invitation_manage(uuid,text,uuid,uuid,boolean) set schema ops;
revoke all on function ops.customer_invitation_manage(uuid,text,uuid,uuid,boolean) from authenticated;
create function public.customer_invitation_manage(p_customer uuid,p_action text default 'status',p_request uuid default null,
  p_case uuid default null,p_confirmed boolean default false) returns jsonb
language plpgsql security definer set search_path='' set jit=off as $$
declare result jsonb;
begin
  if p_action='reserve' then
    perform ops.invitation_staff(p_customer);
    if exists(select 1 from ops.customer_invitation_dispatches where customer_id=p_customer
      and state='sending' and invitation_id is not null and created_at<=now()-interval '5 minutes') then
      return '{"state":"submission_unknown"}';
    end if;
  end if;
  result:=ops.customer_invitation_manage(p_customer,p_action,p_request,p_case,p_confirmed);
  if p_action='status' and exists(select 1 from ops.customer_invitation_dispatches where customer_id=p_customer
    and state='sending' and invitation_id is not null and created_at<=now()-interval '5 minutes') then
    return result||'{"state":"submission_unknown"}'::jsonb;
  end if;
  return result;
end
$$;
revoke all on function public.customer_invitation_manage(uuid,text,uuid,uuid,boolean) from public,anon,authenticated,service_role;
grant execute on function public.customer_invitation_manage(uuid,text,uuid,uuid,boolean) to authenticated;

alter function public.claim_customer(uuid) set schema ops;
revoke all on function ops.claim_customer(uuid) from authenticated;
create function public.claim_customer(p_invitation uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if exists(select 1 from app.customer_invitations i join ops.customer_invitation_dispatches d
    on d.customer_id=i.customer_id and d.reused_identity=i.expected_user_id where i.id=p_invitation) then
    raise exception 'Use the secure activation route' using errcode='P0002';
  end if;
  return ops.claim_customer(p_invitation);
end
$$;
revoke all on function public.claim_customer(uuid) from public,anon,authenticated,service_role;
grant execute on function public.claim_customer(uuid) to authenticated;

alter function public.customer_portal_activate(boolean) set schema ops;
revoke all on function ops.customer_portal_activate(boolean) from authenticated;
create function public.customer_portal_activate(p_accept boolean,p_proof text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid:=ops.actor_id(); job ops.customer_invitation_dispatches%rowtype; result jsonb;
  claims jsonb:=nullif(current_setting('request.jwt.claims',true),'')::jsonb;
  started timestamptz; password_hash bytea; proof text;
begin
  select d.* into job from ops.customer_invitation_dispatches d join app.customer_invitations i on i.id=d.invitation_id
    where i.expected_user_id=actor order by i.created_at desc,i.id desc limit 1;
  if job.reused_identity is null or job.activation_session_cutoff is not null then
    return ops.customer_portal_activate(p_accept);
  end if;
  perform 1 from app.customers where id=job.customer_id for update;
  select * into job from ops.customer_invitation_dispatches where id=job.id for update;
  result:=ops.customer_portal_activate(false);
  if result->>'state'<>'pending' then return result; end if;
  if job.state<>'provider_accepted' or not exists(select 1 from app.customer_invitations
    where id=job.invitation_id and revoked_at is null and claimed_at is null and expires_at>now()) then
    return '{"state":"unavailable"}';
  end if;
  if not ops.customer_identity_reusable(actor,job.customer_id,job.destination) then return '{"state":"unavailable"}'; end if;
  select created_at into started from auth.sessions where user_id=actor and id::text=claims->>'session_id';
  if started is null or started<job.created_at then return '{"state":"verify_email"}'; end if;
  select pg_catalog.sha256(pg_catalog.convert_to(coalesce(encrypted_password,''),'UTF8')) into password_hash from auth.users where id=actor;
  if p_accept is not true then
    if coalesce(claims->'amr','[]') @> '[{"method":"otp"}]' or coalesce(claims->'amr','[]') @> '[{"method":"magiclink"}]'
      or coalesce(claims->'amr','[]') @> '[{"method":"invite"}]' then
      proof:=gen_random_uuid()::text;
      update ops.customer_invitation_dispatches set activation_proof_hash=pg_catalog.sha256(pg_catalog.convert_to(proof,'UTF8')),
        previous_password_hash=coalesce(previous_password_hash,password_hash),mailbox_verified_at=clock_timestamp() where id=job.id;
      return jsonb_build_object('state','pending','proof',proof);
    end if;
    return '{"state":"verify_email"}';
  end if;
  if not coalesce(length(p_proof)=36 and job.activation_proof_hash=pg_catalog.sha256(pg_catalog.convert_to(p_proof,'UTF8'))
    and job.previous_password_hash<>password_hash and started>job.mailbox_verified_at
    and coalesce(claims->'amr','[]') @> '[{"method":"password"}]',false) then return '{"state":"verify_email"}'; end if;
  perform ops.claim_customer(job.invitation_id);
  update ops.customer_invitation_dispatches set activation_session_cutoff=job.mailbox_verified_at,
    activation_proof_hash=null,previous_password_hash=null where id=job.id;
  return '{"state":"accepted"}';
end
$$;
revoke all on function public.customer_portal_activate(boolean,text) from public,anon,authenticated,service_role;
grant execute on function public.customer_portal_activate(boolean,text) to authenticated;
create function public.customer_portal_activate(p_accept boolean default false) returns jsonb
language sql set search_path='' as $$ select public.customer_portal_activate(p_accept,null) $$;
revoke all on function public.customer_portal_activate(boolean) from public,anon,authenticated,service_role;
grant execute on function public.customer_portal_activate(boolean) to authenticated;

-- After an existing identity is linked, sessions from before its mailbox proof retain no portal access.
create or replace function ops.actor_id() returns uuid language sql stable security definer set search_path='' as $$
  with claims as (select nullif(current_setting('request.jwt.claims',true),'')::jsonb as jwt),
  actor as (select (jwt->>'sub')::uuid as id,jwt->>'session_id' as session_id from claims)
  select a.id from actor a where not exists(select 1 from ops.customer_invitation_dispatches d
    where d.reused_identity=a.id and d.activation_session_cutoff is not null and not exists(
      select 1 from auth.sessions s where s.user_id=a.id and s.id::text=a.session_id and s.created_at>d.activation_session_cutoff))
$$;

commit;

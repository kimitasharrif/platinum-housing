begin;
set local lock_timeout='5s';

alter table ops.staff_accounts add column reused_identity boolean not null default false;
alter table ops.staff_invitations add column pre_activation_password bytea,
  add column activation_proof_hash bytea;

create function ops.staff_identity_reusable(p_user uuid,p_email text,p_staff uuid default null) returns boolean
language sql stable security definer set search_path='' as $$
  select exists(select 1 from auth.users u where u.id=p_user and lower(u.email)=p_email
    and u.deleted_at is null and u.is_anonymous is not true
    and not coalesce(u.raw_app_meta_data ? 'phs_customer',false)
    and (u.raw_app_meta_data->>'phs_staff_invite' is null or u.raw_app_meta_data->>'phs_staff_invite'=p_staff::text))
  and not exists(select 1 from app.customers c where c.auth_user_id=p_user or lower(c.email)=p_email)
  and not exists(select 1 from app.user_roles r where r.user_id=p_user)
  and not exists(select 1 from app.profiles p where p.user_id=p_user)
  and not exists(select 1 from ops.staff_accounts s where (s.user_id=p_user or s.email=p_email) and s.id is distinct from p_staff)
$$;
revoke all on function ops.staff_identity_reusable(uuid,text,uuid) from public,anon,authenticated,service_role;

-- Leave the established reservation RPC and all new-identity and resend behavior intact.
create function public.staff_invitation_reserve_existing(p_request uuid,p_profile jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid:=ops.staff_management_actor(); existing uuid; e text;
  job ops.staff_invitations%rowtype;
begin
  if p_request is null or p_profile is null or jsonb_typeof(p_profile)<>'object' or octet_length(p_profile::text)>1200
    or p_profile-array['email','name','role','phone','title','department']<>'{}'
    or not exists(select 1 from app.roles where code=p_profile->>'role' and code<>'super_admin') then
    raise exception 'Valid staff profile and role required' using errcode='22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('phs.staff:'||actor::text,0));
  select * into job from ops.staff_invitations where id=p_request;
  if found then
    if job.actor_id<>actor or job.staff_id<>p_request then raise exception 'Invitation conflict' using errcode='23505'; end if;
    return jsonb_build_object('state',job.state);
  end if;
  if (select count(*) from ops.staff_invitations where actor_id=actor and created_at>now()-interval '1 hour')>=20 then
    raise exception 'Invitation limit reached' using errcode='P0001';
  end if;
  e:=lower(btrim(p_profile->>'email'));
  perform pg_advisory_xact_lock(hashtextextended('phs.staff.email:'||e,0));
  select id into existing from auth.users where lower(email)=e and deleted_at is null for update;
  if existing is null then return public.staff_invitation_reserve(p_request,null,p_profile); end if;
  if not ops.staff_identity_reusable(existing,e) then
    raise exception 'Email is unavailable for automatic staff provisioning' using errcode='23505';
  end if;
  insert into ops.staff_accounts(id,user_id,email,name,phone,title,department,proposed_role,reused_identity)
    values(p_request,existing,e,btrim(p_profile->>'name'),nullif(btrim(p_profile->>'phone'),''),
      nullif(btrim(p_profile->>'title'),''),nullif(btrim(p_profile->>'department'),''),p_profile->>'role',true);
  insert into ops.staff_invitations(id,staff_id,actor_id,state) values(p_request,p_request,actor,'sending');
  perform ops.staff_event(actor,p_request,'staff.invite_requested',p_request);
  perform ops.staff_event(actor,p_request,'staff.invite_existing_identity',p_request);
  return jsonb_build_object('state','reserved','actor',actor);
end
$$;
revoke all on function public.staff_invitation_reserve_existing(uuid,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.staff_invitation_reserve_existing(uuid,jsonb) to authenticated;

create function public.staff_invitation_existing_target(p_request uuid,p_actor uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a ops.staff_accounts%rowtype;
begin
  select s.* into a from ops.staff_accounts s join ops.staff_invitations i on i.staff_id=s.id
    where i.id=p_request and i.actor_id=p_actor and s.reused_identity and s.status='pending'
    and i.state='sending' and i.created_at>now()-interval '5 minutes' for update of s;
  if not found then return null; end if;
  if not exists(select 1 from app.user_roles where user_id=p_actor and role_code='super_admin')
    or not ops.staff_eligible(p_actor,'staff.manage') or not ops.staff_identity_reusable(a.user_id,a.email,a.id) then
    raise exception 'Account unavailable for staff provisioning' using errcode='42501';
  end if;
  return jsonb_build_object('user',a.user_id,'staff',a.id,'email',a.email,'name',a.name,
    'roleLabel',(select label from app.roles where code=a.proposed_role));
end
$$;
revoke all on function public.staff_invitation_existing_target(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.staff_invitation_existing_target(uuid,uuid) to service_role;

-- Keep the existing activation transaction as the only path that can grant staff roles.
alter function public.staff_activate(boolean) set schema ops;
revoke all on function ops.staff_activate(boolean) from authenticated;
create function public.staff_activate(p_accept boolean,p_proof text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid:=ops.actor_id(); a ops.staff_accounts%rowtype; job ops.staff_invitations%rowtype;
  result jsonb; fingerprint bytea; proof text; ready boolean;
begin
  -- Match the existing acceptance lock order before locking the managed account.
  if coalesce(p_accept,false) then lock table app.user_roles in share row exclusive mode; end if;
  select * into a from ops.staff_accounts where user_id=actor for update;
  if not found or not a.reused_identity or a.status<>'pending' then return ops.staff_activate(p_accept); end if;
  if not ops.staff_identity_reusable(actor,a.email,a.id) then return jsonb_build_object('state','unavailable'); end if;
  select * into job from ops.staff_invitations where staff_id=a.id and state='provider_accepted' for update;
  if not found or job.expires_at<=now() then return ops.staff_activate(p_accept); end if;
  select pg_catalog.sha256(pg_catalog.convert_to(coalesce(u.encrypted_password,''),'UTF8')) into fingerprint
    from auth.users u where u.id=actor;
  ready:=coalesce(length(p_proof)=36 and job.activation_proof_hash=pg_catalog.sha256(pg_catalog.convert_to(p_proof,'UTF8'))
    and job.pre_activation_password<>fingerprint,false);
  if coalesce(p_accept,false) and not ready then
    return jsonb_build_object('state','unavailable');
  end if;
  result:=ops.staff_activate(p_accept);
  if result->>'state'='password' then
    -- A password-only session can never obtain the continuation proof.
    proof:=gen_random_uuid()::text;
    update ops.staff_invitations set pre_activation_password=coalesce(job.pre_activation_password,fingerprint),
      activation_proof_hash=pg_catalog.sha256(pg_catalog.convert_to(proof,'UTF8')) where id=job.id;
    return result||jsonb_build_object('proof',proof);
  elsif result->>'state'='mfa_required' and not ready then
    return jsonb_build_object('state','unavailable');
  elsif result->>'state'='active' then
    update ops.staff_invitations set pre_activation_password=null,activation_proof_hash=null where id=job.id;
  end if;
  return result;
end
$$;
revoke all on function public.staff_activate(boolean,text) from public,anon,authenticated,service_role;
grant execute on function public.staff_activate(boolean,text) to authenticated;
create function public.staff_activate(p_accept boolean default false) returns jsonb
language sql set search_path='' as $$ select public.staff_activate(p_accept,null) $$;
revoke all on function public.staff_activate(boolean) from public,anon,authenticated,service_role;
grant execute on function public.staff_activate(boolean) to authenticated;

create function public.account_workspace() returns text
language plpgsql stable security definer set search_path='' as $$
declare actor uuid:=ops.actor_id(); a ops.staff_accounts%rowtype; invite ops.staff_invitations%rowtype;
begin
  if actor is null then return 'sign_in'; end if;
  select * into a from ops.staff_accounts where user_id=actor;
  if a.status='suspended' then return 'staff_suspended'; end if;
  if a.status='revoked' then return 'staff_revoked'; end if;
  if a.status='active' or exists(select 1 from app.user_roles where user_id=actor) then return 'staff'; end if;
  if a.status='pending' then
    select * into invite from ops.staff_invitations where staff_id=a.id order by created_at desc,id desc limit 1;
    if invite.expires_at<=now() then return 'staff_expired'; end if;
    if invite.state='failed' then return 'staff_invite_failed'; end if;
    if invite.state is distinct from 'provider_accepted' then return 'staff_pending'; end if;
    if invite.email_verified_at is null then return 'staff_verify_email'; end if;
    return 'staff_continue';
  end if;
  if exists(select 1 from app.customers where auth_user_id=actor and status='active') then return 'customer'; end if;
  return 'unassigned';
end
$$;
revoke all on function public.account_workspace() from public,anon,authenticated,service_role;
grant execute on function public.account_workspace() to authenticated;

create function public.staff_account_readiness(p_staff uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare info record;
begin
  perform ops.staff_management_actor();
  select * into info from ops.staff_directory_v where id=p_staff;
  if not found then return null; end if;
  return jsonb_build_object('authCreated',info.auth_id is not null,
    'emailVerified',exists(select 1 from auth.users where id=info.auth_id and email_confirmed_at is not null),
    'roleAssigned',exists(select 1 from app.user_roles where user_id=info.auth_id),
    'staffProfile',exists(select 1 from ops.staff_accounts where id=p_staff)
      or exists(select 1 from app.profiles where user_id=info.auth_id),
    'invitationSubmitted',exists(select 1 from ops.staff_invitations where staff_id=p_staff and state in ('provider_accepted','accepted')),
    'activationComplete',info.status in ('active','suspended') and (info.activated_at is not null or info.proposed_role is null),
    'mfaEnrolled',info.mfa,'active',info.status='active');
end
$$;
revoke all on function public.staff_account_readiness(uuid) from public,anon,authenticated,service_role;
grant execute on function public.staff_account_readiness(uuid) to authenticated;

commit;

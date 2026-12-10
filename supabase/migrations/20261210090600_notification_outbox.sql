begin;
set local lock_timeout='5s';

create table ops.email_delivery_configuration (
  singleton boolean primary key default true check (singleton),
  enabled boolean not null default false
);
insert into ops.email_delivery_configuration default values;
create table app.email_preferences (
  profile_id uuid primary key references app.profiles(user_id),
  enabled boolean not null default false,
  updated_at timestamptz not null default now()
);
create table ops.email_outbox (
  id uuid primary key default gen_random_uuid(),
  event_key text not null unique,
  recipient_id uuid not null references auth.users(id),
  kind text not null check (kind in ('screening_received','screening_reviewed','housing_opportunity','quote_published',
    'invoice_issued','invoice_paid','application_available','application_information_requested','application_status_updated','application_landlord_decision')),
  state text not null default 'queued' check (state in ('queued','sending','sent','failed')),
  attempt integer not null default 0 check (attempt between 0 and 5),
  next_attempt_at timestamptz not null default now(),
  lease_token uuid,
  provider_id text check (provider_id ~ '^[A-Za-z0-9._-]{1,100}$'),
  created_at timestamptz not null default now(),
  delivered_at timestamptz,
  check ((state='sending')=(lease_token is not null)),
  check ((state='sent')=(delivered_at is not null and provider_id is not null))
);
create index email_outbox_claim_idx on ops.email_outbox(next_attempt_at,id) where state in ('queued','sending');

do $$
declare relation regclass;
begin
  foreach relation in array array['ops.email_delivery_configuration','app.email_preferences','ops.email_outbox']::regclass[] loop
    execute format('alter table %s enable row level security',relation);
    execute format('alter table %s force row level security',relation);
    execute format('revoke all on %s from public,anon,authenticated,service_role',relation);
  end loop;
end $$;

create function public.notification_email_preference(p_enabled boolean default null) returns boolean
language plpgsql security definer set search_path='' as $$
declare actor uuid := ops.actor_id();
begin
  if actor is null or not exists(select 1 from app.customers where auth_user_id=actor and status='active')
    or not exists(select 1 from auth.users where id=actor and email_confirmed_at is not null and deleted_at is null) then
    raise exception 'Verified customer account required' using errcode='42501';
  end if;
  if p_enabled is not null then
    insert into app.email_preferences(profile_id,enabled) values(actor,p_enabled)
      on conflict(profile_id) do update set enabled=excluded.enabled,updated_at=now();
  end if;
  return coalesce((select enabled from app.email_preferences where profile_id=actor),false);
end
$$;
revoke all on function public.notification_email_preference(boolean) from public,anon,service_role;
grant execute on function public.notification_email_preference(boolean) to authenticated;

create function ops.enqueue_email(p_event text,p_recipient uuid,p_kind text) returns void
language sql set search_path='' as $$
  insert into ops.email_outbox(event_key,recipient_id,kind)
    select p_event,p_recipient,p_kind where p_recipient is not null
      and (select enabled from ops.email_delivery_configuration)
      and exists(select 1 from app.email_preferences where profile_id=p_recipient and enabled)
    on conflict(event_key) do nothing
$$;
revoke all on function ops.enqueue_email(text,uuid,text) from public,anon,authenticated,service_role;

create function ops.capture_email_event() returns trigger
language plpgsql security definer set search_path='' as $$
declare target uuid;
begin
  if not (select enabled from ops.email_delivery_configuration) then return new; end if;
  if tg_table_name='notifications' then
    if new.kind in ('screening_received','quote_published','invoice_issued','invoice_paid','application_available',
      'application_information_requested','application_status_updated','application_landlord_decision') then
      perform ops.enqueue_email('notification:' || new.id::text,new.recipient_id,new.kind);
    end if;
  elsif tg_table_name='screening_reviews' then
    if new.outcome<>'note' then
      select c.auth_user_id into target from app.screening_requests s join app.customers c on c.id=s.customer_id
        where s.id=new.screening_id and c.status='active';
      perform ops.enqueue_email('screening_review:' || new.id::text,target,'screening_reviewed');
    end if;
  elsif tg_table_name='housing_matches' then
    if old.state is distinct from new.state and new.state='presented' then
      select c.auth_user_id into target from app.housing_cases h join app.screening_requests s on s.id=h.screening_id
        join app.customers c on c.id=s.customer_id where h.id=new.case_id and c.status='active';
      perform ops.enqueue_email('match:' || new.id::text,target,'housing_opportunity');
    end if;
  end if;
  return new;
end
$$;
revoke all on function ops.capture_email_event() from public,anon,authenticated,service_role;
create trigger capture_notification_email after insert on app.notifications for each row execute function ops.capture_email_event();
create trigger capture_screening_review_email after insert on app.screening_reviews for each row execute function ops.capture_email_event();
create trigger capture_housing_opportunity_email after update of state on app.housing_matches for each row execute function ops.capture_email_event();

create function public.notification_email_claim(p_limit integer default 10) returns jsonb
language plpgsql security definer set search_path='' as $$
declare result jsonb;
begin
  if p_limit is null or p_limit not between 1 and 20 then raise exception 'Invalid batch size' using errcode='22023'; end if;
  if not (select enabled from ops.email_delivery_configuration) then return '[]'; end if;
  update ops.email_outbox set state='failed',lease_token=null
    where state in ('queued','sending') and next_attempt_at<=now() and (attempt>=5 or created_at<=now()-interval '23 hours');
  with eligible as (
    select q.id,u.email from ops.email_outbox q join auth.users u on u.id=q.recipient_id
    join app.email_preferences p on p.profile_id=u.id
    where q.state in ('queued','sending') and q.next_attempt_at<=now() and q.attempt<5
      and q.created_at>now()-interval '23 hours' and p.enabled and u.email_confirmed_at is not null
      and u.deleted_at is null and u.email is not null
    order by q.next_attempt_at,q.id limit p_limit for update of q skip locked
  ), claimed as (
    update ops.email_outbox q set state='sending',attempt=q.attempt+1,lease_token=gen_random_uuid(),next_attempt_at=now()+interval '5 minutes'
    from eligible e where q.id=e.id returning q.id,q.kind,q.lease_token,e.email
  ) select coalesce(jsonb_agg(to_jsonb(c)),'[]') into result from claimed c;
  return result;
end
$$;
revoke all on function public.notification_email_claim(integer) from public,anon,authenticated;
grant execute on function public.notification_email_claim(integer) to service_role;

create function public.notification_email_finish(p_id uuid,p_lease uuid,p_state text,p_provider_id text default null) returns boolean
language plpgsql security definer set search_path='' as $$
begin
  if p_state is null or p_state not in ('sent','retry','failed') or
    (p_state='sent' and not coalesce(p_provider_id ~ '^[A-Za-z0-9._-]{1,100}$',false)) then
    raise exception 'Invalid delivery outcome' using errcode='22023';
  end if;
  update ops.email_outbox set state=case when p_state='retry' then case when attempt<5 then 'queued' else 'failed' end else p_state end,
    lease_token=null,provider_id=case when p_state='sent' then p_provider_id end,
    delivered_at=case when p_state='sent' then now() end,
    next_attempt_at=now()+make_interval(secs=>60*(2^attempt))
    where id=p_id and state='sending' and lease_token=p_lease;
  return found;
end
$$;
revoke all on function public.notification_email_finish(uuid,uuid,text,text) from public,anon,authenticated;
grant execute on function public.notification_email_finish(uuid,uuid,text,text) to service_role;

create table app.case_messages (
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references app.housing_cases(id),
  sender_id uuid not null references app.profiles(user_id),
  sender_kind text not null check (sender_kind in ('staff','customer')),
  body text not null check (char_length(btrim(body)) between 1 and 1000),
  created_at timestamptz not null default now()
);
create index case_messages_timeline_idx on app.case_messages(case_id,created_at desc,id);
alter table app.case_messages enable row level security;
alter table app.case_messages force row level security;
revoke all on app.case_messages from public,anon,authenticated,service_role;
grant select,insert on app.case_messages to phs_application;
grant create on schema public,ops to phs_application;
create policy case_message_read on app.case_messages for select to phs_application using (true);
create policy case_message_write on app.case_messages for insert to phs_application with check (sender_id=ops.actor_id());

create function ops.case_message_scope(p_staff boolean,p_case uuid) returns boolean
language sql stable set search_path='' as $$
  select case when p_staff then ops.case_visible(p_case)
    else ops.application_verified_email(ops.actor_id()) is not null and exists(select 1 from app.housing_cases h join app.screening_requests s on s.id=h.screening_id
      join app.customers c on c.id=s.customer_id where h.id=p_case and c.auth_user_id=ops.actor_id() and c.status='active') end
$$;
revoke all on function ops.case_message_scope(boolean,uuid) from public,anon,authenticated,service_role;
grant execute on function ops.case_message_scope(boolean,uuid) to phs_application;

create function public.case_messages_read(p_staff boolean,p_case uuid) returns jsonb
language plpgsql stable security definer set search_path='' set jit=off as $$
declare result jsonb;
begin
  if p_staff is null or not coalesce(ops.case_message_scope(p_staff,p_case),false) then
    raise exception 'Message access required' using errcode='42501';
  end if;
  if not exists(select 1 from ops.application_policies where active and case_messages) then
    return jsonb_build_object('available',false);
  end if;
  select coalesce(jsonb_agg(to_jsonb(t) order by t.created_at,t.id),'[]') into result from (
    select id,sender_kind,body,created_at from app.case_messages where case_id=p_case order by created_at desc,id desc limit 50) t;
  return jsonb_build_object('available',true,'messages',result);
end
$$;
alter function public.case_messages_read(boolean,uuid) owner to phs_application;
revoke all on function public.case_messages_read(boolean,uuid) from public,anon,service_role;
grant execute on function public.case_messages_read(boolean,uuid) to authenticated;

create function public.case_messages_send(p_staff boolean,p_case uuid,p_message_id uuid,p_template text) returns boolean
language plpgsql security definer set search_path='' as $$
declare actor uuid := ops.actor_id(); message_text text;
begin
  if p_staff is null or not coalesce(ops.case_message_scope(p_staff,p_case),false) then
    raise exception 'Message access required' using errcode='42501';
  end if;
  if not exists(select 1 from ops.application_policies where active and case_messages) then
    raise exception 'Case messaging is unavailable' using errcode='22023';
  end if;
  message_text := case
    when p_staff and p_template='received' then 'The housing team has received your message and will review it.'
    when p_staff and p_template='clarify' then 'Please contact the housing team so we can clarify an item on your case.'
    when p_staff and p_template='check_portal' then 'Please review the current steps and notices in your portal.'
    when not p_staff and p_template='case_update' then 'I would like an update on my housing case.'
    when not p_staff and p_template='verification_help' then 'I would like help with the verification requirements.'
    when not p_staff and p_template='next_steps' then 'I have a question about the next steps for my case.' end;
  if p_message_id is null or message_text is null then
    raise exception 'Invalid message' using errcode='22023';
  end if;
  insert into app.case_messages(id,case_id,sender_id,sender_kind,body)
    values(p_message_id,p_case,actor,case when p_staff then 'staff' else 'customer' end,message_text)
    on conflict(id) do nothing;
  if not found and not exists(select 1 from app.case_messages m where m.id=p_message_id and m.case_id=p_case
    and m.sender_id=actor and m.body=message_text) then
    raise exception 'IDEMPOTENCY_CONFLICT' using errcode='23505';
  end if;
  return true;
end
$$;
alter function public.case_messages_send(boolean,uuid,uuid,text) owner to phs_application;
revoke all on function public.case_messages_send(boolean,uuid,uuid,text) from public,anon,service_role;
grant execute on function public.case_messages_send(boolean,uuid,uuid,text) to authenticated;
revoke create on schema public,ops from phs_application;

commit;

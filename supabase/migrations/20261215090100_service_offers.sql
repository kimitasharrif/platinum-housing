begin;
set local lock_timeout='5s';

-- Owner/operator configuration. Leave disabled until service terms and deposit policy are approved.
create table ops.service_offer_policy (
  singleton boolean primary key default true check (singleton),
  enabled boolean not null default false,
  terms_version text references ops.billing_policy_versions(terms_version),
  validity_hours integer not null default 72 check (validity_hours between 1 and 720),
  deposit_kind text not null default 'none' check (deposit_kind in ('none','fixed','percentage')),
  deposit_value integer not null default 0,
  check (not enabled or terms_version is not null),
  check ((deposit_kind='none' and deposit_value=0)
    or (deposit_kind='fixed' and deposit_value between 1 and 1000000000)
    or (deposit_kind='percentage' and deposit_value between 1 and 9999))
);
insert into ops.service_offer_policy default values;

create table ops.service_offers (
  quote_id uuid primary key references app.quotes(id),
  approval_request uuid not null unique,
  customer_id uuid not null references app.customers(id),
  approved_by uuid not null references app.profiles(user_id),
  approved_at timestamptz not null default transaction_timestamp(),
  token_hash bytea not null unique check (octet_length(token_hash)=32),
  deposit_cents bigint not null check (deposit_cents>=0)
);

create table ops.service_offer_events (
  quote_id uuid not null references ops.service_offers(quote_id),
  state text not null check (state in ('approved','accepted','withdrawn','expired')),
  actor_id uuid references app.profiles(user_id),
  occurred_at timestamptz not null default transaction_timestamp(),
  primary key (quote_id,state)
);

-- A durable handoff for a future invitation worker. Publishing already uses the business outbox
-- for linked, opted-in customers when that provider is enabled.
create table ops.service_offer_invitation_jobs (
  quote_id uuid primary key references ops.service_offers(quote_id),
  state text not null default 'review_required' check (state in ('review_required','cancelled')),
  created_at timestamptz not null default transaction_timestamp()
);

alter table ops.service_offer_policy enable row level security;
alter table ops.service_offer_policy force row level security;
alter table ops.service_offers enable row level security;
alter table ops.service_offers force row level security;
alter table ops.service_offer_events enable row level security;
alter table ops.service_offer_events force row level security;
alter table ops.service_offer_invitation_jobs enable row level security;
alter table ops.service_offer_invitation_jobs force row level security;
revoke all on ops.service_offer_policy,ops.service_offers,ops.service_offer_events,ops.service_offer_invitation_jobs
  from public,anon,authenticated,service_role;

-- Background workers have no customer JWT. Bind current opportunity checks to
-- the persisted offer customer without changing the customer-facing policy.
create function ops.service_opportunity_current(p_quote uuid) returns boolean
language sql stable set search_path='' as $$
  select exists (
    select 1 from ops.service_offers o join app.quotes q on q.id=o.quote_id
    join app.housing_cases h on h.id=q.case_id
    join app.screening_requests s on s.id=h.screening_id and s.customer_id=o.customer_id
    join app.customers c on c.id=s.customer_id
    join app.housing_matches m on m.id=q.match_id and m.case_id=h.id
    join app.properties p on p.id=m.property_id join app.landlords l on l.id=p.landlord_id
    where q.id=p_quote and c.status='active' and h.status not in ('completed','closed')
      and m.state in ('verified','presented') and m.verified_at>=p.verified_at
      and p.state='verified' and p.valid_until>now() and l.state='active' and p.verified_at>=l.verified_at
  )
$$;
revoke all on function ops.service_opportunity_current(uuid) from public,anon,authenticated,service_role;

create function ops.capture_service_offer_transition() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if new.status<>old.status and new.status in ('accepted','superseded')
    and exists(select 1 from ops.service_offers o where o.quote_id=new.id) then
    insert into ops.service_offer_events(quote_id,state,actor_id)
    values(new.id,case when new.status='accepted' then 'accepted' when new.expires_at<=now() then 'expired' else 'withdrawn' end,
      ops.actor_id());
    update ops.service_offer_invitation_jobs set state='cancelled' where quote_id=new.id;
  end if;
  return new;
end
$$;
revoke all on function ops.capture_service_offer_transition() from public,anon,authenticated,service_role;
create trigger service_offer_transition after update of status on app.quotes
for each row execute function ops.capture_service_offer_transition();

create function public.approve_service_offer(p_quote uuid,p_version integer,p_request uuid,p_token_hash text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  v_actor uuid := ops.actor_id();
  v_case uuid;
  v_customer app.customers%rowtype;
  v_quote app.quotes%rowtype;
  v_policy ops.service_offer_policy%rowtype;
  v_offer ops.service_offers%rowtype;
  v_hash bytea;
  v_deposit bigint;
begin
  perform ops.require_staff('quotes.manage');
  if p_request is null or p_version is null or not coalesce(p_token_hash ~ '^[0-9a-f]{64}$',false) then
    raise exception 'Invalid offer request' using errcode='22023';
  end if;
  v_hash := decode(p_token_hash,'hex');
  select q.case_id into v_case from app.quotes q where q.id=p_quote;
  if v_case is null or not ops.case_visible(v_case) then
    raise exception 'Quotation unavailable' using errcode='P0002';
  end if;
  -- Keep the existing quote publication and acceptance lock order.
  select c.* into strict v_customer
  from app.housing_cases h join app.screening_requests s on s.id=h.screening_id
  join app.customers c on c.id=s.customer_id where h.id=v_case for share of c for update of h;
  select * into strict v_quote from app.quotes where id=p_quote for update;
  if not ops.case_visible(v_case) then raise exception 'Quotation unavailable' using errcode='P0002'; end if;
  select * into v_offer from ops.service_offers where quote_id=p_quote;
  if found then
    if v_offer.approval_request=p_request and v_offer.approved_by=v_actor and v_offer.token_hash=v_hash
      and v_quote.status='published' and v_quote.expires_at>now() then
      return jsonb_build_object('id',p_quote);
    end if;
    raise exception 'Approval already exists' using errcode='23505';
  end if;
  select * into strict v_policy from ops.service_offer_policy where singleton for share;
  if not v_policy.enabled or v_customer.status not in ('active','provisional') or v_quote.status<>'draft' then
    raise exception 'Approval is unavailable' using errcode='23514';
  end if;
  perform public.billing_command('quote.publish',p_quote,jsonb_build_object('expectedVersion',p_version),p_request);
  select * into strict v_quote from app.quotes where id=p_quote;
  if v_quote.status<>'published' or v_quote.terms_version is distinct from v_policy.terms_version then
    raise exception 'Approved terms version required' using errcode='23514';
  end if;
  v_deposit := case v_policy.deposit_kind
    when 'fixed' then v_policy.deposit_value
    when 'percentage' then (v_quote.total_cents*v_policy.deposit_value+9999)/10000
    else 0 end;
  if v_deposit>=v_quote.total_cents then
    raise exception 'Deposit must be below the total service fee' using errcode='23514';
  end if;
  update app.quotes set expires_at=published_at+make_interval(hours=>v_policy.validity_hours) where id=p_quote;
  insert into ops.service_offers values(p_quote,p_request,v_customer.id,v_actor,now(),v_hash,v_deposit);
  insert into ops.service_offer_events(quote_id,state,actor_id) values(p_quote,'approved',v_actor);
  if v_customer.status='provisional' and v_customer.auth_user_id is null and v_customer.email is not null then
    insert into ops.service_offer_invitation_jobs(quote_id) values(p_quote);
  end if;
  return jsonb_build_object('id',p_quote);
end
$$;
revoke all on function public.approve_service_offer(uuid,integer,uuid,text) from public,anon,authenticated,service_role;
grant execute on function public.approve_service_offer(uuid,integer,uuid,text) to authenticated;

create function public.resolve_service_offer(p_token_hash text) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare v_id uuid; v_expired boolean;
begin
  if not coalesce(p_token_hash ~ '^[0-9a-f]{64}$',false) then return null; end if;
  select o.quote_id,q.expires_at<=now() into v_id,v_expired
  from ops.service_offers o join app.quotes q on q.id=o.quote_id
  join app.customers c on c.id=o.customer_id
  join app.housing_cases h on h.id=q.case_id
  join app.screening_requests s on s.id=h.screening_id and s.customer_id=c.id
  join auth.users u on u.id=c.auth_user_id
  where o.token_hash=decode(p_token_hash,'hex') and u.id=ops.actor_id()
    and u.email_confirmed_at is not null and u.deleted_at is null and c.status='active'
    and (q.status in ('published','accepted') or exists(select 1 from ops.service_offer_events e
      where e.quote_id=q.id and e.state='expired'));
  if v_id is null then return null; end if;
  if v_expired then return jsonb_build_object('state','expired'); end if;
  return jsonb_build_object('state','available','quoteId',v_id);
end
$$;
revoke all on function public.resolve_service_offer(text) from public,anon,authenticated,service_role;
grant execute on function public.resolve_service_offer(text) to authenticated;

create function public.service_offer_payment_options(p_quote uuid) returns jsonb
language sql stable security definer set search_path='' as $$
  select jsonb_build_object('depositCents',o.deposit_cents,'totalCents',q.total_cents)
  from ops.service_offers o join app.quotes q on q.id=o.quote_id
  join app.housing_cases h on h.id=q.case_id
  join app.screening_requests s on s.id=h.screening_id and s.customer_id=o.customer_id
  join app.customers c on c.id=o.customer_id
  join auth.users u on u.id=c.auth_user_id
  where q.id=p_quote and q.status in ('published','accepted')
    and u.id=ops.actor_id() and u.email_confirmed_at is not null and u.deleted_at is null and c.status='active'
$$;
revoke all on function public.service_offer_payment_options(uuid) from public,anon,authenticated,service_role;
grant execute on function public.service_offer_payment_options(uuid) to authenticated;

commit;

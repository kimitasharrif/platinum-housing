begin;
set local lock_timeout='5s';

-- Provider verification is independent of staff evidence. Sandbox database rollout
-- must use synthetic invoices and never be enabled in the production project.
alter table app.payments alter column recorder_id drop not null;
alter table app.payments drop constraint payments_source_check, drop constraint payments_check;
alter table app.payments add constraint payments_source_verification_check check (
  (source='manual' and recorder_id is not null and (
    (status='pending' and verifier_id is null and verified_at is null) or
    (status<>'pending' and verifier_id is not null and verifier_id<>recorder_id and verified_at is not null)
  )) or
  (source='stripe_sandbox' and method='stripe_checkout' and status='verified' and
    recorder_id is null and verifier_id is null and verified_at is not null)
);

create table ops.stripe_sandbox_configuration (
  singleton boolean primary key default true check(singleton),
  enabled boolean not null default false,
  account_id text check (account_id ~ '^acct_[A-Za-z0-9]{4,80}$'),
  check (not enabled or account_id is not null)
);
insert into ops.stripe_sandbox_configuration default values;

create table ops.stripe_checkouts (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references app.invoices(id),
  account_id text not null,
  kind text not null check(kind in ('deposit','balance')),
  amount_cents bigint not null check(amount_cents between 50 and 99999999),
  expires_at timestamptz not null,
  session_id text unique check(session_id ~ '^cs_test_[A-Za-z0-9]{4,120}$'),
  payment_intent text unique check(payment_intent ~ '^pi_[A-Za-z0-9]{4,100}$'),
  state text not null default 'reserved' check(state in ('reserved','open','pending','paid','expired','exception')),
  created_at timestamptz not null default transaction_timestamp()
);
create unique index stripe_one_payable_invoice on ops.stripe_checkouts(invoice_id)
  where state in ('reserved','open','pending','exception');

create table ops.stripe_events (
  event_id text primary key check(event_id ~ '^evt_[A-Za-z0-9]{4,100}$'),
  account_id text not null,
  event_kind text not null check(event_kind in ('paid','pending','expired','failed_session','payment_failed','refund','dispute')),
  object_id text not null check(object_id ~ '^[A-Za-z0-9_]{5,140}$'),
  checkout_id uuid references ops.stripe_checkouts(id),
  amount_cents bigint check(amount_cents>=0),
  outcome text not null default 'review' check(outcome in ('review','handled','duplicate','mismatch','overpayment')),
  recorded_at timestamptz not null default transaction_timestamp()
);
alter table ops.stripe_sandbox_configuration enable row level security;
alter table ops.stripe_sandbox_configuration force row level security;
alter table ops.stripe_checkouts enable row level security;
alter table ops.stripe_checkouts force row level security;
alter table ops.stripe_events enable row level security;
alter table ops.stripe_events force row level security;
revoke all on ops.stripe_sandbox_configuration,ops.stripe_checkouts,ops.stripe_events from public,anon,authenticated,service_role;

create function public.stripe_checkout_reserve(p_invoice uuid,p_actor uuid,p_kind text,p_account text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  v_invoice app.invoices%rowtype;
  v_checkout ops.stripe_checkouts%rowtype;
  v_offer ops.service_offers%rowtype;
  v_quote app.quotes%rowtype;
  v_now timestamptz := clock_timestamp();
  v_amount bigint;
begin
  if not exists(select 1 from ops.stripe_sandbox_configuration where enabled and account_id=p_account)
    or not coalesce(p_kind in ('deposit','balance'),false) then
    raise exception 'Stripe sandbox unavailable' using errcode='42501';
  end if;
  select i.* into v_invoice
  from app.invoices i join app.quotes q on q.id=i.quote_id
  join app.housing_cases h on h.id=q.case_id
  join app.screening_requests s on s.id=h.screening_id
  join app.customers c on c.id=s.customer_id join auth.users u on u.id=c.auth_user_id
  join ops.service_offers o on o.quote_id=q.id and o.customer_id=c.id
  where i.id=p_invoice and u.id=p_actor and u.email_confirmed_at is not null
    and u.deleted_at is null and c.status='active' and q.accepted_by=u.id and q.status='accepted'
  for share of c for update of i;
  if not found then raise exception 'Invoice unavailable' using errcode='P0002'; end if;
  select * into strict v_offer from ops.service_offers where quote_id=v_invoice.quote_id;
  select * into strict v_quote from app.quotes where id=v_invoice.quote_id;
  if not ops.service_opportunity_current(v_quote.id) or v_invoice.status='paid' or
     (v_invoice.verified_cents=0 or v_invoice.verified_cents<v_offer.deposit_cents) and v_quote.expires_at<=v_now then
    raise exception 'Invoice is not eligible for checkout' using errcode='23514';
  end if;
  v_amount := case p_kind when 'deposit' then v_offer.deposit_cents-v_invoice.verified_cents
    else v_invoice.total_cents-v_invoice.verified_cents end;
  if v_amount not between 50 and 99999999 then raise exception 'Amount is unavailable' using errcode='23514'; end if;
  select * into v_checkout from ops.stripe_checkouts where invoice_id=p_invoice and state in ('reserved','open','pending','exception') for update;
  if found then
    if v_checkout.account_id<>p_account or v_checkout.kind<>p_kind or v_checkout.amount_cents<>v_amount or
       v_checkout.state not in ('reserved','open') or v_checkout.expires_at<=v_now or
       (v_checkout.session_id is null and v_checkout.expires_at<=v_now+interval '31 minutes') then
      raise exception 'An earlier checkout needs reconciliation' using errcode='23514';
    end if;
  else
    insert into ops.stripe_checkouts(invoice_id,kind,account_id,amount_cents,expires_at)
    values(p_invoice,p_kind,p_account,v_amount,least(v_now+interval '1 hour',
      case when v_invoice.verified_cents>0 and v_invoice.verified_cents>=v_offer.deposit_cents
        then 'infinity'::timestamptz else v_quote.expires_at end)) returning * into v_checkout;
    if v_checkout.expires_at<=v_now+interval '31 minutes' then
      raise exception 'Offer expires too soon for checkout' using errcode='23514';
    end if;
  end if;
  return jsonb_build_object('id',v_checkout.id,'invoice',p_invoice,'amount',v_amount,
    'expires',floor(extract(epoch from v_checkout.expires_at))::bigint,'session',v_checkout.session_id);
end
$$;
revoke all on function public.stripe_checkout_reserve(uuid,uuid,text,text) from public,anon,authenticated,service_role;
grant execute on function public.stripe_checkout_reserve(uuid,uuid,text,text) to service_role;

create function public.stripe_checkout_bind(p_checkout uuid,p_session text) returns boolean
language plpgsql security definer set search_path='' as $$
begin
  update ops.stripe_checkouts set session_id=p_session,state='open'
  where id=p_checkout and state in ('reserved','open') and (session_id is null or session_id=p_session)
    and p_session ~ '^cs_test_[A-Za-z0-9]{4,120}$';
  return found;
end
$$;
revoke all on function public.stripe_checkout_bind(uuid,text) from public,anon,authenticated,service_role;
grant execute on function public.stripe_checkout_bind(uuid,text) to service_role;

create function public.stripe_record_event(p_event text,p_account text,p_kind text,p_object text,p_checkout uuid,
  p_invoice uuid,p_intent text,p_amount bigint,p_currency text) returns text
language plpgsql security definer set search_path='' as $$
declare
  v_checkout ops.stripe_checkouts%rowtype;
  v_invoice app.invoices%rowtype;
  v_total bigint;
  v_updated text;
begin
  if not exists(select 1 from ops.stripe_sandbox_configuration where enabled and account_id=p_account) then
    raise exception 'Unknown sandbox account' using errcode='42501';
  end if;
  insert into ops.stripe_events(event_id,account_id,event_kind,object_id,amount_cents)
  values(p_event,p_account,p_kind,p_object,p_amount) on conflict(event_id) do nothing;
  if not found then return 'duplicate'; end if;
  -- Refund and dispute events require a reviewed adjustment path before live rollout.
  if p_kind in ('refund','dispute','payment_failed') then return 'review'; end if;
  select * into v_invoice from app.invoices where id=p_invoice for update;
  select * into v_checkout from ops.stripe_checkouts where id=p_checkout for update;
  if not found or v_invoice.id is null or v_checkout.invoice_id<>p_invoice or v_checkout.account_id<>p_account
    or v_checkout.session_id is distinct from p_object or v_checkout.amount_cents is distinct from p_amount
    or p_currency is distinct from 'usd' then
    v_updated := 'mismatch';
  elsif p_kind in ('expired','failed_session') then
    update ops.stripe_checkouts set state='expired' where id=p_checkout
      and (state in ('reserved','open') or (state='pending' and p_kind='failed_session'));
    v_updated := 'handled';
  elsif p_kind='pending' then
    update ops.stripe_checkouts set state='pending' where id=p_checkout and state in ('reserved','open');
    v_updated := 'handled';
  elsif not coalesce(p_intent ~ '^pi_[A-Za-z0-9]{4,100}$',false) then
    v_updated := 'mismatch';
  elsif v_checkout.state='paid' and v_checkout.payment_intent=p_intent then
    v_updated := 'duplicate';
  elsif v_checkout.state='paid' or exists(select 1 from ops.stripe_checkouts where payment_intent=p_intent and id<>p_checkout) then
    v_updated := 'mismatch';
  elsif v_invoice.verified_cents+p_amount>v_invoice.total_cents then
    v_updated := 'overpayment';
    update ops.stripe_checkouts set state='exception',payment_intent=p_intent
    where id=p_checkout and state in ('reserved','open','pending');
  else
    insert into app.payments(invoice_id,method,source,evidence_ref,amount_cents,status,received_at,verified_at)
    values(p_invoice,'stripe_checkout','stripe_sandbox',p_intent,p_amount,'verified',now(),now())
    on conflict do nothing;
    if not found then
      v_updated := 'mismatch';
    else
      v_total := v_invoice.verified_cents+p_amount;
      update app.invoices set verified_cents=v_total,status=case when v_total=total_cents then 'paid' else 'part_paid' end,
        settled_at=case when v_total=total_cents then now() end where id=p_invoice;
      update ops.stripe_checkouts set state='paid',payment_intent=p_intent where id=p_checkout;
      v_updated := 'handled';
    end if;
  end if;
  update ops.stripe_events set outcome=v_updated,checkout_id=v_checkout.id where event_id=p_event;
  return v_updated;
end
$$;
revoke all on function public.stripe_record_event(text,text,text,text,uuid,uuid,text,bigint,text) from public,anon,authenticated,service_role;
grant execute on function public.stripe_record_event(text,text,text,text,uuid,uuid,text,bigint,text) to service_role;
commit;

begin;
set local lock_timeout='5s';

create table ops.stripe_live_configuration (
  singleton boolean primary key default true check(singleton),
  account_id text check (account_id ~ '^acct_[A-Za-z0-9]{4,80}$'),
  events_enabled boolean not null default false,
  checkout_enabled boolean not null default false,
  merchant_verified boolean not null default false,
  sandbox_accepted boolean not null default false,
  approved_terms_version text references ops.billing_policy_versions(terms_version),
  webhook_verified boolean not null default false,
  check (not events_enabled or account_id is not null),
  check (not checkout_enabled or (events_enabled and merchant_verified and sandbox_accepted
    and approved_terms_version is not null and webhook_verified))
);
insert into ops.stripe_live_configuration default values;
alter table ops.stripe_live_configuration enable row level security;
alter table ops.stripe_live_configuration force row level security;
revoke all on ops.stripe_live_configuration from public,anon,authenticated,service_role;

alter table ops.stripe_checkouts add column livemode boolean not null default false;
alter table ops.stripe_checkouts drop constraint stripe_checkouts_session_id_check;
alter table ops.stripe_checkouts add check (session_id is null or
  (livemode and session_id ~ '^cs_live_[A-Za-z0-9]{4,120}$') or
  (not livemode and session_id ~ '^cs_test_[A-Za-z0-9]{4,120}$'));
alter table ops.stripe_events add column livemode boolean not null default false;
alter table ops.stripe_adjustment_events add column livemode boolean not null default false;
create or replace view ops.stripe_adjustments_current as
  select distinct on(account_id,object_id,livemode) *
  from ops.stripe_adjustment_events
  order by account_id,object_id,livemode,provider_created_at desc,
    (state in ('succeeded','failed','canceled','won','lost','prevented','warning_closed')) desc,recorded_at desc,event_id desc;

alter table app.payments drop constraint payments_source_verification_check;
alter table app.payments add constraint payments_source_verification_check check (
  (source='manual' and recorder_id is not null and (
    (status='pending' and verifier_id is null and verified_at is null) or
    (status<>'pending' and verifier_id is not null and verifier_id<>recorder_id and verified_at is not null)
  )) or
  (source in ('stripe_sandbox','stripe_live') and method='stripe_checkout' and status='verified' and
    recorder_id is null and verifier_id is null and verified_at is not null)
);

create or replace function public.stripe_checkout_reserve(p_invoice uuid,p_actor uuid,p_kind text,p_account text) returns jsonb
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
    if v_checkout.livemode or v_checkout.account_id<>p_account or v_checkout.kind<>p_kind or v_checkout.amount_cents<>v_amount or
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

create or replace function public.stripe_checkout_bind(p_checkout uuid,p_session text) returns boolean
language plpgsql security definer set search_path='' as $$
begin
  update ops.stripe_checkouts set session_id=p_session,state='open'
  where id=p_checkout and not livemode and state in ('reserved','open') and (session_id is null or session_id=p_session)
    and p_session ~ '^cs_test_[A-Za-z0-9]{4,120}$';
  return found;
end
$$;

create or replace function public.stripe_record_event(p_event text,p_account text,p_kind text,p_object text,p_checkout uuid,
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
  select * into v_checkout from ops.stripe_checkouts where id=p_checkout and not livemode for update;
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

create or replace function public.stripe_record_adjustment(p_event text,p_account text,p_intent text,p_object text,
  p_state text,p_amount bigint,p_created timestamptz) returns text
language plpgsql security definer set search_path='' as $$
declare checkout ops.stripe_checkouts%rowtype; payment app.payments%rowtype;
begin
  if not exists(select 1 from ops.stripe_sandbox_configuration where enabled and account_id=p_account) then
    raise exception 'Unknown sandbox account' using errcode='42501';
  end if;
  select * into checkout from ops.stripe_checkouts where payment_intent=p_intent and account_id=p_account and not livemode;
  if not found then return 'awaiting_payment'; end if;
  perform 1 from app.invoices where id=checkout.invoice_id for update;
  select * into payment from app.payments where invoice_id=checkout.invoice_id and source='stripe_sandbox'
    and evidence_ref=p_intent and status='verified';
  if not found then return 'awaiting_payment'; end if;
  if p_amount is null or p_amount<1 or p_amount>payment.amount_cents then
    raise exception 'Adjustment exceeds verified payment' using errcode='23514';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_account||':'||p_object,0));
  if exists(select 1 from ops.stripe_adjustment_events where account_id=p_account and object_id=p_object and not livemode
    and (payment_intent<>p_intent or amount_cents<>p_amount)) then
    raise exception 'Adjustment identity conflict' using errcode='23514';
  end if;
  insert into ops.stripe_adjustment_events(event_id,account_id,payment_intent,object_id,state,amount_cents,provider_created_at)
  values(p_event,p_account,p_intent,p_object,p_state,p_amount,p_created) on conflict(event_id) do nothing;
  if not found then return 'duplicate'; end if;
  begin
    perform ops.recompute_stripe_invoice(checkout.invoice_id);
  exception when sqlstate 'PHS01' then
    -- A dispute win may restore funds after a replacement payment. Preserve
    -- the provider record, retain the invoice cap and open a finance exception.
    insert into ops.stripe_events(event_id,account_id,event_kind,object_id,checkout_id,amount_cents,outcome)
      values(p_event,p_account,'dispute',p_object,checkout.id,p_amount,'overpayment')
      on conflict(event_id) do nothing;
    update app.invoices set verified_cents=total_cents,status='paid',settled_at=coalesce(settled_at,now())
      where id=checkout.invoice_id and status<>'paid';
    return 'review';
  end;
  return 'handled';
end
$$;

create function public.stripe_live_checkout_reserve(p_invoice uuid,p_actor uuid,p_kind text,p_account text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  v_invoice app.invoices%rowtype;
  v_checkout ops.stripe_checkouts%rowtype;
  v_offer ops.service_offers%rowtype;
  v_quote app.quotes%rowtype;
  v_now timestamptz := clock_timestamp();
  v_amount bigint;
begin
  if not exists(select 1 from ops.stripe_live_configuration where checkout_enabled and account_id=p_account)
    or not coalesce(p_kind in ('deposit','balance'),false) then
    raise exception 'Stripe live checkout unavailable' using errcode='42501';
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
  if not exists(select 1 from ops.stripe_live_configuration where approved_terms_version=v_quote.terms_version) or not ops.service_opportunity_current(v_quote.id) or v_invoice.status='paid' or
     (v_invoice.verified_cents=0 or v_invoice.verified_cents<v_offer.deposit_cents) and v_quote.expires_at<=v_now then
    raise exception 'Invoice is not eligible for checkout' using errcode='23514';
  end if;
  v_amount := case p_kind when 'deposit' then v_offer.deposit_cents-v_invoice.verified_cents
    else v_invoice.total_cents-v_invoice.verified_cents end;
  if v_amount not between 50 and 99999999 then raise exception 'Amount is unavailable' using errcode='23514'; end if;
  select * into v_checkout from ops.stripe_checkouts where invoice_id=p_invoice and state in ('reserved','open','pending','exception') for update;
  if found then
    if not v_checkout.livemode or v_checkout.account_id<>p_account or v_checkout.kind<>p_kind or v_checkout.amount_cents<>v_amount or
       v_checkout.state not in ('reserved','open') or v_checkout.expires_at<=v_now or
       (v_checkout.session_id is null and v_checkout.expires_at<=v_now+interval '31 minutes') then
      raise exception 'An earlier checkout needs reconciliation' using errcode='23514';
    end if;
  else
    insert into ops.stripe_checkouts(invoice_id,kind,account_id,amount_cents,livemode,expires_at)
    values(p_invoice,p_kind,p_account,v_amount,true,least(v_now+interval '1 hour',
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

create function public.stripe_live_checkout_bind(p_checkout uuid,p_session text) returns boolean
language plpgsql security definer set search_path='' as $$
begin
  update ops.stripe_checkouts set session_id=p_session,state='open'
  where id=p_checkout and livemode and state in ('reserved','open') and (session_id is null or session_id=p_session)
    and p_session ~ '^cs_live_[A-Za-z0-9]{4,120}$';
  return found;
end
$$;

create function public.stripe_live_record_event(p_event text,p_account text,p_kind text,p_object text,p_checkout uuid,
  p_invoice uuid,p_intent text,p_amount bigint,p_currency text) returns text
language plpgsql security definer set search_path='' as $$
declare
  v_checkout ops.stripe_checkouts%rowtype;
  v_invoice app.invoices%rowtype;
  v_total bigint;
  v_updated text;
begin
  if not exists(select 1 from ops.stripe_live_configuration where events_enabled and account_id=p_account) then
    raise exception 'Unknown live account' using errcode='42501';
  end if;
  insert into ops.stripe_events(event_id,account_id,event_kind,object_id,amount_cents,livemode)
  values(p_event,p_account,p_kind,p_object,p_amount,true) on conflict(event_id) do nothing;
  if not found then return 'duplicate'; end if;
  -- Refund and dispute events require a reviewed adjustment path before live rollout.
  if p_kind in ('refund','dispute','payment_failed') then return 'review'; end if;
  select * into v_invoice from app.invoices where id=p_invoice for update;
  select * into v_checkout from ops.stripe_checkouts where id=p_checkout and livemode for update;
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
    values(p_invoice,'stripe_checkout','stripe_live',p_intent,p_amount,'verified',now(),now())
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

create function public.stripe_live_record_adjustment(p_event text,p_account text,p_intent text,p_object text,
  p_state text,p_amount bigint,p_created timestamptz) returns text
language plpgsql security definer set search_path='' as $$
declare checkout ops.stripe_checkouts%rowtype; payment app.payments%rowtype;
begin
  if not exists(select 1 from ops.stripe_live_configuration where events_enabled and account_id=p_account) then
    raise exception 'Unknown live account' using errcode='42501';
  end if;
  select * into checkout from ops.stripe_checkouts where payment_intent=p_intent and account_id=p_account and livemode;
  if not found then return 'awaiting_payment'; end if;
  perform 1 from app.invoices where id=checkout.invoice_id for update;
  select * into payment from app.payments where invoice_id=checkout.invoice_id and source='stripe_live'
    and evidence_ref=p_intent and status='verified';
  if not found then return 'awaiting_payment'; end if;
  if p_amount is null or p_amount<1 or p_amount>payment.amount_cents then
    raise exception 'Adjustment exceeds verified payment' using errcode='23514';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_account||':'||p_object,0));
  if exists(select 1 from ops.stripe_adjustment_events where account_id=p_account and object_id=p_object and livemode
    and (payment_intent<>p_intent or amount_cents<>p_amount)) then
    raise exception 'Adjustment identity conflict' using errcode='23514';
  end if;
  insert into ops.stripe_adjustment_events(event_id,account_id,payment_intent,object_id,state,amount_cents,provider_created_at,livemode)
  values(p_event,p_account,p_intent,p_object,p_state,p_amount,p_created,true) on conflict(event_id) do nothing;
  if not found then return 'duplicate'; end if;
  begin
    perform ops.recompute_stripe_invoice(checkout.invoice_id);
  exception when sqlstate 'PHS01' then
    -- A dispute win may restore funds after a replacement payment. Preserve
    -- the provider record, retain the invoice cap and open a finance exception.
    insert into ops.stripe_events(event_id,account_id,event_kind,object_id,checkout_id,amount_cents,outcome,livemode)
      values(p_event,p_account,'dispute',p_object,checkout.id,p_amount,'overpayment',true)
      on conflict(event_id) do nothing;
    update app.invoices set verified_cents=total_cents,status='paid',settled_at=coalesce(settled_at,now())
      where id=checkout.invoice_id and status<>'paid';
    return 'review';
  end;
  return 'handled';
end
$$;

create or replace function ops.stripe_payment_deduction(p_payment uuid) returns bigint
language sql stable security definer set search_path='' as $$
  select coalesce(sum(least(p.amount_cents,coalesce(a.refunds,0)+coalesce(a.disputes,0))),0)::bigint
  from app.payments p
  join ops.stripe_checkouts c on c.invoice_id=p.invoice_id and c.payment_intent=p.evidence_ref
  cross join lateral (
    select sum(amount_cents) filter(where state='succeeded') as refunds,
      max(amount_cents) filter(where state in ('needs_response','under_review','appeal_needs_response','appeal_under_review','lost')) as disputes
    from ops.stripe_adjustments_current a where a.payment_intent=c.payment_intent and a.account_id=c.account_id and a.livemode=c.livemode
  ) a
  where p.id=p_payment and p.status='verified' and p.source in ('stripe_sandbox','stripe_live')
$$;

create or replace function ops.invoice_stripe_deductions(p_invoice uuid) returns bigint
language sql stable security definer set search_path='' as $$
  select coalesce(sum(ops.stripe_payment_deduction(id)),0)::bigint
  from app.payments where invoice_id=p_invoice and status='verified' and source in ('stripe_sandbox','stripe_live')
$$;

create or replace function public.operations_report(p_from date,p_through date) returns jsonb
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
  select count(p.verified_at) as count,coalesce(sum(p.amount_cents-ops.stripe_payment_deduction(p.id)),0) as amount into paid from app.payments p
    where p.verified_at>=start_at and p.verified_at<end_at and p.status='verified' and (p.verifier_id<>p.recorder_id or p.source in ('stripe_sandbox','stripe_live'));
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

create or replace function public.service_document(p_invoice uuid,p_payment uuid default null) returns jsonb
language sql stable security definer set search_path='' as $$
  select jsonb_build_object(
    'kind',case when p_payment is null then 'booking' else 'receipt' end,
    'reference',coalesce('PHS-RCT-'||p.id::text,b.reference),
    'customerReference',c.id,'caseReference',h.reference,'invoiceReference',i.invoice_number,
    'bookingReference',b.reference,'bookingState',b.state,'bookedAt',b.booked_at,
    'adjustmentCents',ops.stripe_payment_deduction(p.id),'receivedAt',p.received_at,'amountCents',p.amount_cents,'method',p.method,
    'providerReference',case when p.source in ('stripe_sandbox','stripe_live') then p.evidence_ref end,
    'serviceFeeCents',i.total_cents,'remainingCents',i.total_cents-i.verified_cents,
    'invoiceStatus',i.status
  )
  from app.invoices i join app.quotes q on q.id=i.quote_id
  join app.housing_cases h on h.id=q.case_id join app.screening_requests s on s.id=h.screening_id
  join app.customers c on c.id=s.customer_id
  left join ops.service_bookings b on b.invoice_id=i.id
  left join app.payments p on p.invoice_id=i.id and p.id=p_payment and p.status='verified'
  where i.id=p_invoice and q.status='accepted'
    and ((p_payment is not null and p.id is not null)
      or (p_payment is null and b.state in ('booked','fully_paid')))
    and (
      (c.status='active' and c.auth_user_id=ops.actor_id() and exists(
        select 1 from auth.users u where u.id=c.auth_user_id and u.email_confirmed_at is not null and u.deleted_at is null))
      or (ops.has_permission('quotes.manage') and ops.case_visible(h.id))
      or ops.has_permission('payments.verify')
    )
$$;

create or replace function ops.enqueue_service_confirmation() returns trigger
language plpgsql security definer set search_path='' as $$
declare target uuid; payment app.payments%rowtype;
begin
  if tg_table_name='service_booking_events' then
    if new.state not in ('booked','fully_paid') then return new; end if;
    select o.customer_id into target from app.invoices i join ops.service_offers o on o.quote_id=i.quote_id
      where i.id=new.invoice_id;
    perform ops.enqueue_business_email('booking-confirmed:'||new.invoice_id,target,new.invoice_id,'service_booking_confirmed');
  elsif tg_table_name='service_offer_events' then
    if new.state<>'expired' then return new; end if;
    select customer_id into target from ops.service_offers where quote_id=new.quote_id;
    perform ops.enqueue_business_email('offer-expired:'||new.quote_id,target,new.quote_id,'service_offer_expired');
  else
    if new.state<>'succeeded' or left(new.object_id,3)<>'re_' then return new; end if;
    select p.* into payment from ops.stripe_checkouts c join app.payments p on p.invoice_id=c.invoice_id
      and p.evidence_ref=c.payment_intent and p.source in ('stripe_sandbox','stripe_live')
      where c.livemode=new.livemode and c.account_id=new.account_id and c.payment_intent=new.payment_intent;
    select o.customer_id into target from app.invoices i join ops.service_offers o on o.quote_id=i.quote_id
      where i.id=payment.invoice_id;
    perform ops.enqueue_business_email('refund-confirmed:'||new.account_id||':'||new.object_id,
      target,payment.invoice_id,'service_refund_confirmed');
  end if;
  return new;
end
$$;

revoke all on function public.stripe_live_checkout_reserve(uuid,uuid,text,text) from public,anon,authenticated,service_role;
grant execute on function public.stripe_live_checkout_reserve(uuid,uuid,text,text) to service_role;
revoke all on function public.stripe_live_checkout_bind(uuid,text) from public,anon,authenticated,service_role;
grant execute on function public.stripe_live_checkout_bind(uuid,text) to service_role;
revoke all on function public.stripe_live_record_event(text,text,text,text,uuid,uuid,text,bigint,text) from public,anon,authenticated,service_role;
grant execute on function public.stripe_live_record_event(text,text,text,text,uuid,uuid,text,bigint,text) to service_role;
revoke all on function public.stripe_live_record_adjustment(text,text,text,text,text,bigint,timestamptz) from public,anon,authenticated,service_role;
grant execute on function public.stripe_live_record_adjustment(text,text,text,text,text,bigint,timestamptz) to service_role;

commit;

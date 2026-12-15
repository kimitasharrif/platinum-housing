begin;
set local lock_timeout='5s';

create table ops.stripe_adjustment_events (
  event_id text primary key check(event_id ~ '^evt_[A-Za-z0-9]{4,100}$'),
  account_id text not null,
  payment_intent text not null check(payment_intent ~ '^pi_[A-Za-z0-9]{4,100}$'),
  object_id text not null check(object_id ~ '^(re|du|dp)_[A-Za-z0-9]{4,100}$'),
  state text not null check(state in ('pending','requires_action','succeeded','failed','canceled',
    'warning_needs_response','warning_under_review','warning_closed','needs_response','under_review',
    'appeal_needs_response','appeal_under_review','won','lost','prevented')),
  amount_cents bigint not null check(amount_cents between 1 and 99999999),
  provider_created_at timestamptz not null,
  recorded_at timestamptz not null default now(),
  check((object_id like 're\_%' escape '\' and state in ('pending','requires_action','succeeded','failed','canceled'))
    or (left(object_id,3) in ('du_','dp_') and state in ('warning_needs_response','warning_under_review','warning_closed',
      'needs_response','under_review','appeal_needs_response','appeal_under_review','won','lost','prevented')))
);
create index stripe_adjustments_intent_idx on ops.stripe_adjustment_events(payment_intent,account_id,object_id,provider_created_at desc);
alter table ops.stripe_adjustment_events enable row level security;
alter table ops.stripe_adjustment_events force row level security;
revoke all on ops.stripe_adjustment_events from public,anon,authenticated,service_role;

-- Provider observations are append-only. Prefer terminal observations on a
-- timestamp tie. Pending and failed refunds do not reduce verified settlement.
create view ops.stripe_adjustments_current as
  select distinct on(account_id,object_id) *
  from ops.stripe_adjustment_events
  order by account_id,object_id,provider_created_at desc,
    (state in ('succeeded','failed','canceled','won','lost','prevented','warning_closed')) desc,recorded_at desc,event_id desc;
revoke all on ops.stripe_adjustments_current from public,anon,authenticated,service_role;

create function ops.stripe_payment_deduction(p_payment uuid) returns bigint
language sql stable security definer set search_path='' as $$
  select coalesce(sum(least(p.amount_cents,coalesce(a.refunds,0)+coalesce(a.disputes,0))),0)::bigint
  from app.payments p
  join ops.stripe_checkouts c on c.invoice_id=p.invoice_id and c.payment_intent=p.evidence_ref
  cross join lateral (
    select sum(amount_cents) filter(where state='succeeded') as refunds,
      max(amount_cents) filter(where state in ('needs_response','under_review','appeal_needs_response','appeal_under_review','lost')) as disputes
    from ops.stripe_adjustments_current a where a.payment_intent=c.payment_intent and a.account_id=c.account_id
  ) a
  where p.id=p_payment and p.status='verified' and p.source='stripe_sandbox'
$$;
revoke all on function ops.stripe_payment_deduction(uuid) from public,anon,authenticated,service_role;
grant execute on function ops.stripe_payment_deduction(uuid) to phs_reporting;
grant select(id,source) on app.payments to phs_reporting;

create function ops.invoice_stripe_deductions(p_invoice uuid) returns bigint
language sql stable security definer set search_path='' as $$
  select coalesce(sum(ops.stripe_payment_deduction(id)),0)::bigint
  from app.payments where invoice_id=p_invoice and status='verified' and source='stripe_sandbox'
$$;
revoke all on function ops.invoice_stripe_deductions(uuid) from public,anon,authenticated,service_role;
grant execute on function ops.invoice_stripe_deductions(uuid) to phs_staff;

create function ops.recompute_stripe_invoice(p_invoice uuid) returns void
language plpgsql security definer set search_path='' as $$
declare net bigint; invoice app.invoices%rowtype;
begin
  select * into strict invoice from app.invoices where id=p_invoice for update;
  select coalesce(sum(amount_cents),0)::bigint-ops.invoice_stripe_deductions(p_invoice)
    into net from app.payments where invoice_id=p_invoice and status='verified';
  if net>invoice.total_cents then raise exception 'Payment exceeds outstanding balance' using errcode='PHS01'; end if;
  update app.invoices set verified_cents=net,
    status=case when net=0 then 'unpaid' when net<total_cents then 'part_paid' else 'paid' end,
    settled_at=case when net=total_cents then coalesce(settled_at,now()) end
    where id=p_invoice and verified_cents is distinct from net;
end
$$;
revoke all on function ops.recompute_stripe_invoice(uuid) from public,anon,authenticated,service_role;

create function public.stripe_record_adjustment(p_event text,p_account text,p_intent text,p_object text,
  p_state text,p_amount bigint,p_created timestamptz) returns text
language plpgsql security definer set search_path='' as $$
declare checkout ops.stripe_checkouts%rowtype; payment app.payments%rowtype;
begin
  if not exists(select 1 from ops.stripe_sandbox_configuration where enabled and account_id=p_account) then
    raise exception 'Unknown sandbox account' using errcode='42501';
  end if;
  select * into checkout from ops.stripe_checkouts where payment_intent=p_intent and account_id=p_account;
  if not found then return 'awaiting_payment'; end if;
  perform 1 from app.invoices where id=checkout.invoice_id for update;
  select * into payment from app.payments where invoice_id=checkout.invoice_id and source='stripe_sandbox'
    and evidence_ref=p_intent and status='verified';
  if not found then return 'awaiting_payment'; end if;
  if p_amount is null or p_amount<1 or p_amount>payment.amount_cents then
    raise exception 'Adjustment exceeds verified payment' using errcode='23514';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_account||':'||p_object,0));
  if exists(select 1 from ops.stripe_adjustment_events where account_id=p_account and object_id=p_object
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
revoke all on function public.stripe_record_adjustment(text,text,text,text,text,bigint,timestamptz) from public,anon,authenticated,service_role;
grant execute on function public.stripe_record_adjustment(text,text,text,text,text,bigint,timestamptz) to service_role;

create table ops.stripe_finance_reviews(
  id uuid primary key default gen_random_uuid(),
  event_id text not null,
  reviewer_id uuid not null references app.profiles(user_id),
  decision text not null check(decision in ('reviewed','needs_follow_up','resolved')),
  recorded_at timestamptz not null default clock_timestamp()
);
create index stripe_review_event_idx on ops.stripe_finance_reviews(event_id,recorded_at desc);
alter table ops.stripe_finance_reviews enable row level security;
alter table ops.stripe_finance_reviews force row level security;
revoke all on ops.stripe_finance_reviews from public,anon,authenticated,service_role;

create function public.stripe_review_exception(p_event text,p_decision text,p_request uuid) returns boolean
language plpgsql security definer set search_path='' as $$
begin
  perform ops.require_staff('payments.verify');
  if p_request is null or p_decision not in ('reviewed','needs_follow_up','resolved')
    or not (exists(select 1 from ops.stripe_adjustments_current where event_id=p_event)
      or exists(select 1 from ops.stripe_events where event_id=p_event and outcome in ('review','overpayment','mismatch'))) then
    raise exception 'Financial exception unavailable' using errcode='22023';
  end if;
  insert into ops.stripe_finance_reviews(id,event_id,reviewer_id,decision)
    values(p_request,p_event,ops.actor_id(),p_decision) on conflict(id) do nothing;
  return found or exists(select 1 from ops.stripe_finance_reviews
    where id=p_request and event_id=p_event and reviewer_id=ops.actor_id() and decision=p_decision);
end
$$;
revoke all on function public.stripe_review_exception(text,text,uuid) from public,anon,authenticated,service_role;
grant execute on function public.stripe_review_exception(text,text,uuid) to authenticated;

create function public.stripe_finance_exceptions() returns jsonb
language sql stable security definer set search_path='' as $$
  select case when ops.has_permission('payments.verify') then coalesce(jsonb_agg(to_jsonb(recent)),'[]'::jsonb) end
  from (
    select id,reference,category,state,amount_cents,all_events.recorded_at,
      (select decision from ops.stripe_finance_reviews r where r.event_id=all_events.id
        order by r.recorded_at desc,r.id limit 1) as review
    from (
      select a.event_id id,i.invoice_number reference,
        case when left(a.object_id,3)='re_' then 'refund' else 'dispute' end category,
        a.state,a.amount_cents,a.recorded_at
      from ops.stripe_adjustments_current a
      join ops.stripe_checkouts c on c.payment_intent=a.payment_intent and c.account_id=a.account_id
      join app.invoices i on i.id=c.invoice_id
      where not exists(select 1 from ops.stripe_events e where e.event_id=a.event_id and e.outcome in ('review','overpayment','mismatch'))
      union all
      select e.event_id,i.invoice_number,e.event_kind,e.outcome,e.amount_cents,e.recorded_at
      from ops.stripe_events e left join ops.stripe_checkouts c on c.id=e.checkout_id
      left join app.invoices i on i.id=c.invoice_id where e.outcome in ('review','overpayment','mismatch')
    ) all_events
    order by recorded_at desc,id limit 100
  ) recent
$$;
revoke all on function public.stripe_finance_exceptions() from public,anon,authenticated,service_role;
grant execute on function public.stripe_finance_exceptions() to authenticated;

-- Preserve manual review and calculate the resulting net settlement after provider adjustments.
create or replace function public.billing_command(p_action text,p_id uuid,p_payload jsonb,p_key uuid) returns jsonb
language plpgsql security definer set search_path='' set jit=off as $$
declare
  actor uuid := ops.actor_id();
  actor_scope text := 'staff:' || actor::text;
  target uuid := coalesce(p_id,p_key);
  prior jsonb;
  permission text;
  target_case uuid;
  target_match uuid;
  q app.quotes%rowtype;
  i app.invoices%rowtype;
  p app.payments%rowtype;
  policy jsonb;
  service_ids uuid[];
  selected integer;
  total bigint;
  amount bigint;
  days integer;
  decision text;
  result_version integer;
  result_status text;
  entity text := split_part(p_action,'.',1);
begin
  permission := case
    when p_action='catalog.update' then 'catalog.manage'
    when p_action in ('quote.draft','quote.publish','quote.supersede') then 'quotes.manage'
    when p_action='payment.record' then 'payments.record'
    when p_action='payment.review' then 'payments.verify'
  end;
  if permission is null or p_key is null or jsonb_typeof(p_payload) is distinct from 'object' or octet_length(p_payload::text)>6000 then
    raise exception 'Invalid billing command' using errcode='22023';
  end if;
  perform ops.require_staff(permission);
  prior := ops.reserve_actor_command(actor_scope,p_key,jsonb_build_array('billing',p_action,p_id,p_payload));
  if prior is not null then
    if entity='quote' and not exists (select 1 from app.quotes where id=(prior->>'id')::uuid and ops.case_visible(app.quotes.case_id)) then
      raise exception 'Quote unavailable' using errcode='P0002'; end if;
    return prior;
  end if;
  case p_action
    when 'catalog.update' then
      update app.service_catalog set unit_cents=(p_payload->>'unitCents')::bigint,
        active=(p_payload->>'active')::boolean,updated_at=clock_timestamp()
      where id=target and updated_at=(p_payload->>'expectedUpdatedAt')::timestamptz returning 1 into selected;
      if selected is null then raise exception 'VERSION_CONFLICT' using errcode='40001'; end if;
    when 'quote.draft' then
      target_case := (p_payload->>'caseId')::uuid;
      target_match := (p_payload->>'matchId')::uuid;
      perform 1 from app.housing_cases c where c.id=target_case and c.status in ('open','searching','matched') for update;
      if not found or not ops.match_is_eligible(target_match,target_case) then
        raise exception 'A verified opportunity for this case is required' using errcode='23514'; end if;
      if jsonb_typeof(p_payload->'serviceIds') is distinct from 'array' then
        raise exception 'Select services' using errcode='22023'; end if;
      select array_agg(s::uuid) into service_ids from jsonb_array_elements_text(p_payload->'serviceIds') s;
      if coalesce(cardinality(service_ids),0) not between 1 and 3 then raise exception 'Invalid service selection' using errcode='22023'; end if;
      insert into app.quotes(id,case_id,match_id,created_by) values(target,target_case,target_match,actor);
      insert into app.quote_items(quote_id,service_id,service_code,label,kind,unit_cents)
        select target,s.id,s.code,s.label,s.kind,s.unit_cents from app.service_catalog s where s.id=any(service_ids) and s.active;
      get diagnostics selected=row_count;
      if selected<>cardinality(service_ids) or not exists(select 1 from app.quote_items x where x.quote_id=target and x.kind='base') then
        raise exception 'Select one active base service and distinct add-ons' using errcode='23514'; end if;
      result_status := 'draft'; result_version := 1;
    when 'quote.publish','quote.supersede' then
      select app.quotes.case_id into target_case from app.quotes where id=target;
      perform 1 from app.housing_cases c where c.id=target_case for update;
      select * into q from app.quotes where id=target for update;
      if q.id is null or not ops.case_visible(q.case_id) then raise exception 'Quote unavailable' using errcode='P0002'; end if;
      if q.version is distinct from (p_payload->>'expectedVersion')::integer then raise exception 'VERSION_CONFLICT' using errcode='40001'; end if;
      if p_action='quote.supersede' then
        if q.status<>'published' then raise exception 'Only a published quote can be superseded' using errcode='23514'; end if;
        update app.quotes set status='superseded',version=version+1 where id=target returning status,version into result_status,result_version;
      else
        perform 1 from app.housing_matches m join app.properties property on property.id=m.property_id
          join app.landlords l on l.id=property.landlord_id where m.id=q.match_id for share of m,property,l;
        if q.status<>'draft' or not ops.match_is_eligible(q.match_id,q.case_id)
          or not exists(select 1 from app.housing_cases c where c.id=q.case_id and c.status in ('open','searching','matched')) then
          raise exception 'Quote or opportunity unavailable' using errcode='23514'; end if;
        select value into policy from app.business_settings where code='billing_policy';
        select (value::text)::integer into days from app.business_settings where code='quote_valid_days';
        if policy is null or days is null then raise exception 'Approved billing policy required' using errcode='23514'; end if;
        update app.quote_items x set unit_cents=s.unit_cents,label=s.label
          from app.service_catalog s where x.quote_id=target and s.id=x.service_id and s.active;
        get diagnostics selected=row_count;
        if selected<>(select count(*) from app.quote_items x where x.quote_id=target) then
          raise exception 'Quote contains a retired service' using errcode='23514'; end if;
        select sum(line_cents) into total from app.quote_items x where x.quote_id=target;
        update app.quotes set status='published',version=version+1,total_cents=total,terms_version=policy->>'termsVersion',
          terms_text=policy->>'termsText',manual_method=policy->>'manualMethod',payment_instructions=policy->>'paymentInstructions',
          published_at=now(),expires_at=now()+make_interval(days=>days) where id=target
          returning status,version into result_status,result_version;
      end if;
    when 'payment.record' then
      select * into i from app.invoices where id=p_id;
      amount := (p_payload->>'amountCents')::bigint;
      select * into q from app.quotes where id=i.quote_id;
      if i.id is null then raise exception 'Invoice unavailable' using errcode='P0002'; end if;
      if amount is null or amount<=0 or amount>i.total_cents-i.verified_cents
        or not coalesce((p_payload->>'receivedAt')::timestamptz between i.issued_at and now(),false) then
        raise exception 'Invalid payment amount or received time' using errcode='23514'; end if;
      target := p_key;
      insert into app.payments(id,invoice_id,method,evidence_ref,amount_cents,received_at,recorder_id)
        values(target,i.id,q.manual_method,btrim(p_payload->>'evidenceRef'),amount,(p_payload->>'receivedAt')::timestamptz,actor);
      result_status := 'pending';
    when 'payment.review' then
      select * into p from app.payments where id=target;
      if p.id is null then raise exception 'Payment unavailable' using errcode='P0002'; end if;
      if p.recorder_id=actor then raise exception 'A different verifier is required' using errcode='42501'; end if;
      select * into i from app.invoices where id=p.invoice_id for update;
      select * into p from app.payments where id=target for update;
      if p.status is distinct from p_payload->>'expectedStatus' then raise exception 'VERSION_CONFLICT' using errcode='40001'; end if;
      decision := p_payload->>'decision';
      if not coalesce((p.status='pending' and decision in ('verified','rejected')) or (p.status='verified' and decision='reversed'),false) then
        raise exception 'Invalid payment review' using errcode='23514'; end if;
      if decision='reversed' then
        update app.payments set status=decision,reversed_by=actor,reversed_at=clock_timestamp(),
          reversal_reason=ops.required_text(p_payload->>'reason',300) where id=target;
      else
        update app.payments set status=decision,verifier_id=actor,verified_at=clock_timestamp(),
          review_reason=ops.required_text(p_payload->>'reason',300) where id=target;
      end if;
      select coalesce(sum(amount_cents),0)-ops.invoice_stripe_deductions(i.id) into total from app.payments where invoice_id=i.id and status='verified';
      if total>i.total_cents then raise exception 'Payment exceeds outstanding balance' using errcode='23514'; end if;
      update app.invoices set verified_cents=total,status=case when total=0 then 'unpaid' when total<total_cents then 'part_paid' else 'paid' end,
        settled_at=case when total=total_cents then coalesce(settled_at,now()) end where id=i.id;
      result_status := decision;
  end case;
  insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome,details)
    values(actor,'staff',p_action,entity,target,p_key,'success',jsonb_strip_nulls(jsonb_build_object('status',result_status)));
  return ops.finish_actor_command(actor_scope,p_key,target,
    jsonb_strip_nulls(jsonb_build_object('id',target,'status',result_status,'version',result_version)));
end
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
    where p.verified_at>=start_at and p.verified_at<end_at and p.status='verified' and (p.verifier_id<>p.recorder_id or p.source='stripe_sandbox');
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
    'providerReference',case when p.source='stripe_sandbox' then p.evidence_ref end,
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

commit;

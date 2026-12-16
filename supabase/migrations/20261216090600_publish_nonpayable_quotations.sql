begin;
set local lock_timeout='5s';

alter table app.quotes drop constraint quotes_status_check, drop constraint quotes_check;
alter table app.quotes add constraint quotes_status_check check (
  status in ('draft','quotation_published','quotation_withdrawn','published','accepted','superseded')
);
alter table app.quotes add constraint quotes_publication_check check (
  status='draft' or
  (status in ('quotation_published','quotation_withdrawn') and published_at is not null and total_cents>0
    and terms_version is null and terms_text is null and manual_method is null and payment_instructions is null and expires_at is null) or
  (status in ('published','accepted','superseded') and terms_version is not null and terms_text is not null
    and manual_method is not null and payment_instructions is not null and total_cents>0
    and published_at is not null and expires_at>published_at)
);
drop index app.quotes_current_case_idx;
create unique index quotes_current_case_idx on app.quotes(case_id)
  where status in ('quotation_published','published','accepted');

alter policy portal_quote on app.quotes using (
  status in ('quotation_published','quotation_withdrawn','published','accepted','superseded')
  and exists(select 1 from app.housing_cases c where c.id=case_id)
);

create function ops.quotation_publishable(p_quote uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select exists(
    select 1 from app.quotes q join app.housing_cases h on h.id=q.case_id
    join app.screening_requests s on s.id=h.screening_id join app.customers c on c.id=s.customer_id
    cross join lateral (select count(*) as items,count(*) filter(where kind='base') as bases
      from app.quote_items where quote_id=q.id) lines
    where q.id=p_quote and q.status='draft' and ops.case_visible(h.id)
      and h.status not in ('closed','completed') and s.status not in ('closed','withdrawn')
      and c.status in ('active','provisional') and lines.items between 1 and 3 and lines.bases=1
      and (q.offer_kind='property_linked' or ops.catalog_quote_available(q.id))
      and not exists(select 1 from app.quotes accepted where accepted.case_id=q.case_id and accepted.status='accepted')
  )
$$;
revoke all on function ops.quotation_publishable(uuid) from public,anon,authenticated,service_role;
grant execute on function ops.quotation_publishable(uuid) to phs_staff;

create function public.publish_quotation(p_quote uuid,p_version integer,p_request uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  actor uuid:=ops.actor_id();
  housing uuid;
  q app.quotes%rowtype;
  previous app.quotes%rowtype;
  pricing ops.express_quote_prices%rowtype;
  original bigint;
  discount bigint:=0;
  result jsonb;
begin
  perform ops.require_staff('quotes.manage');
  if p_quote is null or p_version is null or p_request is null then
    raise exception 'A quotation, version and request identifier are required' using errcode='22023';
  end if;
  select case_id into housing from app.quotes where id=p_quote;
  if housing is null or not ops.case_visible(housing) then raise exception 'Quotation unavailable' using errcode='P0002'; end if;

  -- Preserve customer, case and quote lock order shared with offer activation.
  perform 1 from app.housing_cases h join app.screening_requests s on s.id=h.screening_id
    join app.customers c on c.id=s.customer_id where h.id=housing for share of c for update of h;
  select * into strict q from app.quotes where id=p_quote for update;
  if not ops.case_visible(housing) then raise exception 'Quotation unavailable' using errcode='P0002'; end if;
  result:=ops.reserve_actor_command('staff:'||actor,p_request,jsonb_build_array('quote.share',p_quote,p_version));
  if result is not null then return result; end if;
  if q.version is distinct from p_version then raise exception 'VERSION_CONFLICT' using errcode='40001'; end if;
  if not ops.quotation_publishable(p_quote) then
    raise exception 'An open case and valid draft quotation are required' using errcode='23514';
  end if;

  select * into pricing from ops.express_quote_prices where quote_id=q.id for update;
  select sum(line_cents) into original from app.quote_items where quote_id=q.id;
  if pricing.quote_id is not null then
    discount:=ops.express_discount_amount(original,pricing.discount_kind,pricing.discount_value);
  end if;
  select * into previous from app.quotes where case_id=housing and status in ('quotation_published','published','accepted') for update;
  if previous.id is not null then
    if previous.status='accepted' or (q.offer_kind='catalog' and previous.id is distinct from pricing.revises_quote_id) then
      raise exception 'The current quotation changed. Review it before publishing' using errcode='40001';
    end if;
    perform ops.billing_command('quote.supersede',previous.id,jsonb_build_object('expectedVersion',previous.version),gen_random_uuid());
  end if;
  update app.quotes set status='quotation_published',version=version+1,published_at=clock_timestamp(),
    total_cents=original-discount where id=q.id;
  insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome,details)
    values(actor,'staff','quotation.published','quote',q.id,p_request,'success',
      jsonb_build_object('caseId',housing,'originalCents',original,'discountCents',discount,'quotedCents',original-discount,
        'previousQuoteId',previous.id));
  result:=jsonb_build_object('id',q.id,'version',q.version+1,'status','quotation_published');
  return ops.finish_actor_command('staff:'||actor,p_request,q.id,result);
end
$$;
revoke all on function public.publish_quotation(uuid,integer,uuid) from public,anon,authenticated,service_role;
grant execute on function public.publish_quotation(uuid,integer,uuid) to authenticated;

create or replace function ops.billing_command(p_action text,p_id uuid,p_payload jsonb,p_key uuid) returns jsonb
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
        if q.status not in ('published','quotation_published') then raise exception 'Only a published quote can be superseded' using errcode='23514'; end if;
        update app.quotes set status=case when q.status='quotation_published' then 'quotation_withdrawn' else 'superseded' end,version=version+1 where id=target returning status,version into result_status,result_version;
      else
        perform 1 from app.housing_matches m join app.properties property on property.id=m.property_id
          join app.landlords l on l.id=property.landlord_id where m.id=q.match_id for share of m,property,l;
        if q.status not in ('draft','quotation_published') or not (case when q.offer_kind='catalog' then ops.catalog_quote_available(q.id)
          else ops.match_is_eligible(q.match_id,q.case_id) end)
          or not exists(select 1 from app.housing_cases c where c.id=q.case_id and c.status in ('open','searching','matched')) then
          raise exception 'Quote or opportunity unavailable' using errcode='23514'; end if;
        select value into policy from app.business_settings where code='billing_policy';
        select (value::text)::integer into days from app.business_settings where code='quote_valid_days';
        if policy is null or days is null then raise exception 'Approved billing policy required' using errcode='23514'; end if;
        if q.offer_kind='catalog' and not ops.catalog_billing_ready(policy) then
          raise exception 'Approved refund conditions required' using errcode='23514'; end if;
        if q.status='draft' then
          update app.quote_items x set unit_cents=s.unit_cents,label=s.label
            from app.service_catalog s where x.quote_id=target and s.id=x.service_id and s.active;
          get diagnostics selected=row_count;
          if selected<>(select count(*) from app.quote_items x where x.quote_id=target) then
            raise exception 'Quote contains a retired service' using errcode='23514'; end if;
          select sum(line_cents) into total from app.quote_items x where x.quote_id=target;
        else
          -- Activation preserves the amount already shown to the customer.
          if exists(select 1 from app.quote_items x join app.service_catalog s on s.id=x.service_id
            where x.quote_id=target and not s.active) then
            raise exception 'Quote contains a retired service' using errcode='23514'; end if;
          total:=q.total_cents;
        end if;
        update app.quotes set status='published',version=version+1,total_cents=total,terms_version=policy->>'termsVersion',
          terms_text=case when q.offer_kind='catalog'
            then (policy->>'termsText')||E'\n\nRefund conditions\n'||btrim(policy->>'refundTerms')
            else policy->>'termsText' end,manual_method=policy->>'manualMethod',payment_instructions=policy->>'paymentInstructions',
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

create or replace function public.approve_service_offer(p_quote uuid,p_version integer,p_request uuid,p_token_hash text) returns jsonb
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
  v_previous app.quotes%rowtype;
  v_predecessor uuid;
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
  if not v_policy.enabled or v_customer.status not in ('active','provisional') or v_quote.status not in ('draft','quotation_published') then
    raise exception 'Approval is unavailable' using errcode='23514';
  end if;
  if v_quote.offer_kind='catalog' then
    if 'refund_terms_missing'=any(ops.express_approval_blockers()) then
      raise exception 'Approved refund conditions required' using errcode='23514';
    elsif cardinality(ops.express_approval_blockers())<>0 then
      raise exception 'Approved refund conditions and matching payment policy are required' using errcode='23514';
    end if;
    select * into v_previous from app.quotes where case_id=v_case and status in ('quotation_published','published','accepted') and id<>v_quote.id for update;
    if v_previous.id is not null then
      select revises_quote_id into v_predecessor from ops.express_quote_prices where quote_id=p_quote;
      if v_previous.status='accepted' or v_previous.offer_kind<>'catalog' or v_previous.id is distinct from v_predecessor then
        raise exception 'The current quotation changed. Review it before publishing' using errcode='40001';
      end if;
      perform ops.billing_command('quote.supersede',v_previous.id,jsonb_build_object('expectedVersion',v_previous.version),gen_random_uuid());
    end if;
  end if;
  perform ops.billing_command('quote.publish',p_quote,jsonb_build_object('expectedVersion',p_version),p_request);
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

create or replace function ops.express_catalog_core(
  p_screening uuid,p_version integer,p_request uuid,p_availability text,p_approve boolean default false,
  p_services uuid[] default '{}',p_token_hash text default null,p_override_reason text default null,
  p_discount_kind text default 'none',p_discount_value integer default 0,p_discount_reason text default null,
  p_revision uuid default null,p_revision_version integer default null,p_prepare_only boolean default false
) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  actor uuid:=ops.actor_id();
  screening app.screening_requests%rowtype;
  housing app.housing_cases%rowtype;
  previous app.quotes%rowtype;
  draft app.quotes%rowtype;
  original bigint;
  result jsonb;
  quotation uuid;
  revised_quote uuid;
  assignee uuid;
  expected_code text;
  selected_code text;
  override_reason text:=nullif(btrim(p_override_reason),'');
  discount_reason text:=nullif(btrim(p_discount_reason),'');
  item_count integer;
begin
  perform ops.require_staff('screening.review');
  if p_screening is null or p_version is null or p_request is null
    or p_approve is null or p_availability is null or p_availability not in ('pending_review','available','unavailable')
    or (p_approve and p_availability<>'available') then
    raise exception 'Choose a valid service availability decision' using errcode='22023';
  end if;
  if p_approve or p_revision is not null then
    perform ops.require_staff('cases.manage');
    perform ops.require_staff('quotes.manage');
  end if;
  select * into screening from app.screening_requests where id=p_screening for update;
  if not found or not ops.screening_visible(p_screening) then raise exception 'Screening unavailable' using errcode='P0002'; end if;
  select * into housing from app.housing_cases where screening_id=p_screening;
  if housing.id is not null and not ops.case_visible(housing.id) then raise exception 'Case unavailable' using errcode='P0002'; end if;
  result:=ops.reserve_actor_command('staff:'||actor,p_request,jsonb_build_array('express_catalog',p_screening,p_version,
    p_availability,p_approve,p_services,p_token_hash,override_reason,p_discount_kind,p_discount_value,discount_reason,p_revision,p_revision_version)
    || case when p_prepare_only then '["prepare_only"]'::jsonb else '[]'::jsonb end);
  if result is not null then return result; end if;
  if screening.version is distinct from p_version then raise exception 'VERSION_CONFLICT' using errcode='40001'; end if;
  if screening.status in ('closed','withdrawn') then raise exception 'Screening is closed' using errcode='23514'; end if;

  perform 1 from app.customers where id=screening.customer_id and status in ('provisional','active') for share;
  if not found then raise exception 'Customer unavailable' using errcode='P0002'; end if;
  if housing.id is not null then
    select * into strict housing from app.housing_cases where id=housing.id for update;
    if not ops.case_visible(housing.id) or housing.status in ('closed','completed') then
      raise exception 'Case unavailable' using errcode='P0002';
    end if;
    select * into previous from app.quotes where case_id=housing.id and status in ('quotation_published','published','accepted') for update;
    select * into draft from app.quotes where case_id=housing.id and offer_kind='catalog' and status='draft' for update;
    if previous.offer_kind='property_linked' then
      raise exception 'Manage the existing property-linked quotation from Quotations' using errcode='23505';
    end if;
    if previous.status='accepted' then
      if p_approve or p_revision is not null then raise exception 'Accepted offer cannot be repriced' using errcode='23505'; end if;
      perform ops.require_staff('quotes.manage');
      perform 1 from app.invoices where quote_id=previous.id for update;
    end if;
  end if;
  if draft.id is not null and not p_prepare_only and p_approve then
    raise exception 'Review the prepared quotation before publishing' using errcode='40001';
  end if;
  if p_revision is not null and
    (coalesce(draft.id,previous.id) is distinct from p_revision or
     coalesce(draft.version,previous.version) is distinct from p_revision_version or
     (draft.id is null and previous.status not in ('quotation_published','published'))) then
    raise exception 'VERSION_CONFLICT' using errcode='40001';
  end if;
  if p_approve and (draft.id is not null or previous.status in ('quotation_published','published')) and p_revision is null then
    raise exception 'VERSION_CONFLICT' using errcode='40001';
  end if;
  if previous.status in ('quotation_published','published') and
    (p_availability<>'available' or (p_approve and not p_prepare_only)) then
    if p_revision is null then raise exception 'VERSION_CONFLICT' using errcode='40001'; end if;
    perform public.billing_command('quote.supersede',previous.id,jsonb_build_object('expectedVersion',previous.version),gen_random_uuid());
    revised_quote:=previous.id;
  elsif previous.status in ('quotation_published','published') then
    revised_quote:=previous.id;
  end if;

  insert into ops.express_service_decisions(screening_id,availability,decided_by)
    values(p_screening,p_availability,actor)
    on conflict(screening_id) do update set availability=excluded.availability,decided_by=actor,decided_at=clock_timestamp();

  if p_approve then
    if (not p_prepare_only and not coalesce(p_token_hash~'^[0-9a-f]{64}$',false)) or coalesce(cardinality(p_services),0) not between 1 and 3 then
      raise exception 'Select one active base service and any agreed additional services' using errcode='22023';
    end if;
    perform 1 from app.service_catalog where id=any(p_services) and active order by id for share;
    get diagnostics item_count=row_count;
    select code into selected_code from app.service_catalog where id=any(p_services) and active and kind='base';
    if item_count<>cardinality(p_services) or selected_code is null
      or (select count(*) from app.service_catalog where id=any(p_services) and active and kind='base')<>1 then
      raise exception 'Select one active base service and distinct additional services' using errcode='22023';
    end if;
    expected_code:=ops.screening_base_service(screening.housing_type,screening.bedrooms);
    if selected_code is distinct from expected_code and (override_reason is null or length(override_reason)>300) then
      raise exception 'Record why this base service was selected' using errcode='22023';
    end if;
    if selected_code is not distinct from expected_code then override_reason:=null; end if;
    if p_discount_kind is null or p_discount_value is null or length(coalesce(discount_reason,''))>300
      or not ((p_discount_kind='none' and p_discount_value=0 and discount_reason is null)
        or (p_discount_kind='fixed' and p_discount_value between 1 and 100000000 and discount_reason is not null)
        or (p_discount_kind='percent' and p_discount_value between 1 and 9999 and discount_reason is not null)) then
      raise exception 'Enter a valid discount and its reason' using errcode='22023';
    end if;
    if housing.id is null then
      if screening.status in ('submitted','needs_clarification') then
        perform public.admin_command('screening.begin',p_screening,jsonb_build_object('expectedVersion',screening.version),gen_random_uuid());
        select * into screening from app.screening_requests where id=p_screening;
      end if;
      if screening.status='in_review' then
        perform public.admin_command('screening.review',p_screening,jsonb_build_object('expectedVersion',screening.version,
          'outcome','case_ready','note','Reviewed for housing assistance service approval.'),gen_random_uuid());
        select * into screening from app.screening_requests where id=p_screening;
      end if;
      assignee:=case when ops.staff_eligible(screening.assigned_to,'cases.manage') then screening.assigned_to else actor end;
      result:=public.admin_command('case.create',p_screening,jsonb_build_object('expectedVersion',screening.version,
        'assigneeId',assignee,'reason','Opened for catalog housing assistance.'),gen_random_uuid());
      select * into strict housing from app.housing_cases where id=(result->>'id')::uuid;
    end if;
    if draft.id is null then
      insert into app.quotes(case_id,offer_kind,created_by) values(housing.id,'catalog',actor) returning id into quotation;
    else
      quotation:=draft.id;
      update app.quotes set version=version+1 where id=quotation;
      delete from app.quote_items where quote_id=quotation;
    end if;
    insert into app.quote_items(quote_id,service_id,service_code,label,kind,unit_cents)
      select quotation,id,code,label,kind,unit_cents from app.service_catalog where id=any(p_services);
    insert into ops.express_quote_prices(quote_id,revises_quote_id,entered_by,discount_kind,discount_value,discount_reason,
      screening_base_code,selected_base_code,service_override_reason)
      values(quotation,revised_quote,actor,p_discount_kind,p_discount_value,discount_reason,expected_code,selected_code,override_reason)
      on conflict(quote_id) do update set revises_quote_id=excluded.revises_quote_id,entered_by=excluded.entered_by,
        discount_kind=excluded.discount_kind,discount_value=excluded.discount_value,discount_reason=excluded.discount_reason,
        screening_base_code=excluded.screening_base_code,selected_base_code=excluded.selected_base_code,service_override_reason=excluded.service_override_reason;
    if p_prepare_only then
      select sum(line_cents) into original from app.quote_items where quote_id=quotation;
      update app.quotes set total_cents=original-ops.express_discount_amount(original,p_discount_kind,p_discount_value) where id=quotation;
    else
      perform public.approve_service_offer(quotation,1,gen_random_uuid(),p_token_hash);
    end if;
  end if;
  insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome,details)
    values(actor,'staff',case when p_approve and p_prepare_only then 'express.catalog_prepared'
      when p_approve then 'express.catalog_approved' else 'express.service_decision' end,
      'screening',p_screening,p_request,'success',jsonb_build_object('availability',p_availability,'quoteId',quotation,
      'previousQuoteId',revised_quote,'recommendedCode',expected_code,'selectedCode',selected_code,'overrideReason',override_reason));
  result:=jsonb_build_object('caseId',housing.id,'quoteId',quotation,'availability',p_availability);
  return ops.finish_actor_command('staff:'||actor,p_request,p_screening,result);
end
$$;

create or replace function ops.express_price_details(p_quote uuid) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object('original_cents',coalesce(ep.original_cents,d.original,q.total_cents),
    'discount_cents',coalesce(ep.discount_cents,d.original-q.total_cents,0),'approved_housing_type',
    (select label from app.quote_items where quote_id=q.id and kind='base'))
  from app.quotes q left join ops.express_quote_prices ep on ep.quote_id=q.id
  left join lateral (select sum(line_cents) as original from app.quote_items where quote_id=q.id and q.status in ('draft','quotation_published','quotation_withdrawn')) d on true
  where q.id=p_quote
$$;
drop trigger snapshot_express_quote_price on app.quotes;
create trigger snapshot_express_quote_price before update of status on app.quotes for each row
when (old.status in ('draft','quotation_published') and new.status='published') execute function ops.snapshot_express_quote_price();

create function ops.portal_quotation_price(p_quote uuid) returns jsonb
language sql stable security definer set search_path='' as $$
  select ops.express_price_details(q.id)
  from app.quotes q join app.housing_cases h on h.id=q.case_id
    join app.screening_requests s on s.id=h.screening_id join app.customers c on c.id=s.customer_id
    join auth.users u on u.id=c.auth_user_id
  where q.id=p_quote and q.status in ('quotation_published','quotation_withdrawn','published','superseded','accepted')
    and c.status='active' and u.id=ops.actor_id() and u.email_confirmed_at is not null and u.deleted_at is null
$$;
revoke all on function ops.portal_quotation_price(uuid) from public,anon,authenticated,service_role;
grant execute on function ops.portal_quotation_price(uuid) to phs_customer;

create or replace function public.portal_read(p_view text,p_id uuid default null) returns jsonb
language plpgsql stable security definer set search_path='' set jit=off as $$
declare
  result jsonb;
  case_row record;
  case_history jsonb;
  opportunities jsonb;
  quotes jsonb;
  invoices jsonb;
  can_progress boolean;
  outstanding boolean;
  settled boolean;
  catalog_processing boolean;
begin
  if p_view='invitation' then
    return (select jsonb_build_object('id',i.id,'expires_at',i.expires_at)
      from app.customer_invitations i where i.id=p_id and i.revoked_at is null and i.claimed_at is null and i.expires_at>now());
  end if;
  if not exists(select 1 from app.customers) then raise exception 'Customer access required' using errcode='42501'; end if;
  case p_view
    when 'summary' then
      result := jsonb_build_object(
        'screenings',(select coalesce(jsonb_agg(to_jsonb(s)),'[]') from (
          select id,reference,status,submitted_at from app.screening_requests order by submitted_at desc limit 50) s),
        'cases',(select coalesce(jsonb_agg(to_jsonb(c)),'[]') from (
          select id,reference,status,updated_at from app.housing_cases order by updated_at desc limit 50) c),
        'notifications',(select coalesce(jsonb_agg(to_jsonb(n)),'[]') from (
          select id,kind,entity_id,created_at,read_at from app.notifications order by created_at desc limit 50) n)
      );
    when 'case' then
      select id,reference,status,updated_at,next_step into case_row from app.housing_cases where id=p_id;
      if not found then raise exception 'Record unavailable' using errcode='P0002'; end if;

      select coalesce(jsonb_agg(jsonb_build_object('status',h.to_state,'at',h.created_at) order by h.created_at desc),'[]')
        into case_history from app.case_status_history h where h.case_id=p_id;
      select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'label',p.label,'city',p.city,'region',p.region,
        'bedrooms',p.bedrooms,'rent_cents',p.rent_cents,'deposit_cents',p.deposit_cents,'verified_at',m.verified_at)
        order by m.presented_at desc),'[]')
        into opportunities from app.housing_matches m join app.properties p on p.id=m.property_id
        where m.case_id=p_id and ops.portal_opportunity_current(m.id,m.case_id);
      select coalesce(jsonb_agg(jsonb_build_object('id',q.id,'status',q.status,'total_cents',q.total_cents)
        order by q.published_at desc),'[]')
        into quotes from app.quotes q where q.case_id=p_id;
      select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'number',i.invoice_number,'status',i.status)
        order by i.issued_at desc),'[]'),
        bool_or(i.status='paid' and ops.portal_opportunity_current(q.match_id,q.case_id)),
        bool_or(i.status<>'paid'),bool_or(i.status='paid'),bool_or(i.status='paid' and q.match_id is null)
        into invoices,can_progress,outstanding,settled,catalog_processing
        from app.invoices i join app.quotes q on q.id=i.quote_id where q.case_id=p_id;

      result := jsonb_build_object('id',case_row.id,'reference',case_row.reference,'status',case_row.status,'updated_at',case_row.updated_at,
        'next_step',case
          when case_row.status in ('completed','closed') then 'Contact the housing team for follow-up.'
          when can_progress then coalesce(case_row.next_step,'Contact the housing team for the next application steps.')
          when outstanding then 'See your invoice for the current balance.'
          when catalog_processing then 'The housing team can now process your paid housing assistance service.'
          when settled then 'Contact the housing team to review the current opportunity.'
          else 'The housing team will update this case after reviewing your options.' end,
        'history',case_history,'opportunities',opportunities,'quotes',quotes,'invoices',invoices);
    when 'quote' then
      if not exists(select 1 from app.quotes where id=p_id) then
        raise exception 'Record unavailable' using errcode='P0002';
      end if;
      select jsonb_build_object('id',q.id,'case_id',q.case_id,'status',q.status,'total_cents',q.total_cents,
        'version',q.version,'terms_version',q.terms_version,'terms_text',q.terms_text,'expires_at',q.expires_at,
        'can_accept',q.status='published' and q.expires_at>now() and ops.portal_service_quote_current(q.id,q.match_id,q.case_id),
        'invoice_id',(select i.id from app.invoices i where i.quote_id=q.id),
        'items',(select coalesce(jsonb_agg(jsonb_build_object('label',x.label,'line_cents',x.line_cents) order by x.kind desc,x.service_code),'[]')
          from app.quote_items x where x.quote_id=q.id))
        ||coalesce(ops.portal_quotation_price(q.id),'{}'::jsonb)
      into result from app.quotes q where q.id=p_id;
    when 'invoice' then
      if not exists(select 1 from app.invoices where id=p_id) then
        raise exception 'Record unavailable' using errcode='P0002';
      end if;
      select jsonb_build_object('id',i.id,'case_id',q.case_id,'number',i.invoice_number,'status',i.status,
        'total_cents',i.total_cents,'verified_cents',i.verified_cents,
        'payment_instructions',case when i.status<>'paid' and ops.portal_service_quote_current(q.id,q.match_id,q.case_id)
          then q.payment_instructions end,
        'items',(select coalesce(jsonb_agg(jsonb_build_object('label',x.label,'line_cents',x.line_cents) order by x.kind desc,x.service_code),'[]')
          from app.invoice_items x where x.invoice_id=i.id),
        'payments',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'amount_cents',p.amount_cents,'status',p.status,'received_at',p.received_at)
          order by p.received_at desc),'[]') from app.payments p where p.invoice_id=i.id))
      into result from app.invoices i join app.quotes q on q.id=i.quote_id where i.id=p_id;
    else raise exception 'Unknown portal view' using errcode='22023';
  end case;
  if result is null then raise exception 'Record unavailable' using errcode='P0002'; end if;
  return result;
end
$$;

create or replace function ops.express_progress(p_customer uuid default null,p_screening uuid default null)
returns table(screening_id uuid, reference text, screening_status text, submitted_at timestamptz,
  case_id uuid, quote_id uuid, invoice_id uuid, availability text, stage text, invitation text,
  expires_at timestamptz, total_cents bigint, verified_cents bigint, checkout_state text, payment_open boolean)
language sql stable set search_path='' as $$
  select r.id,r.reference,r.status,r.submitted_at,h.id,q.id,i.id,
    case when d0.screening_id is not null and (q.id is null or q.offer_kind='catalog') then d0.availability
      when e.availability='available' and not ops.property_is_available(e.property_id) then 'awaiting_availability'
      when e.availability is not null then e.availability
      when q.id is not null and ops.service_opportunity_current(q.id) then 'available' else 'pending_review' end,
    case when i.id is not null and i.verified_cents>=i.total_cents then 'paid'
      when i.id is not null and i.verified_cents>0 then 'partially_paid'
      when r.status in ('closed','withdrawn') or h.status='closed' or q.status in ('superseded','quotation_withdrawn') then 'cancelled'
      when q.id is not null and (q.status='expired' or (q.status='published' and q.expires_at<=now())) then 'expired'
      when q.offer_kind='catalog' and i.id is not null and i.verified_cents=0 and q.expires_at<=now() then 'expired'
      when i.id is not null then 'awaiting_payment'
      when q.status='published' then 'approved'
      when q.status='quotation_published' then 'quotation_published'
      when q.status='draft' and d0.availability='available' then 'prepared'
      when d0.screening_id is not null and (q.id is null or q.offer_kind='catalog') then d0.availability
      when e.availability='unavailable' then 'unavailable'
      when e.availability='awaiting_availability' or (e.availability='available' and not ops.property_is_available(e.property_id)) then 'awaiting_availability'
      when e.availability='available' then 'available' else 'pending_review' end,
    case when c.auth_user_id is not null and c.status='active' then 'activated'
      when d.state='provider_accepted' and d.expires_at<=now() then 'expired'
      when d.revoked_at is not null then 'revoked'
      when d.state='sending' and d.created_at<=now()-interval '5 minutes' and d.invitation_id is not null then 'submission_unknown'
      when d.state='sending' and d.created_at<=now()-interval '5 minutes' then 'failed'
      else coalesce(d.state,'not_invited') end,
    q.expires_at,coalesce(i.total_cents,q.total_cents),coalesce(i.verified_cents,0),checkout.state,
    coalesce(h.status not in ('closed','completed') and ops.service_opportunity_current(q.id)
      and ((q.status='published' and q.expires_at>now()) or (q.status='accepted' and i.verified_cents<i.total_cents
          and (q.offer_kind<>'catalog' or q.expires_at>now() or (i.verified_cents>0 and i.verified_cents>=o0.deposit_cents)))),false)
  from app.screening_requests r join app.customers c on c.id=r.customer_id
  left join app.housing_cases h on h.screening_id=r.id
  left join ops.express_review e on e.screening_id=r.id
  left join ops.express_service_decisions d0 on d0.screening_id=r.id
  left join lateral (select q0.* from app.quotes q0 left join ops.service_offers o on o.quote_id=q0.id
    left join ops.express_quote_prices ep on ep.quote_id=q0.id
    where q0.case_id=h.id and (o.quote_id is not null or q0.status in ('quotation_published','quotation_withdrawn') or (q0.offer_kind='catalog' and q0.status='draft'
      and (p_customer is null or (d0.availability='available' and h.status not in ('closed','completed')
        and r.status not in ('closed','withdrawn')))))
    order by (case when q0.status='accepted' then 0
      when q0.status='draft' and p_customer is null then 1
      when q0.status='published' and q0.expires_at>now() then 2
      when q0.status='quotation_published' then 3
      when q0.status='draft' then 4 else 5 end),
      coalesce(ep.published_at,o.approved_at,q0.published_at,q0.created_at) desc,q0.id limit 1) q on true
  left join ops.service_offers o0 on o0.quote_id=q.id
  left join app.invoices i on i.quote_id=q.id
  left join lateral (select a.state from ops.stripe_checkouts a where a.invoice_id=i.id order by a.created_at desc,a.id desc limit 1) checkout on true
  left join lateral (select x.*, a.expires_at,a.revoked_at from ops.customer_invitation_dispatches x
    left join app.customer_invitations a on a.id=x.invitation_id
    where x.customer_id=c.id and x.case_id=h.id order by x.created_at desc,x.id desc limit 1) d on true
  where (p_screening is null or r.id=p_screening) and
    ((p_customer is not null and r.customer_id=p_customer) or (p_customer is null and ops.screening_visible(r.id)
      and (h.id is null or ops.case_visible(h.id))))
$$;

create or replace function public.express_customer_summary() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare item jsonb; payment text;
begin
  item:=ops.express_customer_summary();
  if item is null then return null; end if;
  payment:=case item->>'stage' when 'paid' then 'paid' when 'partially_paid' then 'partially_paid'
    when 'cancelled' then 'cancelled' when 'expired' then 'expired'
    when 'prepared' then 'pending_configuration' when 'quotation_published' then 'pending_configuration' when 'approved' then 'unpaid' when 'awaiting_payment' then 'unpaid' else 'pending' end;
  return item||jsonb_build_object('payment_status',payment)
    ||coalesce(ops.express_price_details((item->>'quote_id')::uuid),'{}');
end
$$;

create or replace function public.billing_list(p_kind text,p_id uuid default null,p_after uuid default null,p_limit integer default 25) returns jsonb
language plpgsql stable security definer set search_path='' set jit=off as $$
declare result jsonb;
begin
  perform ops.validate_page(null,null,p_limit);
  if p_kind='quotes' then
    perform ops.require_staff('quotes.manage');
    select coalesce(jsonb_agg(to_jsonb(q) order by q.id),'[]') into result from (
      select q.id,q.case_id,q.match_id,q.offer_kind,q.status,ops.quotation_publishable(q.id) as publication_eligible,q.version,q.total_cents,q.terms_version,q.expires_at,
        to_jsonb(ops.express_approval_blockers()) as approval_blockers,
        c.reference as case_reference,coalesce(p.label,'Catalog housing assistance') as opportunity,
        case when q.match_id is null then ops.catalog_quote_available(q.id) else ops.match_is_eligible(q.match_id,q.case_id) end as eligible
      from app.quotes q join app.housing_cases c on c.id=q.case_id
      left join app.housing_matches m on m.id=q.match_id left join app.properties p on p.id=m.property_id
      where (p_id is null or q.case_id=p_id) and (p_after is null or q.id>p_after)
      order by q.id limit p_limit+1
    ) q;
  elsif p_kind='invoices' then
    if not (ops.has_permission('quotes.manage') or ops.has_permission('payments.record') or ops.has_permission('payments.verify')) then
      raise exception 'Staff permission or MFA required' using errcode='42501'; end if;
    select coalesce(jsonb_agg(to_jsonb(i) order by i.id),'[]') into result from (
      select i.id,i.invoice_number,i.quote_id,i.status,i.total_cents,i.verified_cents,i.issued_at,
        q.case_id,q.manual_method
      from app.invoices i join app.quotes q on q.id=i.quote_id
      where (p_id is null or q.case_id=p_id) and (p_after is null or i.id>p_after)
      order by i.id limit p_limit+1
    ) i;
  elsif p_kind='payments' then
    if not (ops.has_permission('payments.record') or ops.has_permission('payments.verify')) then
      raise exception 'Staff permission or MFA required' using errcode='42501'; end if;
    select coalesce(jsonb_agg(to_jsonb(p) order by p.id),'[]') into result from (
      select p.id,p.invoice_id,i.invoice_number,p.method,p.evidence_ref,p.amount_cents,p.status,p.received_at,
        p.recorder_id=ops.actor_id() as recorded_by_you
      from app.payments p join app.invoices i on i.id=p.invoice_id
      where (p_id is null or p.invoice_id=p_id) and (p_after is null or p.id>p_after)
      order by p.id limit p_limit+1
    ) p;
  elsif p_kind='catalog' then
    if not (ops.has_permission('catalog.manage') or ops.has_permission('quotes.manage')) then
      raise exception 'Staff permission or MFA required' using errcode='42501'; end if;
    select coalesce(jsonb_agg(to_jsonb(s) order by s.id),'[]') into result from (
      select id,code,label,kind,unit_cents,active,updated_at from app.service_catalog
      where (p_after is null or id>p_after) and (active or ops.has_permission('catalog.manage'))
      order by id limit p_limit+1
    ) s;
  else raise exception 'Unknown billing list' using errcode='22023'; end if;
  return jsonb_build_object('items',case when jsonb_array_length(result)>p_limit then result-p_limit else result end,
    'nextCursor',case when jsonb_array_length(result)>p_limit then result->(p_limit-1)->>'id' end);
end
$$;

create or replace function public.customer_activation_destination() returns jsonb
language sql stable security definer set search_path='' as $$
  select jsonb_build_object('caseId',h.id,'quoteId',
    (select q.id from app.quotes q left join ops.service_offers o on o.quote_id=q.id
      where q.case_id=h.id and (q.status='quotation_published' or
        (o.customer_id=c.id and q.status='published' and q.expires_at>now() and ops.service_opportunity_current(q.id)))
      order by (q.status='published') desc,q.published_at desc,q.id limit 1))
  from app.customers c join auth.users u on u.id=c.auth_user_id
  join lateral (
    select d.case_id from app.customer_invitations i join ops.customer_invitation_dispatches d on d.invitation_id=i.id
    where i.customer_id=c.id and i.expected_user_id=u.id and i.claimed_at is not null and d.state='provider_accepted'
    order by i.claimed_at desc,i.id limit 1
  ) invitation on true
  join app.housing_cases h on h.id=invitation.case_id
  join app.screening_requests s on s.id=h.screening_id and s.customer_id=c.id
  where u.id=ops.actor_id() and u.email_confirmed_at is not null and u.deleted_at is null and c.status='active'
$$;

commit;

begin;
set local lock_timeout='5s';

alter table app.quotes alter column match_id drop not null;
alter table app.quotes add column offer_kind text not null default 'property_linked';
alter table app.quotes add constraint quotes_offer_kind_match_check check (
  (offer_kind='property_linked' and match_id is not null) or (offer_kind='catalog' and match_id is null)
);

create table ops.express_service_decisions (
  screening_id uuid primary key references app.screening_requests(id),
  availability text not null check (availability in ('pending_review','available','unavailable')),
  decided_by uuid not null references app.profiles(user_id),
  decided_at timestamptz not null default clock_timestamp()
);
alter table ops.express_service_decisions enable row level security;
alter table ops.express_service_decisions force row level security;
revoke all on ops.express_service_decisions from public,anon,authenticated,service_role;

alter table ops.express_quote_prices add column screening_base_code text,
  add column selected_base_code text,
  add column service_override_reason text check (length(service_override_reason) between 1 and 300);
alter table ops.express_quote_prices add constraint express_service_override_check check (
  selected_base_code is null or (service_override_reason is not null)=(screening_base_code is distinct from selected_base_code)
);

create function ops.catalog_quote_available(p_quote uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select exists (
    select 1 from app.quotes q join app.housing_cases h on h.id=q.case_id
    join app.screening_requests s on s.id=h.screening_id
    join ops.express_service_decisions d on d.screening_id=s.id
    where q.id=p_quote and q.offer_kind='catalog' and d.availability='available'
      and h.status not in ('closed','completed') and s.status not in ('closed','withdrawn')
  )
$$;
revoke all on function ops.catalog_quote_available(uuid) from public,anon,authenticated,service_role;
grant execute on function ops.catalog_quote_available(uuid) to phs_staff;

-- This guard is used only for service payment or acceptance. Rental application eligibility
-- still uses the separate property-linked checks.
create function ops.portal_service_quote_current(p_quote uuid,p_match uuid,p_case uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select case when p_match is not null then ops.portal_opportunity_current(p_match,p_case)
    else exists(
      select 1 from app.quotes q join app.housing_cases h on h.id=q.case_id
      join app.screening_requests s on s.id=h.screening_id join app.customers c on c.id=s.customer_id
      join auth.users u on u.id=c.auth_user_id join ops.service_offers o on o.quote_id=q.id and o.customer_id=c.id
      left join app.invoices i on i.quote_id=q.id
      where q.id=p_quote and h.id=p_case and c.status='active' and u.id=ops.actor_id()
        and u.email_confirmed_at is not null and u.deleted_at is null and ops.catalog_quote_available(q.id)
        and (q.expires_at>now() or (q.status='accepted' and i.verified_cents>0 and i.verified_cents>=o.deposit_cents))
    ) end
$$;
revoke all on function ops.portal_service_quote_current(uuid,uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function ops.portal_service_quote_current(uuid,uuid,uuid) to phs_customer;

create function ops.catalog_billing_ready(p_policy jsonb) returns boolean
language sql immutable set search_path='' as $$
  select coalesce(jsonb_typeof(p_policy->'refundTerms')='string'
    and length(btrim(p_policy->>'refundTerms')) between 1 and 12000,false)
$$;
revoke all on function ops.catalog_billing_ready(jsonb) from public,anon,authenticated,service_role;
grant execute on function ops.catalog_billing_ready(jsonb) to phs_staff;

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
        if q.status<>'draft' or not (case when q.offer_kind='catalog' then ops.catalog_quote_available(q.id)
          else ops.match_is_eligible(q.match_id,q.case_id) end)
          or not exists(select 1 from app.housing_cases c where c.id=q.case_id and c.status in ('open','searching','matched')) then
          raise exception 'Quote or opportunity unavailable' using errcode='23514'; end if;
        select value into policy from app.business_settings where code='billing_policy';
        select (value::text)::integer into days from app.business_settings where code='quote_valid_days';
        if policy is null or days is null then raise exception 'Approved billing policy required' using errcode='23514'; end if;
        if q.offer_kind='catalog' and not ops.catalog_billing_ready(policy) then
          raise exception 'Approved refund conditions required' using errcode='23514'; end if;
        update app.quote_items x set unit_cents=s.unit_cents,label=s.label
          from app.service_catalog s where x.quote_id=target and s.id=x.service_id and s.active;
        get diagnostics selected=row_count;
        if selected<>(select count(*) from app.quote_items x where x.quote_id=target) then
          raise exception 'Quote contains a retired service' using errcode='23514'; end if;
        select sum(line_cents) into total from app.quote_items x where x.quote_id=target;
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

create or replace function public.billing_list(p_kind text,p_id uuid default null,p_after uuid default null,p_limit integer default 25) returns jsonb
language plpgsql stable security definer set search_path='' set jit=off as $$
declare result jsonb;
begin
  perform ops.validate_page(null,null,p_limit);
  if p_kind='quotes' then
    perform ops.require_staff('quotes.manage');
    select coalesce(jsonb_agg(to_jsonb(q) order by q.id),'[]') into result from (
      select q.id,q.case_id,q.match_id,q.status,q.version,q.total_cents,q.terms_version,q.expires_at,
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

create or replace function public.accept_quote(p_quote uuid,p_expected_version integer,p_terms_version text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  actor uuid := ops.actor_id();
  target_case uuid;
  q app.quotes%rowtype;
  invoice uuid;
  correlation uuid := gen_random_uuid();
begin
  select c.id into target_case from app.quotes x join app.housing_cases c on c.id=x.case_id
    join app.screening_requests s on s.id=c.screening_id join app.customers customer on customer.id=s.customer_id
    where x.id=p_quote and customer.auth_user_id=actor and customer.status='active' and x.status in ('published','accepted')
    for share of customer for update of c;
  if target_case is null then raise exception 'Quote unavailable' using errcode='P0002'; end if;
  select * into strict q from app.quotes where id=p_quote for update;
  if q.status='accepted' and q.accepted_by=actor and p_expected_version=q.version-1 and p_terms_version=q.terms_version then
    select id into strict invoice from app.invoices where quote_id=q.id;
    return jsonb_build_object('invoiceId',invoice);
  end if;
  if q.version is distinct from p_expected_version or q.terms_version is distinct from p_terms_version then
    raise exception 'VERSION_CONFLICT' using errcode='40001'; end if;
  perform 1 from app.housing_matches m join app.properties p on p.id=m.property_id
    join app.landlords l on l.id=p.landlord_id where m.id=q.match_id for share of m,p,l;
  if q.status<>'published' or q.expires_at<=now() or not ops.portal_service_quote_current(q.id,q.match_id,q.case_id) then
    raise exception 'Quote or opportunity unavailable' using errcode='23514'; end if;
  update app.quotes set status='accepted',accepted_by=actor,accepted_at=now(),version=version+1 where id=q.id;
  insert into app.invoices(quote_id,total_cents) values(q.id,q.total_cents) returning id into invoice;
  insert into app.invoice_items(invoice_id,service_code,label,kind,quantity,unit_cents)
    select invoice,service_code,label,kind,quantity,unit_cents from app.quote_items where quote_id=q.id;
  insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome)
    values(actor,'customer','quote.accepted','quote',q.id,correlation,'success');
  return jsonb_build_object('invoiceId',invoice);
end
$$;

create or replace function ops.service_opportunity_current(p_quote uuid) returns boolean
language sql stable set search_path='' as $$
  select exists (
    select 1 from ops.service_offers o join app.quotes q on q.id=o.quote_id
    join app.housing_cases h on h.id=q.case_id
    join app.screening_requests s on s.id=h.screening_id and s.customer_id=o.customer_id
    join app.customers c on c.id=s.customer_id
    left join app.housing_matches m on m.id=q.match_id and m.case_id=h.id
    left join app.properties p on p.id=m.property_id left join app.landlords l on l.id=p.landlord_id
    where q.id=p_quote and c.status='active' and h.status not in ('completed','closed')
      and (case when q.offer_kind='catalog' then ops.catalog_quote_available(q.id) else
      m.state in ('verified','presented') and m.verified_at>=p.verified_at
      and p.state='verified' and p.valid_until>now() and l.state='active' and p.verified_at>=l.verified_at
      and ops.express_match_enabled(s.id,m.property_id) end)
  )
$$;

create or replace function public.offer_invitation_current(p_dispatch uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select (select enabled from ops.offer_invitation_policy) and exists(
    select 1 from ops.service_offer_invitation_jobs j join ops.service_offers o on o.quote_id=j.quote_id
    join app.quotes q on q.id=o.quote_id join app.customers c on c.id=o.customer_id
    join app.housing_cases h on h.id=q.case_id
    join app.screening_requests s on s.id=h.screening_id and s.customer_id=c.id
    left join app.housing_matches m on m.id=q.match_id and m.case_id=h.id
    left join app.properties p on p.id=m.property_id left join app.landlords l on l.id=p.landlord_id
    join ops.customer_invitation_dispatches d on d.id=j.dispatch_id
    where d.id=p_dispatch and d.state='sending' and j.state='review_required' and j.decision='sending'
      and q.status='published' and q.expires_at>now()
      and c.email=j.authorized_destination and c.email=d.destination and c.status='provisional' and c.auth_user_id is null
      and ops.staff_eligible(o.approved_by,'customers.invite')
      and h.status not in ('closed','completed') and (h.assigned_to=o.approved_by or ops.staff_eligible(o.approved_by,'scope.all'))
      and (case when q.offer_kind='catalog' then ops.catalog_quote_available(q.id) else
      m.state in ('verified','presented') and m.verified_at>=p.verified_at
      and p.state='verified' and p.valid_until>now() and l.state='active' and p.verified_at>=l.verified_at end))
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
      when r.status in ('closed','withdrawn') or h.status='closed' or q.status='superseded' then 'cancelled'
      when q.id is not null and (q.status='expired' or (q.status='published' and q.expires_at<=now())) then 'expired'
      when q.offer_kind='catalog' and i.id is not null and i.verified_cents=0 and q.expires_at<=now() then 'expired'
      when i.id is not null then 'awaiting_payment'
      when q.status='published' then 'approved'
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
  left join lateral (select q0.* from app.quotes q0 join ops.service_offers o on o.quote_id=q0.id
    left join ops.express_quote_prices ep on ep.quote_id=q0.id
    where q0.case_id=h.id
    order by (q0.status<>'superseded') desc,coalesce(ep.published_at,o.approved_at) desc,q0.id limit 1) q on true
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

create or replace function ops.express_staff_details(p_screening uuid) returns jsonb
language sql stable set search_path='' as $$
  select to_jsonb(progress) || jsonb_build_object(
    'customer_id',r.customer_id,'screening_version',r.version,'housing_type',r.housing_type,'bedrooms',r.bedrooms,
    'budget_cents',r.budget_cents,'city_or_area',r.city_or_area,'region',r.state,'move_timeframe',r.move_timeframe,
    'desired_move_on',r.desired_move_on,'prior_evictions',r.prior_evictions,'verifiable_income',r.verifiable_income,
    'funds_status',r.funds_status,'notes',r.notes,'base_code',ops.screening_base_service(r.housing_type,r.bedrooms),
    'offer_kind',q.offer_kind,'service_override_reason',ep.service_override_reason,'quote_version',q.version,'quote_status',q.status,'property_id',coalesce(m.property_id,e.property_id),
    'availability_confirmed_at',coalesce(d0.decided_at,e.confirmed_at),'availability_checked_by',reviewer.display_name,
    'discount_kind',ep.discount_kind,'discount_value',ep.discount_value,'discount_reason',ep.discount_reason,
    'discount_entered_by',pricer.display_name,'discount_published_at',ep.published_at,
    'services',(select coalesce(jsonb_agg(jsonb_build_object('id',service_id,'label',label,'kind',kind,'cents',line_cents)
      order by kind desc,label),'[]') from app.quote_items where quote_id=q.id)
    ) || coalesce(ops.express_price_details(q.id),'{}')
  from ops.express_progress(null,p_screening) progress
  join app.screening_requests r on r.id=progress.screening_id
  left join app.quotes q on q.id=progress.quote_id
  left join ops.express_review e on e.screening_id=r.id
  left join ops.express_service_decisions d0 on d0.screening_id=r.id and (q.id is null or q.offer_kind='catalog')
  left join app.profiles reviewer on reviewer.user_id=coalesce(d0.decided_by,e.checked_by)
  left join app.housing_matches m on m.id=q.match_id
  left join ops.express_quote_prices ep on ep.quote_id=q.id
  left join app.profiles pricer on pricer.user_id=ep.entered_by
$$;

create or replace function public.express_price_review(p_screening uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare baseline jsonb;
begin
  if p_screening is null then raise exception 'Screening unavailable' using errcode='P0002'; end if;
  baseline:=public.express_operations(p_screening);
  return baseline||jsonb_build_object('approvalReady',coalesce((baseline->>'approvalReady')::boolean,false)
    and ops.catalog_billing_ready((select value from app.business_settings where code='billing_policy')),'row',ops.express_staff_details(p_screening),
    'services',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'label',label,'code',code,'kind',kind,'cents',unit_cents)
      order by kind desc,unit_cents,label),'[]') from app.service_catalog where active));
end
$$;

create or replace function public.service_invoice_details(p_invoice uuid) returns jsonb
language sql stable security definer set search_path='' as $$
  select data.details||jsonb_build_object('paymentOpen',i.status<>'paid' and ops.service_opportunity_current(i.quote_id)
    and (q.offer_kind<>'catalog' or ops.portal_service_quote_current(q.id,q.match_id,q.case_id)))
  from (select ops.service_invoice_details(p_invoice) as details) data
  join app.invoices i on i.id=p_invoice join app.quotes q on q.id=i.quote_id where data.details is not null
$$;

create function public.express_catalog_command(
  p_screening uuid,p_version integer,p_request uuid,p_availability text,p_approve boolean default false,
  p_services uuid[] default '{}',p_token_hash text default null,p_override_reason text default null,
  p_discount_kind text default 'none',p_discount_value integer default 0,p_discount_reason text default null,
  p_revision uuid default null,p_revision_version integer default null
) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  actor uuid:=ops.actor_id();
  screening app.screening_requests%rowtype;
  housing app.housing_cases%rowtype;
  previous app.quotes%rowtype;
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
    p_availability,p_approve,p_services,p_token_hash,override_reason,p_discount_kind,p_discount_value,discount_reason,p_revision,p_revision_version));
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
    select * into previous from app.quotes where case_id=housing.id and status in ('published','accepted') for update;
    if previous.offer_kind='property_linked' then
      raise exception 'Manage the existing property-linked quotation from Quotations' using errcode='23505';
    end if;
    if previous.status='accepted' then
      if p_approve or p_revision is not null then raise exception 'Accepted offer cannot be repriced' using errcode='23505'; end if;
      perform ops.require_staff('quotes.manage');
      perform 1 from app.invoices where quote_id=previous.id for update;
    end if;
  end if;
  if p_revision is not null and (previous.id is distinct from p_revision or previous.status is distinct from 'published'
      or previous.version is distinct from p_revision_version) then
    raise exception 'VERSION_CONFLICT' using errcode='40001';
  end if;
  if previous.status='published' and (p_approve or p_availability<>'available') then
    if p_revision is null then raise exception 'VERSION_CONFLICT' using errcode='40001'; end if;
    perform public.billing_command('quote.supersede',previous.id,jsonb_build_object('expectedVersion',previous.version),gen_random_uuid());
    revised_quote:=previous.id;
  end if;

  insert into ops.express_service_decisions(screening_id,availability,decided_by)
    values(p_screening,p_availability,actor)
    on conflict(screening_id) do update set availability=excluded.availability,decided_by=actor,decided_at=clock_timestamp();

  if p_approve then
    if not coalesce(p_token_hash~'^[0-9a-f]{64}$',false) or coalesce(cardinality(p_services),0) not between 1 and 3 then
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
    insert into app.quotes(case_id,offer_kind,created_by) values(housing.id,'catalog',actor) returning id into quotation;
    insert into app.quote_items(quote_id,service_id,service_code,label,kind,unit_cents)
      select quotation,id,code,label,kind,unit_cents from app.service_catalog where id=any(p_services);
    insert into ops.express_quote_prices(quote_id,revises_quote_id,entered_by,discount_kind,discount_value,discount_reason,
      screening_base_code,selected_base_code,service_override_reason)
      values(quotation,revised_quote,actor,p_discount_kind,p_discount_value,discount_reason,expected_code,selected_code,override_reason);
    perform public.approve_service_offer(quotation,1,gen_random_uuid(),p_token_hash);
  end if;
  insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome,details)
    values(actor,'staff',case when p_approve then 'express.catalog_approved' else 'express.service_decision' end,
      'screening',p_screening,p_request,'success',jsonb_build_object('availability',p_availability,'quoteId',quotation,
      'previousQuoteId',revised_quote,'recommendedCode',expected_code,'selectedCode',selected_code,'overrideReason',override_reason));
  result:=jsonb_build_object('caseId',housing.id,'quoteId',quotation,'availability',p_availability);
  return ops.finish_actor_command('staff:'||actor,p_request,p_screening,result);
end
$$;
revoke all on function public.express_catalog_command(uuid,integer,uuid,text,boolean,uuid[],text,text,text,integer,text,uuid,integer) from public,anon,authenticated,service_role;
grant execute on function public.express_catalog_command(uuid,integer,uuid,text,boolean,uuid[],text,text,text,integer,text,uuid,integer) to authenticated;

commit;

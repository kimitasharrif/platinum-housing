begin;
set local lock_timeout='5s';

-- Manual collection is optional. A method and its instructions form a pair.
alter table app.quotes drop constraint quotes_publication_check;
alter table app.quotes add constraint quotes_publication_check check (
  (manual_method is null)=(payment_instructions is null) and (
    status='draft' or
    (status in ('quotation_published','quotation_withdrawn') and published_at is not null and total_cents>0
      and terms_version is null and terms_text is null and manual_method is null and expires_at is null) or
    (status in ('published','accepted','superseded') and terms_version is not null and terms_text is not null
      and total_cents>0 and published_at is not null and expires_at>published_at)
  )
);
alter table app.business_settings drop constraint business_settings_check;
alter table app.business_settings add constraint business_settings_check check (
  case when code='billing_policy' then
    coalesce(jsonb_typeof(value)='object'
      and value->>'termsVersion' ~ '^[A-Za-z0-9._-]{1,64}$'
      and char_length(btrim(value->>'termsText')) between 1 and 12000
      and (((value->>'manualMethod') is null and (value->>'paymentInstructions') is null)
        or coalesce(value->>'manualMethod' ~ '^[a-z][a-z0-9_]{1,39}$'
          and char_length(btrim(value->>'paymentInstructions')) between 1 and 2000,false)),false)
  when jsonb_typeof(value)='number' and value::text ~ '^[0-9]{1,2}$' then
    (code='quote_valid_days' and (value::text)::integer between 1 and 30)
    or (code='screening_follow_up_days' and (value::text)::integer between 1 and 14)
  else false end
);

create function ops.online_checkout_ready(p_terms text,p_live boolean) returns boolean
language sql stable security definer set search_path='' as $$
  select case when p_live then exists(select 1 from ops.stripe_live_configuration
    where checkout_enabled and account_id is not null and approved_terms_version=p_terms)
  else exists(select 1 from ops.stripe_sandbox_configuration where enabled and account_id is not null) end
$$;
revoke all on function ops.online_checkout_ready(text,boolean) from public,anon,authenticated,service_role;

create function ops.quote_payment_method_ready(p_quote uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select exists(select 1 from app.quotes q where q.id=p_quote
    and (q.manual_method is not null or (exists(select 1 from ops.service_offers o where o.quote_id=q.id)
      and (ops.online_checkout_ready(q.terms_version,true) or ops.online_checkout_ready(q.terms_version,false)))))
$$;
revoke all on function ops.quote_payment_method_ready(uuid) from public,anon,authenticated,service_role;
grant execute on function ops.quote_payment_method_ready(uuid) to phs_customer;

create or replace function public.service_offer_settings() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  perform ops.staff_management_actor();
  perform ops.require_staff('settings.manage');
  return (select jsonb_build_object('revision',ops.service_offer_settings_revision(),'enabled',p.enabled,
    'validityHours',p.validity_hours,'depositKind',p.deposit_kind,'depositValue',p.deposit_value,
    'termsVersion',p.terms_version,'billing',b.value,'blockers',to_jsonb(ops.express_approval_blockers()),
    'onlineOnlySupported',true,
    'liveCheckoutEnabled',coalesce((select checkout_enabled from ops.stripe_live_configuration),false))
    from ops.service_offer_policy p left join app.business_settings b on b.code='billing_policy' where p.singleton);
end
$$;

create or replace function public.approve_service_offer_settings(
  p_policy jsonb,p_enable boolean,p_confirmed boolean,p_expected_revision text,p_request uuid
) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  actor uuid:=ops.staff_management_actor();
  prior jsonb;
  result jsonb;
  enabled_before boolean;
  normalized jsonb;
begin
  perform ops.require_staff('settings.manage');
  if p_confirmed is distinct from true or p_enable is null or p_expected_revision is null or p_request is null then
    raise exception 'Confirm the billing terms, refund conditions and payment policy before saving' using errcode='22023';
  end if;
  if jsonb_typeof(p_policy) is distinct from 'object' or octet_length(p_policy::text)>110000
    or (p_policy-array['termsVersion','termsText','refundTerms','manualMethod','paymentInstructions'])<>'{}'::jsonb
    or exists(select 1 from unnest(array['termsVersion','termsText','refundTerms','manualMethod','paymentInstructions']) k
      where jsonb_typeof(p_policy->k) is distinct from 'string'
        and not (k in ('manualMethod','paymentInstructions') and coalesce(jsonb_typeof(p_policy->k),'null')='null')) then
    raise exception 'Supply the terms version, service terms, refund conditions and manual payment instructions' using errcode='22023';
  end if;
  normalized:=jsonb_build_object(
    'termsVersion',btrim(p_policy->>'termsVersion'),'termsText',btrim(p_policy->>'termsText'),
    'refundTerms',btrim(p_policy->>'refundTerms'),'manualMethod',btrim(p_policy->>'manualMethod'),
    'paymentInstructions',btrim(p_policy->>'paymentInstructions')
  );
  if (normalized->>'termsVersion') !~ '^[A-Za-z0-9._-]{1,64}$'
    or length(normalized->>'termsText') not between 1 and 12000
    or not ops.catalog_billing_ready(normalized)
    or ((normalized->>'manualMethod') is null) <> ((normalized->>'paymentInstructions') is null)
    or ((normalized->>'manualMethod') is not null and
      ((normalized->>'manualMethod') !~ '^[a-z][a-z0-9_]{1,39}$'
       or length(normalized->>'paymentInstructions') not between 1 and 2000)) then
    raise exception 'Check the terms version, service terms, refund conditions and manual payment fields' using errcode='22023';
  end if;

  -- The same row is held for share during offer publication.
  select enabled into strict enabled_before from ops.service_offer_policy where singleton for update;
  prior:=ops.reserve_actor_command('staff:'||actor,p_request,
    jsonb_build_array('service_offer_policy',normalized,p_enable,p_expected_revision));
  if prior is not null then return prior; end if;
  if p_expected_revision is distinct from ops.service_offer_settings_revision() then
    raise exception 'Offer settings changed. Reload the policy and review it again' using errcode='40001';
  end if;
  perform ops.configure_billing_policy(normalized);
  update app.business_settings set edited_by=actor where code='billing_policy';
  update ops.service_offer_policy set terms_version=normalized->>'termsVersion',enabled=p_enable where singleton;
  insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,correlation_id,outcome,details)
    values(actor,'staff','settings.offer_policy_approved','settings',p_request,'success',
      jsonb_build_object('termsVersion',normalized->>'termsVersion','enabled',p_enable,'previouslyEnabled',enabled_before));
  result:=jsonb_build_object('enabled',p_enable,'termsVersion',normalized->>'termsVersion');
  return ops.finish_actor_command('staff:'||actor,p_request,null,result);
end
$$;

create or replace function ops.express_approval_blockers() returns text[]
language sql stable security definer set search_path='' as $$
  select array_remove(array[
    case when not coalesce(p.enabled,false) then 'offer_policy_disabled' end,
    case when b.value is null then 'billing_policy_missing' end,
    case when b.value is not null and (b.value->>'termsVersion') is distinct from p.terms_version
      then 'terms_version_mismatch' end,
    case when not ops.catalog_billing_ready(b.value) then 'refund_terms_missing' end,
    case when b.value is not null and b.value->>'manualMethod' is null
      and not (ops.online_checkout_ready(b.value->>'termsVersion',true) or ops.online_checkout_ready(b.value->>'termsVersion',false))
      then 'online_payment_not_ready' end
  ],null)
  from (values(true)) k(singleton)
  left join ops.service_offer_policy p using (singleton)
  left join app.business_settings b on b.code='billing_policy'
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
  if v_quote.manual_method is null and not (ops.online_checkout_ready(v_quote.terms_version,true)
      or ops.online_checkout_ready(v_quote.terms_version,false)) then
    raise exception 'An approved payment method is required' using errcode='23514';
  end if;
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
  if q.status<>'published' or q.expires_at<=now() or not ops.portal_service_quote_current(q.id,q.match_id,q.case_id)
    or not ops.quote_payment_method_ready(q.id) then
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
        'can_accept',q.status='published' and q.expires_at>now() and ops.portal_service_quote_current(q.id,q.match_id,q.case_id)
          and ops.quote_payment_method_ready(q.id),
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
        'issued_at',i.issued_at,'manual_method',q.manual_method,
        'payment_instructions',case when i.status<>'paid' and ops.portal_service_quote_current(q.id,q.match_id,q.case_id)
          then q.payment_instructions end,
        'items',(select coalesce(jsonb_agg(jsonb_build_object('label',x.label,'line_cents',x.line_cents) order by x.kind desc,x.service_code),'[]')
          from app.invoice_items x where x.invoice_id=i.id),
        'payments',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'amount_cents',p.amount_cents,'status',p.status,'received_at',p.received_at,
          'source',p.source,'reference',case when p.source='manual' then p.evidence_ref end)
          order by p.received_at desc),'[]') from app.payments p where p.invoice_id=i.id))
      into result from app.invoices i join app.quotes q on q.id=i.quote_id where i.id=p_id;
    else raise exception 'Unknown portal view' using errcode='22023';
  end case;
  if result is null then raise exception 'Record unavailable' using errcode='P0002'; end if;
  return result;
end
$$;

create or replace function public.service_invoice_details(p_invoice uuid) returns jsonb
language sql stable security definer set search_path='' as $$
  select data.details||jsonb_build_object('stripeLiveReady',ops.online_checkout_ready(q.terms_version,true),
      'stripeSandboxReady',ops.online_checkout_ready(q.terms_version,false),'paymentOpen',i.status<>'paid' and ops.service_opportunity_current(i.quote_id)
    and (q.offer_kind<>'catalog' or ops.portal_service_quote_current(q.id,q.match_id,q.case_id)))
  from (select ops.service_invoice_details(p_invoice) as details) data
  join app.invoices i on i.id=p_invoice join app.quotes q on q.id=i.quote_id where data.details is not null
$$;

create or replace function public.express_customer_summary() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare item jsonb; payment text;
begin
  item:=ops.express_customer_summary();
  if item is null then return null; end if;
  if item->>'quote_id' is not null and not ops.quote_payment_method_ready((item->>'quote_id')::uuid) then
    item:=item||jsonb_build_object('payment_open',false);
  end if;
  payment:=case item->>'stage' when 'paid' then 'paid' when 'partially_paid' then 'partially_paid'
    when 'cancelled' then 'cancelled' when 'expired' then 'expired'
    when 'prepared' then 'pending_configuration' when 'quotation_published' then 'pending_configuration' when 'approved' then 'unpaid' when 'awaiting_payment' then 'unpaid' else 'pending' end;
  return item||jsonb_build_object('payment_status',payment)
    ||coalesce(ops.express_price_details((item->>'quote_id')::uuid),'{}');
end
$$;

commit;

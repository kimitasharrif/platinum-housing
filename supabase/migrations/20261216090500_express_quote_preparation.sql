begin;
set local lock_timeout='5s';

create unique index quotes_catalog_draft_case_idx on app.quotes(case_id)
  where offer_kind='catalog' and status='draft';

alter function ops.express_approval_blockers() security definer;
grant execute on function ops.express_approval_blockers() to phs_staff;

create function ops.express_discount_amount(p_original bigint,p_kind text,p_value integer) returns bigint
language plpgsql immutable set search_path='' as $$
declare discount bigint;
begin
  discount:=case p_kind when 'fixed' then p_value
    when 'percent' then (p_original*p_value+5000)/10000 else 0 end;
  if p_original is null or p_original<50 or discount>p_original-50 or (p_kind<>'none' and discount<1) then
    raise exception 'Discount must leave a payable service fee of at least $0.50' using errcode='22023';
  end if;
  return discount;
end
$$;
revoke all on function ops.express_discount_amount(bigint,text,integer) from public,anon,authenticated,service_role;

create function ops.express_catalog_core(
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
    select * into previous from app.quotes where case_id=housing.id and status in ('published','accepted') for update;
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
     (draft.id is null and previous.status is distinct from 'published')) then
    raise exception 'VERSION_CONFLICT' using errcode='40001';
  end if;
  if p_approve and (draft.id is not null or previous.status='published') and p_revision is null then
    raise exception 'VERSION_CONFLICT' using errcode='40001';
  end if;
  if previous.status='published' and
    (p_availability<>'available' or (p_approve and not p_prepare_only)) then
    if p_revision is null then raise exception 'VERSION_CONFLICT' using errcode='40001'; end if;
    perform public.billing_command('quote.supersede',previous.id,jsonb_build_object('expectedVersion',previous.version),gen_random_uuid());
    revised_quote:=previous.id;
  elsif previous.status='published' then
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
revoke all on function ops.express_catalog_core(uuid,integer,uuid,text,boolean,uuid[],text,text,text,integer,text,uuid,integer,boolean)
  from public,anon,authenticated,service_role;

create or replace function public.express_catalog_command(
  p_screening uuid,p_version integer,p_request uuid,p_availability text,p_approve boolean default false,
  p_services uuid[] default '{}',p_token_hash text default null,p_override_reason text default null,
  p_discount_kind text default 'none',p_discount_value integer default 0,p_discount_reason text default null,
  p_revision uuid default null,p_revision_version integer default null
) returns jsonb language sql security definer set search_path='' as $$
  select ops.express_catalog_core(p_screening,p_version,p_request,p_availability,p_approve,p_services,p_token_hash,
    p_override_reason,p_discount_kind,p_discount_value,p_discount_reason,p_revision,p_revision_version,false)
$$;

create function public.express_prepare_catalog(
  p_screening uuid,p_version integer,p_request uuid,p_availability text,p_prepare boolean default false,
  p_services uuid[] default '{}',p_override_reason text default null,
  p_discount_kind text default 'none',p_discount_value integer default 0,p_discount_reason text default null,
  p_revision uuid default null,p_revision_version integer default null
) returns jsonb language sql security definer set search_path='' as $$
  select ops.express_catalog_core(p_screening,p_version,p_request,p_availability,p_prepare,p_services,null,
    p_override_reason,p_discount_kind,p_discount_value,p_discount_reason,p_revision,p_revision_version,true)
$$;
revoke all on function public.express_prepare_catalog(uuid,integer,uuid,text,boolean,uuid[],text,text,integer,text,uuid,integer)
  from public,anon,authenticated,service_role;
grant execute on function public.express_prepare_catalog(uuid,integer,uuid,text,boolean,uuid[],text,text,integer,text,uuid,integer)
  to authenticated;

-- Catalog drafts can only become payable through service-offer publication.
alter function public.billing_command(text,uuid,jsonb,uuid) set schema ops;
revoke all on function ops.billing_command(text,uuid,jsonb,uuid) from public,anon,authenticated,service_role;

create function public.billing_command(p_action text,p_id uuid,p_payload jsonb,p_key uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
begin
  if p_action='quote.publish' then
    perform ops.require_staff('quotes.manage');
    if exists(select 1 from app.quotes where id=p_id and offer_kind='catalog' and ops.case_visible(case_id)) then
      raise exception 'Publish catalog quotations through service-offer approval' using errcode='23514';
    end if;
  end if;
  return ops.billing_command(p_action,p_id,p_payload,p_key);
end
$$;
revoke all on function public.billing_command(text,uuid,jsonb,uuid) from public,anon,authenticated,service_role;
grant execute on function public.billing_command(text,uuid,jsonb,uuid) to authenticated;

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
  if not v_policy.enabled or v_customer.status not in ('active','provisional') or v_quote.status<>'draft' then
    raise exception 'Approval is unavailable' using errcode='23514';
  end if;
  if v_quote.offer_kind='catalog' then
    if 'refund_terms_missing'=any(ops.express_approval_blockers()) then
      raise exception 'Approved refund conditions required' using errcode='23514';
    elsif cardinality(ops.express_approval_blockers())<>0 then
      raise exception 'Approved refund conditions and matching payment policy are required' using errcode='23514';
    end if;
    select * into v_previous from app.quotes where case_id=v_case and status in ('published','accepted') for update;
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

create or replace function ops.snapshot_express_quote_price() returns trigger
language plpgsql security definer set search_path='' as $$
declare pricing ops.express_quote_prices%rowtype; original bigint; discount bigint; allocated bigint;
begin
  select * into pricing from ops.express_quote_prices where quote_id=new.id for update;
  if not found then return new; end if;
  if pricing.published_at is not null then raise exception 'Express pricing is already finalized' using errcode='23514'; end if;
  select sum(line_cents) into original from app.quote_items where quote_id=new.id;
  discount:=ops.express_discount_amount(original,pricing.discount_kind,pricing.discount_value);
  if discount>0 then
    -- Allocate to the base service first, then agreed add-ons, retaining one cent per line.
    with lines as (
      select id,unit_cents,coalesce(sum(unit_cents-1) over (order by kind desc,service_code,id
        rows between unbounded preceding and 1 preceding),0)::bigint as prior_capacity
      from app.quote_items where quote_id=new.id
    )
    update app.quote_items item set unit_cents=lines.unit_cents-least(lines.unit_cents-1,greatest(discount-lines.prior_capacity,0))
      from lines where item.id=lines.id;
  end if;
  select sum(line_cents) into allocated from app.quote_items where quote_id=new.id;
  if allocated is distinct from original-discount then raise exception 'Express discount could not be allocated' using errcode='23514'; end if;
  update ops.express_quote_prices set original_cents=original,discount_cents=discount,published_at=clock_timestamp() where quote_id=new.id;
  new.total_cents:=allocated;
  return new;
end
$$;

create or replace function ops.express_price_details(p_quote uuid) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object('original_cents',coalesce(ep.original_cents,d.original,q.total_cents),
    'discount_cents',coalesce(ep.discount_cents,d.original-q.total_cents,0),'approved_housing_type',
    (select label from app.quote_items where quote_id=q.id and kind='base'))
  from app.quotes q left join ops.express_quote_prices ep on ep.quote_id=q.id
  left join lateral (select sum(line_cents) as original from app.quote_items where quote_id=q.id and q.status='draft') d on true
  where q.id=p_quote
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
    where q0.case_id=h.id and (o.quote_id is not null or (q0.offer_kind='catalog' and q0.status='draft'
      and (p_customer is null or (d0.availability='available' and h.status not in ('closed','completed')
        and r.status not in ('closed','withdrawn')))))
    order by (case when q0.status='accepted' then 0
      when q0.status='draft' and p_customer is null then 1
      when q0.status='published' and q0.expires_at>now() then 2
      when q0.status='draft' then 3 else 4 end),
      coalesce(ep.published_at,o.approved_at,q0.created_at) desc,q0.id limit 1) q on true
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
    when 'prepared' then 'pending_configuration' when 'approved' then 'unpaid' when 'awaiting_payment' then 'unpaid' else 'pending' end;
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
      select q.id,q.case_id,q.match_id,q.offer_kind,q.status,q.version,q.total_cents,q.terms_version,q.expires_at,
        case when q.offer_kind='catalog' then to_jsonb(ops.express_approval_blockers()) else '[]'::jsonb end as approval_blockers,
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

commit;

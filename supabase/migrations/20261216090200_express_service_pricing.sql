begin;
set local lock_timeout='5s';

create function ops.screening_base_service(p_type text,p_bedrooms integer) returns text
language sql immutable set search_path='' as $$
  select case when p_type='house' then 'SINGLE_FAMILY'
    when p_type='studio' and p_bedrooms between 0 and 1 then 'STUDIO_1BR'
    when p_type='larger' and p_bedrooms>=2 then 'TWO_PLUS_BR' end
$$;
revoke all on function ops.screening_base_service(text,integer) from public,anon,authenticated,service_role;

create table ops.express_quote_prices (
  quote_id uuid primary key references app.quotes(id),
  revises_quote_id uuid unique references app.quotes(id),
  entered_by uuid not null references app.profiles(user_id),
  discount_kind text not null check (discount_kind in ('none','fixed','percent')),
  discount_value integer not null check (discount_value between 0 and 100000000),
  discount_reason text check (length(discount_reason) between 1 and 300),
  original_cents bigint,
  discount_cents bigint,
  published_at timestamptz,
  check ((discount_kind='none' and discount_value=0 and discount_reason is null)
    or (discount_kind='fixed' and discount_value>0 and discount_reason is not null)
    or (discount_kind='percent' and discount_value between 1 and 9999 and discount_reason is not null)),
  check ((original_cents is null and discount_cents is null and published_at is null)
    or (original_cents is not null and discount_cents between 0 and original_cents-50 and published_at is not null))
);
alter table ops.express_quote_prices enable row level security;
alter table ops.express_quote_prices force row level security;
revoke all on ops.express_quote_prices from public,anon,authenticated,service_role;

-- The existing billing command refreshes catalog prices from the database before publication.
-- Store that snapshot and allocate the discount to the existing positive invoice lines.
create function ops.snapshot_express_quote_price() returns trigger
language plpgsql security definer set search_path='' as $$
declare pricing ops.express_quote_prices%rowtype; original bigint; discount bigint; allocated bigint;
begin
  select * into pricing from ops.express_quote_prices where quote_id=new.id for update;
  if not found then return new; end if;
  if pricing.published_at is not null then raise exception 'Express pricing is already finalized' using errcode='23514'; end if;
  select sum(line_cents) into original from app.quote_items where quote_id=new.id;
  discount:=case pricing.discount_kind when 'fixed' then pricing.discount_value
    when 'percent' then (original*pricing.discount_value+5000)/10000 else 0 end;
  if original is null or original<50 or discount>original-50 or (pricing.discount_kind<>'none' and discount<1) then
    raise exception 'Discount must leave a payable service fee of at least $0.50' using errcode='22023';
  end if;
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
revoke all on function ops.snapshot_express_quote_price() from public,anon,authenticated,service_role;
create trigger snapshot_express_quote_price before update of status on app.quotes for each row
when (old.status='draft' and new.status='published') execute function ops.snapshot_express_quote_price();


create function public.express_price_command(p_screening uuid,p_version integer,p_request uuid,p_action text,
  p_property uuid default null,p_services uuid[] default '{}',p_confirmed boolean default false,
  p_note text default null,p_token_hash text default null,p_service_confirmed boolean default false,
  p_discount_kind text default 'none',p_discount_value integer default 0,p_discount_reason text default null,
  p_revision uuid default null,p_revision_version integer default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid:=ops.actor_id(); screening app.screening_requests%rowtype; housing app.housing_cases%rowtype;
  revision app.quotes%rowtype; expected_code text; expected_service uuid; selected_base uuid; reused_offer uuid;
  discount_reason text:=nullif(btrim(p_discount_reason),'');
  opportunity app.housing_matches%rowtype; result jsonb; association uuid; availability text;
begin
  perform ops.require_staff('screening.review');
  if p_action not in ('pending_review','available','awaiting_availability','unavailable','approve')
    or p_action is null or p_request is null or p_version is null or length(coalesce(p_note,''))>300 then
    raise exception 'Invalid express request' using errcode='22023';
  end if;
  if p_action='approve' or p_revision is not null then
    perform ops.require_staff('cases.manage');
    perform ops.require_staff('matches.manage');
    perform ops.require_staff('quotes.manage');
  end if;
  select * into screening from app.screening_requests where id=p_screening for update;
  if not found or not ops.screening_visible(p_screening) then raise exception 'Screening unavailable' using errcode='P0002'; end if;
  select * into housing from app.housing_cases where screening_id=p_screening;
  if housing.id is not null and not ops.case_visible(housing.id) then raise exception 'Case unavailable' using errcode='P0002'; end if;
  result:=ops.reserve_actor_command('staff:'||actor,p_request,
    jsonb_build_array('express',p_screening,p_version,p_action,p_property,p_services,p_confirmed,p_note,p_token_hash,p_service_confirmed,p_discount_kind,p_discount_value,discount_reason,p_revision,p_revision_version));
  if result is not null then return result; end if;
  if screening.version is distinct from p_version then raise exception 'VERSION_CONFLICT' using errcode='40001'; end if;
  if screening.status in ('closed','withdrawn') or housing.status in ('closed','completed') then
    raise exception 'Screening is closed' using errcode='23514';
  end if;
  if housing.id is not null then
    perform 1 from app.customers where id=screening.customer_id for share;
    select * into strict housing from app.housing_cases where id=housing.id for update;
    if not ops.case_visible(housing.id) or housing.status in ('closed','completed') then
      raise exception 'Case unavailable' using errcode='P0002';
    end if;
    select * into revision from app.quotes where case_id=housing.id and status in ('accepted','published') for update;
  end if;
  if revision.status='accepted' and (p_action='approve' or p_revision is not null) then
    raise exception 'Accepted offer cannot be revised' using errcode='23505';
  end if;
  if p_revision is not null and (revision.id is distinct from p_revision or revision.version is distinct from p_revision_version
    or not exists(select 1 from ops.service_offers where quote_id=p_revision)) then
    raise exception 'VERSION_CONFLICT' using errcode='40001';
  end if;
  if revision.status='published' and revision.expires_at>now() and p_revision is null then
    raise exception 'Case has a current offer or invoice' using errcode='23505';
  end if;
  if p_revision is not null and p_action not in ('approve','unavailable','pending_review','awaiting_availability') then
    raise exception 'Revise the service offer or release it from availability' using errcode='22023';
  end if;
  if p_action<>'approve' and p_revision is not null then
    perform public.billing_command('quote.supersede',revision.id,jsonb_build_object('expectedVersion',revision.version),gen_random_uuid());
  end if;
  availability:=case when p_action='approve' then 'available' else p_action end;
  if availability='available' then
    if p_confirmed is distinct from true or p_property is null or nullif(btrim(p_note),'') is null then
      raise exception 'Confirm current availability and record how you verified it' using errcode='22023';
    end if;
    perform 1 from app.properties p join app.landlords l on l.id=p.landlord_id where p.id=p_property for share of p,l;
    if not found or not ops.property_is_available(p_property) then
      raise exception 'The selected opportunity is no longer available' using errcode='23514';
    end if;
    if revision.status='accepted' and not exists(select 1 from app.housing_matches where id=revision.match_id and property_id=p_property) then
      raise exception 'Use the property on the accepted offer' using errcode='22023';
    end if;
  end if;
  if p_action='approve' then
    if p_discount_kind is null or p_discount_value is null or length(coalesce(discount_reason,''))>300
      or not ((p_discount_kind='none' and p_discount_value=0 and discount_reason is null)
        or (p_discount_kind='fixed' and p_discount_value between 1 and 100000000 and discount_reason is not null)
        or (p_discount_kind='percent' and p_discount_value between 1 and 9999 and discount_reason is not null)) then
      raise exception 'Enter a valid discount and its reason' using errcode='22023';
    end if;
    expected_code:=ops.screening_base_service(screening.housing_type,screening.bedrooms);
    select id into selected_base from app.service_catalog where id=any(p_services) and kind='base';
    if expected_code is not null then
      select id into expected_service from app.service_catalog where code=expected_code and kind='base' and active for share;
      if expected_service is null then raise exception 'The screening base service is unavailable' using errcode='23514'; end if;
      if selected_base is null then p_services:=array_prepend(expected_service,coalesce(p_services,'{}'));
      elsif selected_base<>expected_service then
        raise exception 'The selected service does not match the screening' using errcode='22023';
      end if;
    elsif p_service_confirmed is distinct from true then
      raise exception 'Confirm the base service for an ambiguous screening' using errcode='22023';
    end if;
    if not coalesce(p_token_hash~'^[0-9a-f]{64}$',false) or coalesce(cardinality(p_services),0) not between 1 and 3
      or (select count(*) from app.service_catalog s where s.id=any(p_services) and s.active)<>cardinality(p_services)
      or (select count(*) from app.service_catalog s where s.id=any(p_services) and s.active and s.kind='base')<>1 then
      raise exception 'Select one base service and distinct eligible add-ons' using errcode='22023';
    end if;
    perform 1 from app.customers where id=screening.customer_id and status in ('provisional','active') for share;
    if not found then raise exception 'Customer unavailable' using errcode='P0002'; end if;
    if housing.id is not null then
      if revision.status='published' then
        perform public.billing_command('quote.supersede',revision.id,jsonb_build_object('expectedVersion',revision.version),gen_random_uuid());
        if exists(select 1 from ops.service_offers where quote_id=revision.id) then reused_offer:=revision.id; end if;
      end if;
    else
      if screening.status in ('submitted','needs_clarification') then
        perform public.admin_command('screening.begin',p_screening,jsonb_build_object('expectedVersion',screening.version),gen_random_uuid());
        select * into screening from app.screening_requests where id=p_screening;
      end if;
      if screening.status='in_review' then
        perform public.admin_command('screening.review',p_screening,jsonb_build_object('expectedVersion',screening.version,
          'outcome','case_ready','note','Reviewed for express housing approval.'),gen_random_uuid());
        select * into screening from app.screening_requests where id=p_screening;
      end if;
      association:=case when ops.staff_eligible(screening.assigned_to,'cases.manage') then screening.assigned_to else actor end;
      result:=public.admin_command('case.create',p_screening,jsonb_build_object('expectedVersion',screening.version,
        'assigneeId',association,'reason','Opened for express housing approval.'),gen_random_uuid());
      select * into strict housing from app.housing_cases where id=(result->>'id')::uuid;
    end if;
    select * into opportunity from app.housing_matches where case_id=housing.id and property_id=p_property for update;
    if not found then
      result:=public.inventory_command('match.create',null,jsonb_build_object('caseId',housing.id,
        'propertyId',p_property,'rationale',btrim(p_note)),gen_random_uuid());
      select * into strict opportunity from app.housing_matches where id=(result->>'id')::uuid;
    end if;
    if not ops.match_is_eligible(opportunity.id,housing.id) then
      result:=public.inventory_command('match.transition',opportunity.id,
        jsonb_build_object('expectedVersion',opportunity.version,'state','verified'),gen_random_uuid());
      select * into strict opportunity from app.housing_matches where id=(result->>'id')::uuid;
    end if;
    if opportunity.state='verified' then
      perform public.inventory_command('match.transition',opportunity.id,
        jsonb_build_object('expectedVersion',opportunity.version,'state','presented'),gen_random_uuid());
    end if;
    result:=public.billing_command('quote.draft',null,
      jsonb_build_object('caseId',housing.id,'matchId',opportunity.id,'serviceIds',p_services),gen_random_uuid());
    association:=(result->>'id')::uuid;
    insert into ops.express_quote_prices(quote_id,revises_quote_id,entered_by,discount_kind,discount_value,discount_reason)
      values(association,reused_offer,actor,p_discount_kind,p_discount_value,discount_reason);
    perform public.approve_service_offer(association,(result->>'version')::integer,gen_random_uuid(),p_token_hash);
  end if;
  insert into ops.express_review(screening_id,availability,property_id,confirmed_at,checked_by)
    values(p_screening,availability,case when availability='available' then p_property end,
      case when availability='available' then clock_timestamp() end,actor)
    on conflict(screening_id) do update set availability=excluded.availability,property_id=excluded.property_id,
      confirmed_at=excluded.confirmed_at,checked_by=actor,updated_at=clock_timestamp();
  insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome,details)
    values(actor,'staff','express.'||p_action,'screening',p_screening,p_request,'success',
      jsonb_build_object('availability',availability,'propertyId',p_property,'verification',nullif(btrim(p_note),''),'quoteId',association,'previousQuoteId',p_revision));
  result:=jsonb_build_object('caseId',housing.id,'quoteId',association,'availability',availability);
  return ops.finish_actor_command('staff:'||actor,p_request,p_screening,result);
end
$$;

revoke all on function public.express_price_command(uuid,integer,uuid,text,uuid,uuid[],boolean,text,text,boolean,text,integer,text,uuid,integer) from public,anon,authenticated,service_role;
grant execute on function public.express_price_command(uuid,integer,uuid,text,uuid,uuid[],boolean,text,text,boolean,text,integer,text,uuid,integer) to authenticated;

-- Earlier clients explicitly selected a base service in the original Express dialog.
create or replace function public.express_screening_command(p_screening uuid,p_version integer,p_request uuid,p_action text,
  p_property uuid default null,p_services uuid[] default '{}',p_confirmed boolean default false,
  p_note text default null,p_token_hash text default null) returns jsonb
language sql security invoker set search_path='' as $$
  select public.express_price_command(p_screening,p_version,p_request,p_action,p_property,p_services,p_confirmed,p_note,p_token_hash,true)
$$;

create function ops.express_price_details(p_quote uuid) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object('original_cents',coalesce(ep.original_cents,q.total_cents),
    'discount_cents',coalesce(ep.discount_cents,0),'approved_housing_type',
    (select label from app.quote_items where quote_id=q.id and kind='base'))
  from app.quotes q left join ops.express_quote_prices ep on ep.quote_id=q.id where q.id=p_quote
$$;
revoke all on function ops.express_price_details(uuid) from public,anon,authenticated,service_role;

create or replace function ops.express_progress(p_customer uuid default null,p_screening uuid default null)
returns table(screening_id uuid, reference text, screening_status text, submitted_at timestamptz,
  case_id uuid, quote_id uuid, invoice_id uuid, availability text, stage text, invitation text,
  expires_at timestamptz, total_cents bigint, verified_cents bigint, checkout_state text, payment_open boolean)
language sql stable set search_path='' as $$
  select r.id,r.reference,r.status,r.submitted_at,h.id,q.id,i.id,
    case when e.availability='available' and not ops.property_is_available(e.property_id) then 'awaiting_availability'
      when e.availability is not null then e.availability
      when q.id is not null and ops.service_opportunity_current(q.id) then 'available' else 'pending_review' end,
    case when i.id is not null and i.verified_cents>=i.total_cents then 'paid'
      when i.id is not null and i.verified_cents>0 then 'partially_paid'
      when r.status in ('closed','withdrawn') or h.status='closed' or q.status='superseded' then 'cancelled'
      when q.id is not null and (q.status='expired' or (q.status='published' and q.expires_at<=now())) then 'expired'
      when i.id is not null then 'awaiting_payment'
      when q.status='published' then 'approved'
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
      and ((q.status='published' and q.expires_at>now()) or (q.status='accepted' and i.verified_cents<i.total_cents)),false)
  from app.screening_requests r join app.customers c on c.id=r.customer_id
  left join app.housing_cases h on h.screening_id=r.id
  left join ops.express_review e on e.screening_id=r.id
  left join lateral (select q0.* from app.quotes q0 join ops.service_offers o on o.quote_id=q0.id
    left join ops.express_quote_prices ep on ep.quote_id=q0.id
    where q0.case_id=h.id
    order by (q0.status<>'superseded') desc,coalesce(ep.published_at,o.approved_at) desc,q0.id limit 1) q on true
  left join app.invoices i on i.quote_id=q.id
  left join lateral (select a.state from ops.stripe_checkouts a where a.invoice_id=i.id order by a.created_at desc,a.id desc limit 1) checkout on true
  left join lateral (select x.*, a.expires_at,a.revoked_at from ops.customer_invitation_dispatches x
    left join app.customer_invitations a on a.id=x.invitation_id
    where x.customer_id=c.id and x.case_id=h.id order by x.created_at desc,x.id desc limit 1) d on true
  where (p_screening is null or r.id=p_screening) and
    ((p_customer is not null and r.customer_id=p_customer) or (p_customer is null and ops.screening_visible(r.id)
      and (h.id is null or ops.case_visible(h.id))))
$$;
create function ops.express_staff_details(p_screening uuid) returns jsonb
language sql stable set search_path='' as $$
  select to_jsonb(progress) || jsonb_build_object(
    'customer_id',r.customer_id,'screening_version',r.version,'housing_type',r.housing_type,'bedrooms',r.bedrooms,
    'budget_cents',r.budget_cents,'city_or_area',r.city_or_area,'region',r.state,'move_timeframe',r.move_timeframe,
    'desired_move_on',r.desired_move_on,'prior_evictions',r.prior_evictions,'verifiable_income',r.verifiable_income,
    'funds_status',r.funds_status,'notes',r.notes,'base_code',ops.screening_base_service(r.housing_type,r.bedrooms),
    'quote_version',q.version,'quote_status',q.status,'property_id',coalesce(m.property_id,e.property_id),
    'availability_confirmed_at',e.confirmed_at,'availability_checked_by',reviewer.display_name,
    'discount_kind',ep.discount_kind,'discount_value',ep.discount_value,'discount_reason',ep.discount_reason,
    'discount_entered_by',pricer.display_name,'discount_published_at',ep.published_at,
    'services',(select coalesce(jsonb_agg(jsonb_build_object('id',service_id,'label',label,'kind',kind,'cents',line_cents)
      order by kind desc,label),'[]') from app.quote_items where quote_id=q.id)
    ) || coalesce(ops.express_price_details(q.id),'{}')
  from ops.express_progress(null,p_screening) progress
  join app.screening_requests r on r.id=progress.screening_id
  left join ops.express_review e on e.screening_id=r.id
  left join app.profiles reviewer on reviewer.user_id=e.checked_by
  left join app.quotes q on q.id=progress.quote_id
  left join app.housing_matches m on m.id=q.match_id
  left join ops.express_quote_prices ep on ep.quote_id=q.id
  left join app.profiles pricer on pricer.user_id=ep.entered_by
$$;
revoke all on function ops.express_staff_details(uuid) from public,anon,authenticated,service_role;

create function public.express_price_review(p_screening uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare baseline jsonb;
begin
  if p_screening is null then raise exception 'Screening unavailable' using errcode='P0002'; end if;
  baseline:=public.express_operations(p_screening);
  return baseline||jsonb_build_object('row',ops.express_staff_details(p_screening),
    'services',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'label',label,'code',code,'kind',kind,'cents',unit_cents)
      order by kind desc,unit_cents,label),'[]') from app.service_catalog where active));
end
$$;
revoke all on function public.express_price_review(uuid) from public,anon,authenticated,service_role;
grant execute on function public.express_price_review(uuid) to authenticated;

create function ops.express_customer_details(p_customer uuid) returns jsonb
language sql stable set search_path='' as $$
  select details.x from app.screening_requests r cross join lateral (select ops.express_staff_details(r.id) as x) details
  where r.customer_id=p_customer and details.x is not null
  order by coalesce((details.x->>'payment_open')::boolean,false) desc, r.submitted_at desc,r.id limit 1
$$;
revoke all on function ops.express_customer_details(uuid) from public,anon,authenticated,service_role;

create function public.express_customer_management(p_customer uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  perform ops.require_staff('customers.manage');
  perform ops.require_staff('quotes.manage');
  if not ops.customer_visible(p_customer) then raise exception 'Customer unavailable' using errcode='P0002'; end if;
  return ops.express_customer_details(p_customer);
end
$$;
revoke all on function public.express_customer_management(uuid) from public,anon,authenticated,service_role;
grant execute on function public.express_customer_management(uuid) to authenticated;

create function public.list_express_customers(p_query text default null,p_status text default null,p_cursor text default null,p_limit integer default 25)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare page jsonb; items jsonb;
begin
  page:=public.list_customers(p_query,p_status,p_cursor,p_limit);
  if not ops.has_permission('quotes.manage') then return page; end if;
  select coalesce(jsonb_agg(item||jsonb_build_object('express',ops.express_customer_details((item->>'id')::uuid)) order by ord),'[]')
    into items from jsonb_array_elements(page->'items') with ordinality rows(item,ord);
  return page||jsonb_build_object('items',items);
end
$$;
revoke all on function public.list_express_customers(text,text,text,integer) from public,anon,authenticated,service_role;
grant execute on function public.list_express_customers(text,text,text,integer) to authenticated;

alter function public.express_customer_summary() set schema ops;
revoke all on function ops.express_customer_summary() from authenticated;
create function public.express_customer_summary() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare item jsonb; payment text;
begin
  item:=ops.express_customer_summary();
  if item is null then return null; end if;
  payment:=case item->>'stage' when 'paid' then 'paid' when 'partially_paid' then 'partially_paid'
    when 'cancelled' then 'cancelled' when 'expired' then 'expired'
    when 'approved' then 'unpaid' when 'awaiting_payment' then 'unpaid' else 'pending' end;
  return item||jsonb_build_object('payment_status',payment)
    ||coalesce(ops.express_price_details((item->>'quote_id')::uuid),'{}');
end
$$;
revoke all on function public.express_customer_summary() from public,anon,authenticated,service_role;
grant execute on function public.express_customer_summary() to authenticated;

create function ops.express_match_enabled(p_screening uuid,p_property uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select not exists(select 1 from ops.express_review e where e.screening_id=p_screening
    and (e.availability<>'available' or e.property_id is distinct from p_property))
$$;
revoke all on function ops.express_match_enabled(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function ops.express_match_enabled(uuid,uuid) to phs_customer;

create or replace function ops.portal_opportunity_current(p_match uuid,p_case uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select exists (
    select 1 from app.housing_matches m join app.properties p on p.id=m.property_id
    join app.landlords l on l.id=p.landlord_id join app.housing_cases hc on hc.id=m.case_id
    join app.screening_requests s on s.id=hc.screening_id join app.customers c on c.id=s.customer_id
    where m.id=p_match and m.case_id=p_case and c.auth_user_id=ops.actor_id() and c.status='active'
      and m.state in ('verified','presented') and m.verified_at>=p.verified_at
      and p.state='verified' and p.valid_until>now() and l.state='active' and p.verified_at>=l.verified_at
      and hc.status not in ('completed','closed') and ops.express_match_enabled(s.id,m.property_id)
  )
$$;

create or replace function ops.service_opportunity_current(p_quote uuid) returns boolean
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
      and ops.express_match_enabled(s.id,m.property_id)
  )
$$;

alter function public.service_invoice_details(uuid) set schema ops;
revoke all on function ops.service_invoice_details(uuid) from authenticated;
create function public.service_invoice_details(p_invoice uuid) returns jsonb
language sql stable security definer set search_path='' as $$
  select data.details||jsonb_build_object('paymentOpen',i.status<>'paid' and ops.service_opportunity_current(i.quote_id))
  from (select ops.service_invoice_details(p_invoice) as details) data
  join app.invoices i on i.id=p_invoice where data.details is not null
$$;
revoke all on function public.service_invoice_details(uuid) from public,anon,authenticated,service_role;
grant execute on function public.service_invoice_details(uuid) to authenticated;

commit;

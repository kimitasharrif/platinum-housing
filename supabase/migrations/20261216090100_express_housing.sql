begin;
set local lock_timeout='5s';

create table ops.express_review (
  screening_id uuid primary key references app.screening_requests(id),
  availability text not null check (availability in ('pending_review','available','awaiting_availability','unavailable')),
  property_id uuid references app.properties(id),
  confirmed_at timestamptz,
  checked_by uuid not null references app.profiles(user_id),
  updated_at timestamptz not null default now(),
  check ((availability='available')=(property_id is not null and confirmed_at is not null))
);
alter table ops.express_review enable row level security;
alter table ops.express_review force row level security;
revoke all on ops.express_review from public,anon,authenticated,service_role;

create function public.express_screening_command(p_screening uuid,p_version integer,p_request uuid,p_action text,
  p_property uuid default null,p_services uuid[] default '{}',p_confirmed boolean default false,
  p_note text default null,p_token_hash text default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid:=ops.actor_id(); screening app.screening_requests%rowtype; housing app.housing_cases%rowtype;
  prior_offer app.quotes%rowtype;
  opportunity app.housing_matches%rowtype; result jsonb; association uuid; availability text;
begin
  perform ops.require_staff('screening.review');
  if p_action not in ('pending_review','available','awaiting_availability','unavailable','approve')
    or p_action is null or p_request is null or p_version is null or length(coalesce(p_note,''))>300 then
    raise exception 'Invalid express request' using errcode='22023';
  end if;
  if p_action='approve' then
    perform ops.require_staff('cases.manage');
    perform ops.require_staff('matches.manage');
    perform ops.require_staff('quotes.manage');
  end if;
  select * into screening from app.screening_requests where id=p_screening for update;
  if not found or not ops.screening_visible(p_screening) then raise exception 'Screening unavailable' using errcode='P0002'; end if;
  select * into housing from app.housing_cases where screening_id=p_screening;
  if housing.id is not null and not ops.case_visible(housing.id) then raise exception 'Case unavailable' using errcode='P0002'; end if;
  result:=ops.reserve_actor_command('staff:'||actor,p_request,
    jsonb_build_array('express',p_screening,p_version,p_action,p_property,p_services,p_confirmed,p_note,p_token_hash));
  if result is not null then return result; end if;
  if screening.version is distinct from p_version then raise exception 'VERSION_CONFLICT' using errcode='40001'; end if;
  if screening.status in ('closed','withdrawn') or housing.status in ('closed','completed') then
    raise exception 'Screening is closed' using errcode='23514';
  end if;
  if exists(select 1 from app.quotes q where q.case_id=housing.id and
    (q.status='accepted' or (q.status='published' and q.expires_at>now()))) then
    raise exception 'Case has a current offer or invoice' using errcode='23505';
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
  end if;
  if p_action='approve' then
    if not coalesce(p_token_hash~'^[0-9a-f]{64}$',false) or coalesce(cardinality(p_services),0) not between 1 and 3
      or (select count(*) from app.service_catalog s where s.id=any(p_services) and s.active)<>cardinality(p_services)
      or (select count(*) from app.service_catalog s where s.id=any(p_services) and s.active and s.kind='base')<>1 then
      raise exception 'Select one base service and distinct eligible add-ons' using errcode='22023';
    end if;
    perform 1 from app.customers where id=screening.customer_id and status in ('provisional','active') for share;
    if not found then raise exception 'Customer unavailable' using errcode='P0002'; end if;
    if housing.id is not null then
      perform 1 from app.housing_cases where id=housing.id for update;
      if exists(select 1 from app.quotes where case_id=housing.id and
        (status='accepted' or (status='published' and expires_at>now()))) then
        raise exception 'Case has a current offer or invoice' using errcode='23505';
      end if;
      select * into prior_offer from app.quotes where case_id=housing.id and status='published' and expires_at<=now();
      if found then
        perform public.billing_command('quote.supersede',prior_offer.id,jsonb_build_object('expectedVersion',prior_offer.version),gen_random_uuid());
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
    perform public.approve_service_offer(association,(result->>'version')::integer,gen_random_uuid(),p_token_hash);
  end if;
  insert into ops.express_review(screening_id,availability,property_id,confirmed_at,checked_by)
    values(p_screening,availability,case when availability='available' then p_property end,
      case when availability='available' then clock_timestamp() end,actor)
    on conflict(screening_id) do update set availability=excluded.availability,property_id=excluded.property_id,
      confirmed_at=excluded.confirmed_at,checked_by=actor,updated_at=clock_timestamp();
  insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome,details)
    values(actor,'staff','express.'||p_action,'screening',p_screening,p_request,'success',
      jsonb_build_object('availability',availability,'propertyId',p_property,'verification',nullif(btrim(p_note),''),'quoteId',association));
  result:=jsonb_build_object('caseId',housing.id,'quoteId',association,'availability',availability);
  return ops.finish_actor_command('staff:'||actor,p_request,p_screening,result);
end
$$;
revoke all on function public.express_screening_command(uuid,integer,uuid,text,uuid,uuid[],boolean,text,text) from public,anon,authenticated,service_role;
grant execute on function public.express_screening_command(uuid,integer,uuid,text,uuid,uuid[],boolean,text,text) to authenticated;

create function ops.express_progress(p_customer uuid default null,p_screening uuid default null)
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
    where q0.case_id=h.id order by o.approved_at desc,q0.id limit 1) q on true
  left join app.invoices i on i.quote_id=q.id
  left join lateral (select a.state from ops.stripe_checkouts a where a.invoice_id=i.id order by a.created_at desc,a.id desc limit 1) checkout on true
  left join lateral (select x.*, a.expires_at,a.revoked_at from ops.customer_invitation_dispatches x
    left join app.customer_invitations a on a.id=x.invitation_id
    where x.customer_id=c.id and x.case_id=h.id order by x.created_at desc,x.id desc limit 1) d on true
  where (p_screening is null or r.id=p_screening) and
    ((p_customer is not null and r.customer_id=p_customer) or (p_customer is null and ops.screening_visible(r.id)
      and (h.id is null or ops.case_visible(h.id))))
$$;
revoke all on function ops.express_progress(uuid,uuid) from public,anon,authenticated,service_role;

create function public.express_operations(p_screening uuid default null,p_stage text default null,p_offset integer default 0) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  perform ops.require_staff('screening.read');
  perform ops.require_staff('cases.manage');
  perform ops.require_staff('quotes.manage');
  if p_offset is null or p_offset not between 0 and 10000 then raise exception 'Invalid page' using errcode='22023'; end if;
  if p_screening is not null then
    return jsonb_build_object('row',(select to_jsonb(r) from ops.express_progress(null,p_screening) r),
      'approvalReady',exists(select 1 from ops.service_offer_policy p join app.business_settings b on b.code='billing_policy'
        and b.value->>'termsVersion'=p.terms_version where p.singleton and p.enabled),
      'services',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'label',label,'kind',kind,'cents',unit_cents)
        order by kind desc,unit_cents,label),'[]') from app.service_catalog where active));
  end if;
  return (with scoped as materialized (select * from ops.express_progress()),
    counts as (select stage,count(*) as total from scoped group by stage),
    page as (select * from scoped where p_stage is null or stage=p_stage
      order by submitted_at desc,screening_id offset p_offset limit 26)
    select jsonb_build_object('counts',coalesce((select jsonb_object_agg(stage,total) from counts),'{}'),
      'items',coalesce((select jsonb_agg(to_jsonb(p) order by submitted_at desc,screening_id) from (select * from page limit 25) p),'[]'),
      'nextOffset',case when (select count(*) from page)>25 and p_offset<10000 then p_offset+25 end));
end
$$;
revoke all on function public.express_operations(uuid,text,integer) from public,anon,authenticated,service_role;
grant execute on function public.express_operations(uuid,text,integer) to authenticated;

create function public.express_customer_summary() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare customer uuid;
begin
  select c.id into customer from app.customers c join auth.users u on u.id=c.auth_user_id
    where c.auth_user_id=ops.actor_id() and c.status='active' and u.email_confirmed_at is not null and u.deleted_at is null
      and not exists(select 1 from app.user_roles where user_id=u.id);
  if not found then raise exception 'Customer portal access required' using errcode='42501'; end if;
  return (select to_jsonb(r)-'invitation' || jsonb_build_object(
    'services',(select coalesce(jsonb_agg(jsonb_build_object('label',label,'kind',kind,'cents',line_cents) order by kind desc,label),'[]')
      from app.quote_items where quote_id=r.quote_id),
    'receipts',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'cents',amount_cents,'received',received_at) order by received_at desc,id),'[]')
      from app.payments where invoice_id=r.invoice_id and status='verified'))
    from ops.express_progress(customer) r order by r.payment_open desc,(r.quote_id is not null) desc,r.submitted_at desc limit 1);
end
$$;
revoke all on function public.express_customer_summary() from public,anon,authenticated,service_role;
grant execute on function public.express_customer_summary() to authenticated;

commit;

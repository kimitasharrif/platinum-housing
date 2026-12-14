begin;
set local lock_timeout='5s';

create table ops.offer_invitation_policy(
  singleton boolean primary key default true check(singleton),
  enabled boolean not null default false
);
insert into ops.offer_invitation_policy default values;
alter table ops.offer_invitation_policy enable row level security;
alter table ops.offer_invitation_policy force row level security;
revoke all on ops.offer_invitation_policy from public,anon,authenticated,service_role;

alter table ops.service_offer_invitation_jobs
  add column authorized_destination text,
  add column next_attempt_at timestamptz,
  add column attempts integer not null default 0 check (attempts between 0 and 3),
  add column dispatch_id uuid references ops.customer_invitation_dispatches(id),
  add column decision text not null default 'awaiting_confirmation'
    check(decision in ('awaiting_confirmation','queued','sending','submitted','failed','cancelled')),
  add check(decision not in ('queued','sending') or (authorized_destination is not null and next_attempt_at is not null));
create index service_offer_invite_due_idx on ops.service_offer_invitation_jobs(next_attempt_at,quote_id)
  where decision in ('queued','sending') and state='review_required';

create function public.approve_service_offer_with_invitation(p_quote uuid,p_version integer,p_request uuid,p_token_hash text,
  p_confirmed boolean default false) returns jsonb
language plpgsql security definer set search_path='' as $$
declare result jsonb; target app.customers%rowtype;
begin
  result := public.approve_service_offer(p_quote,p_version,p_request,p_token_hash);
  if p_confirmed is true then
    select c.* into strict target from ops.service_offers o join app.customers c on c.id=o.customer_id where o.quote_id=p_quote;
    if target.status='provisional' and target.auth_user_id is null then
      perform ops.invitation_staff(target.id);
      if target.email is null then raise exception 'Saved destination required' using errcode='22023'; end if;
      update ops.service_offer_invitation_jobs set authorized_destination=target.email,decision='queued',next_attempt_at=now()
      where quote_id=p_quote and decision='awaiting_confirmation' and state='review_required';
    end if;
  end if;
  return result;
end
$$;
revoke all on function public.approve_service_offer_with_invitation(uuid,integer,uuid,text,boolean)
  from public,anon,authenticated,service_role;
grant execute on function public.approve_service_offer_with_invitation(uuid,integer,uuid,text,boolean) to authenticated;

create function public.claim_offer_invitation() returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  job ops.service_offer_invitation_jobs%rowtype;
  offer ops.service_offers%rowtype;
  quote app.quotes%rowtype;
  customer app.customers%rowtype;
  dispatch ops.customer_invitation_dispatches%rowtype;
  request_id uuid;
begin
  if not (select enabled from ops.offer_invitation_policy) then return null; end if;
  select * into job from ops.service_offer_invitation_jobs
  where state='review_required' and decision in ('queued','sending') and next_attempt_at<=now()
  order by next_attempt_at,quote_id limit 1 for update skip locked;
  if not found then return null; end if;
  -- These rows are locked here, while Auth calls run after the claim commits.
  select * into strict offer from ops.service_offers where quote_id=job.quote_id;
  select * into strict quote from app.quotes where id=job.quote_id;
  select * into strict customer from app.customers where id=offer.customer_id for update nowait;
  if quote.status<>'published' or quote.expires_at<=now()
    or customer.status<>'provisional' or customer.auth_user_id is not null
    or customer.email is distinct from job.authorized_destination
    or not ops.staff_eligible(offer.approved_by,'customers.invite')
    or not exists(select 1 from app.housing_cases h join app.screening_requests s on s.id=h.screening_id
      where h.id=quote.case_id and s.customer_id=customer.id
      and h.status not in ('closed','completed')
      and (h.assigned_to=offer.approved_by or ops.staff_eligible(offer.approved_by,'scope.all'))) then
    update ops.service_offer_invitation_jobs set decision='cancelled' where quote_id=job.quote_id;
    return null;
  end if;
  if job.decision='sending' then
    select * into dispatch from ops.customer_invitation_dispatches where id=job.dispatch_id;
    if dispatch.state in ('provider_accepted','cancelled') then
      update ops.service_offer_invitation_jobs set decision=case when dispatch.state='provider_accepted'
        then 'submitted' else 'cancelled' end where quote_id=job.quote_id;
      return null;
    end if;
    if dispatch.state is distinct from 'failed' or job.attempts>=3 then
      -- An interrupted provider call might have sent mail. Require review instead of guessing.
      update ops.service_offer_invitation_jobs set decision='failed' where quote_id=job.quote_id;
      return null;
    end if;
  end if;
  if exists(select 1 from ops.customer_invitation_dispatches where customer_id=customer.id
    and state='provider_accepted' and created_at>now()-interval '1 hour') then
    update ops.service_offer_invitation_jobs set decision='submitted' where quote_id=job.quote_id;
    return null;
  end if;
  if not pg_try_advisory_xact_lock(hashtextextended('phs.invite:'||offer.approved_by::text,0)) then return null; end if;
  update ops.customer_invitation_dispatches set state='failed',finished_at=now()
    where customer_id=customer.id and state='sending' and created_at<=now()-interval '5 minutes';
  if exists(select 1 from ops.customer_invitation_dispatches where customer_id=customer.id and
    (state='sending' or created_at>now()-interval '2 minutes'))
    or (select count(*) from ops.customer_invitation_dispatches where customer_id=customer.id and
      created_at>now()-interval '1 day')>=5
    or (select count(*) from ops.customer_invitation_dispatches where actor_id=offer.approved_by and
      created_at>now()-interval '1 hour')>=20 then
    update ops.service_offer_invitation_jobs set next_attempt_at=now()+interval '15 minutes' where quote_id=job.quote_id;
    return null;
  end if;
  request_id := gen_random_uuid();
  insert into ops.customer_invitation_dispatches(id,customer_id,case_id,actor_id,destination)
    values(request_id,customer.id,quote.case_id,offer.approved_by,customer.email);
  update ops.service_offer_invitation_jobs set decision='sending',attempts=attempts+1,dispatch_id=request_id,
    next_attempt_at=now()+make_interval(mins=>5*(attempts+1)) where quote_id=job.quote_id;
  insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome)
    values(offer.approved_by,'staff','customer.invite_requested','customer',customer.id,request_id,'success');
  return jsonb_build_object('request',request_id,'actor',offer.approved_by);
end
$$;
revoke all on function public.claim_offer_invitation() from public,anon,authenticated,service_role;
grant execute on function public.claim_offer_invitation() to service_role;

create function public.offer_invitation_current(p_dispatch uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select (select enabled from ops.offer_invitation_policy) and exists(
    select 1 from ops.service_offer_invitation_jobs j join ops.service_offers o on o.quote_id=j.quote_id
    join app.quotes q on q.id=o.quote_id join app.customers c on c.id=o.customer_id
    join app.housing_cases h on h.id=q.case_id
    join app.screening_requests s on s.id=h.screening_id and s.customer_id=c.id
    join app.housing_matches m on m.id=q.match_id and m.case_id=h.id
    join app.properties p on p.id=m.property_id join app.landlords l on l.id=p.landlord_id
    join ops.customer_invitation_dispatches d on d.id=j.dispatch_id
    where d.id=p_dispatch and d.state='sending' and j.state='review_required' and j.decision='sending'
      and q.status='published' and q.expires_at>now()
      and c.email=j.authorized_destination and c.email=d.destination and c.status='provisional' and c.auth_user_id is null
      and ops.staff_eligible(o.approved_by,'customers.invite')
      and h.status not in ('closed','completed') and (h.assigned_to=o.approved_by or ops.staff_eligible(o.approved_by,'scope.all'))
      and m.state in ('verified','presented') and m.verified_at>=p.verified_at
      and p.state='verified' and p.valid_until>now() and l.state='active' and p.verified_at>=l.verified_at)
$$;
revoke all on function public.offer_invitation_current(uuid) from public,anon,authenticated,service_role;
grant execute on function public.offer_invitation_current(uuid) to service_role;

create function public.offer_invitation_queue() returns jsonb
language sql stable security definer set search_path='' as $$
  select coalesce(jsonb_agg(to_jsonb(j)),'[]'::jsonb) from (
    select q.id as quote_id,h.reference,j.attempts,j.next_attempt_at,
      case when j.state='cancelled' then 'cancelled'
        when d.state='provider_accepted' then 'submitted' else j.decision end as state
    from ops.service_offer_invitation_jobs j join app.quotes q on q.id=j.quote_id
    join app.housing_cases h on h.id=q.case_id
    left join ops.customer_invitation_dispatches d on d.id=j.dispatch_id
    where ops.has_permission('customers.invite') and ops.case_visible(q.case_id)
    order by j.created_at desc,q.id limit 50
  ) j
$$;
revoke all on function public.offer_invitation_queue() from public,anon,authenticated,service_role;
grant execute on function public.offer_invitation_queue() to authenticated;

-- Prefer the exact offer attached to the invitation that the customer most
-- recently used. Legacy invitations have no offer association.
create or replace function public.current_customer_service_offer() returns uuid
language sql stable security definer set search_path='' as $$
  with customer as (
    select c.id from app.customers c join auth.users u on u.id=c.auth_user_id
    where u.id=ops.actor_id() and u.email_confirmed_at is not null and u.deleted_at is null and c.status='active'
  ), activation as (
    select j.quote_id from customer c join app.customer_invitations i on i.customer_id=c.id
    left join ops.customer_invitation_dispatches d on d.invitation_id=i.id
    left join ops.service_offer_invitation_jobs j on j.dispatch_id=d.id
    where i.expected_user_id=ops.actor_id() and i.claimed_at is not null
    order by i.claimed_at desc,i.id limit 1
  )
  select q.id from customer c join ops.service_offers o on o.customer_id=c.id
  join app.quotes q on q.id=o.quote_id
  where q.status='published' and q.expires_at>now() and ops.service_opportunity_current(q.id)
    and ((select quote_id from activation) is null or q.id=(select quote_id from activation))
  order by o.approved_at desc,q.id limit 1
$$;
commit;

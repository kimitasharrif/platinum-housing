begin;
set local lock_timeout='5s';

create sequence ops.service_booking_reference_seq;
create table ops.service_bookings (
  invoice_id uuid primary key references app.invoices(id),
  reference text not null unique default ('PHS-BKG-' || nextval('ops.service_booking_reference_seq')::text),
  state text not null check (state in ('booked','fully_paid','payment_reopened')),
  booked_at timestamptz not null default transaction_timestamp()
);
create table ops.service_booking_events (
  id bigint generated always as identity primary key,
  invoice_id uuid not null references ops.service_bookings(invoice_id),
  state text not null,
  verified_cents bigint not null,
  recorded_at timestamptz not null default transaction_timestamp()
);
create table ops.service_offer_jobs (
  quote_id uuid not null references ops.service_offers(quote_id),
  kind text not null check (kind in ('reminder_6h','reminder_24h','reminder_48h','expire')),
  due_at timestamptz not null,
  state text not null default 'queued' check(state in ('queued','completed','skipped','failed')),
  attempts integer not null default 0 check(attempts between 0 and 5),
  finished_at timestamptz,
  primary key(quote_id,kind)
);
create index service_offer_jobs_due_idx on ops.service_offer_jobs(due_at,quote_id) where state='queued';
create table ops.service_offer_schedule (
  singleton boolean primary key default true check(singleton),
  enabled boolean not null default false
);
insert into ops.service_offer_schedule default values;
do $$
declare t text;
begin
  foreach t in array array['service_bookings','service_booking_events','service_offer_jobs','service_offer_schedule'] loop
    execute format('alter table ops.%I enable row level security',t);
    execute format('alter table ops.%I force row level security',t);
    execute format('revoke all on ops.%I from public,anon,authenticated,service_role',t);
  end loop;
end
$$;
revoke all on sequence ops.service_booking_reference_seq,ops.service_booking_events_id_seq from public,anon,authenticated,service_role;

create function ops.record_service_booking() returns trigger
language plpgsql security definer set search_path='' as $$
declare
  q app.quotes%rowtype;
  threshold bigint;
  desired text;
  changed text;
begin
  select case when deposit_cents>0 then deposit_cents else new.total_cents end into threshold
  from ops.service_offers where quote_id=new.quote_id;
  if not found then return new; end if;
  select * into strict q from app.quotes where id=new.quote_id;
  if new.verified_cents>=threshold and q.status='accepted' and ops.service_opportunity_current(q.id) then
    desired := case when new.verified_cents=new.total_cents then 'fully_paid' else 'booked' end;
    insert into ops.service_bookings as b(invoice_id,state) values(new.id,desired)
    on conflict(invoice_id) do update set state=excluded.state where b.state<>excluded.state returning state into changed;
  else
    update ops.service_bookings set state='payment_reopened'
    where invoice_id=new.id and state<>'payment_reopened' returning state into changed;
  end if;
  if changed is not null then
    insert into ops.service_booking_events(invoice_id,state,verified_cents) values(new.id,changed,new.verified_cents);
  end if;
  return new;
end
$$;
revoke all on function ops.record_service_booking() from public,anon,authenticated,service_role;
create trigger service_booking_invoice after update of verified_cents on app.invoices
for each row when (old.verified_cents is distinct from new.verified_cents) execute function ops.record_service_booking();

create function ops.schedule_service_offer() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  insert into ops.service_offer_jobs(quote_id,kind,due_at)
  select new.quote_id,reminder.kind,new.approved_at+make_interval(hours=>reminder.hours)
  from app.quotes q cross join (values ('reminder_6h',6),('reminder_24h',24),('reminder_48h',48)) reminder(kind,hours)
  where q.id=new.quote_id and new.approved_at+make_interval(hours=>reminder.hours)<q.expires_at;
  insert into ops.service_offer_jobs(quote_id,kind,due_at)
  select new.quote_id,'expire',expires_at from app.quotes where id=new.quote_id;
  return new;
end
$$;
revoke all on function ops.schedule_service_offer() from public,anon,authenticated,service_role;
create trigger service_offer_schedule after insert on ops.service_offers
for each row execute function ops.schedule_service_offer();

alter table ops.email_outbox drop constraint email_outbox_kind_check;
alter table ops.email_outbox add constraint email_outbox_kind_check check (kind in (
  'screening_received','screening_reviewed','housing_opportunity','quote_published','quote_accepted','invoice_issued',
  'payment_recorded','payment_verified','payment_adjusted','invoice_paid','application_available',
  'application_information_requested','application_status_updated','application_landlord_decision','delivery_test','service_offer_reminder'));

create function ops.unpaid_service_offer(p_quote uuid) returns boolean
language sql stable set search_path='' as $$
  select exists(
    select 1 from app.quotes q join ops.service_offers o on o.quote_id=q.id
    left join app.invoices i on i.quote_id=q.id
    where q.id=p_quote and q.status in ('published','accepted') and q.expires_at>now()
      and ops.service_opportunity_current(q.id)
      and coalesce(i.verified_cents,0)<case when o.deposit_cents>0 then o.deposit_cents else q.total_cents end
      and not exists(select 1 from ops.stripe_checkouts c where c.invoice_id=i.id and c.state in ('pending','exception'))
  )
$$;
revoke all on function ops.unpaid_service_offer(uuid) from public,anon,authenticated,service_role;

create function public.run_service_offer_jobs(p_limit integer default 10) returns integer
language plpgsql security definer set search_path='' as $$
declare job ops.service_offer_jobs%rowtype; handled integer := 0; changed integer; target uuid;
begin
  if p_limit is null or p_limit not between 1 and 20 then raise exception 'Invalid batch size' using errcode='22023'; end if;
  if not exists(select 1 from ops.service_offer_schedule where enabled) then return 0; end if;
  for job in select * from ops.service_offer_jobs where state='queued' and due_at<=now()
    order by due_at,quote_id,kind limit p_limit for update skip locked
  loop
    begin
      changed := 0;
      if job.kind='expire' then
        update app.quotes set status='superseded',version=version+1
        where id=job.quote_id and status='published' and expires_at<=now();
        get diagnostics changed=row_count;
        update ops.service_offer_invitation_jobs set state='cancelled'
        where quote_id=job.quote_id and state='review_required';
      elsif ops.unpaid_service_offer(job.quote_id)
        and not exists(select 1 from ops.service_offer_jobs newer where newer.quote_id=job.quote_id
          and newer.kind<>'expire' and newer.due_at>job.due_at and newer.due_at<=now()) then
        select customer_id into strict target from ops.service_offers where quote_id=job.quote_id;
        perform ops.enqueue_business_email('offer:'||job.quote_id||':'||job.kind,target,job.quote_id,'service_offer_reminder');
        changed := case when exists(select 1 from ops.email_outbox where event_key='offer:'||job.quote_id||':'||job.kind) then 1 else 0 end;
      end if;
      update ops.service_offer_jobs set state=case when changed>0 then 'completed' else 'skipped' end,
        attempts=attempts+1,finished_at=now() where quote_id=job.quote_id and kind=job.kind;
      handled := handled+1;
    exception when others then
      update ops.service_offer_jobs set attempts=attempts+1,
        state=case when attempts>=4 then 'failed' else 'queued' end,
        finished_at=case when attempts>=4 then now() end, due_at=now()+make_interval(mins=>5*(attempts+1))
      where quote_id=job.quote_id and kind=job.kind;
    end;
  end loop;
  return handled;
end
$$;
revoke all on function public.run_service_offer_jobs(integer) from public,anon,authenticated,service_role;
grant execute on function public.run_service_offer_jobs(integer) to service_role;

create function public.notification_reminder_current(p_id uuid,p_lease uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select exists(select 1 from ops.email_outbox o join app.customers c on c.id=o.customer_id
    join app.email_preferences pref on pref.profile_id=o.recipient_id and pref.enabled
    where o.id=p_id and o.lease_token=p_lease and o.state='sending' and o.kind='service_offer_reminder'
      and c.status='active' and c.auth_user_id=o.recipient_id
      and exists(select 1 from ops.service_offer_schedule where enabled)
      and exists(select 1 from ops.email_delivery_configuration where enabled)
      and ops.unpaid_service_offer(o.record_id))
$$;
revoke all on function public.notification_reminder_current(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.notification_reminder_current(uuid,uuid) to service_role;

create function public.cancel_stale_offer_reminder(p_id uuid,p_lease uuid) returns boolean
language plpgsql security definer set search_path='' as $$
begin
  update ops.email_outbox set state='failed',lease_token=null,failure_code='cancelled'
  where id=p_id and lease_token=p_lease and state='sending' and kind='service_offer_reminder'
    and not public.notification_reminder_current(p_id,p_lease);
  return found;
end
$$;
revoke all on function public.cancel_stale_offer_reminder(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.cancel_stale_offer_reminder(uuid,uuid) to service_role;

create function public.service_invoice_details(p_invoice uuid) returns jsonb
language sql stable security definer set search_path='' as $$
  select jsonb_build_object('depositRemaining',greatest(o.deposit_cents-i.verified_cents,0),
    'booking',case when b.reference is not null then jsonb_build_object('reference',b.reference,'state',b.state) end,
    'checkoutState',coalesce((select a.state from ops.stripe_checkouts a where a.invoice_id=i.id
      order by a.created_at desc,a.id desc limit 1),'none'))
  from app.invoices i join app.quotes q on q.id=i.quote_id join ops.service_offers o on o.quote_id=q.id
  join app.housing_cases h on h.id=q.case_id
  join app.screening_requests s on s.id=h.screening_id and s.customer_id=o.customer_id
  join app.customers c on c.id=o.customer_id join auth.users u on u.id=c.auth_user_id
  left join ops.service_bookings b on b.invoice_id=i.id
  where i.id=p_invoice and c.status='active' and u.id=ops.actor_id() and u.email_confirmed_at is not null
    and u.deleted_at is null
$$;
revoke all on function public.service_invoice_details(uuid) from public,anon,authenticated,service_role;
grant execute on function public.service_invoice_details(uuid) to authenticated;

create function public.service_offer_operations() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
  perform ops.require_staff('quotes.manage');
  with scoped as (
    select q.status,q.expires_at,i.verified_cents,i.total_cents,b.state as booking,
      exists(select 1 from ops.stripe_checkouts x where x.invoice_id=i.id and x.state='pending') as processing,
      exists(select 1 from ops.stripe_checkouts x where x.invoice_id=i.id and x.state='exception') as payment_exception,
      exists(select 1 from ops.service_offer_events e where e.quote_id=q.id and e.state='expired') as marked_expired,
      exists(select 1 from ops.service_offer_jobs j where j.quote_id=q.id and j.state='failed') as failed_automation
    from ops.service_offers o join app.quotes q on q.id=o.quote_id
    left join app.invoices i on i.quote_id=q.id left join ops.service_bookings b on b.invoice_id=i.id
    where ops.case_visible(q.case_id)
  )
  select jsonb_build_object(
    'approved',count(*) filter(where status='published' and expires_at>now()),
    'awaitingPayment',count(*) filter(where status='accepted' and verified_cents<total_cents
      and (expires_at>now() or booking in ('booked','fully_paid'))),
    'processing',count(*) filter(where processing),
    'booked',count(*) filter(where booking in ('booked','fully_paid')),
    'fullyPaid',count(*) filter(where verified_cents=total_cents),
    'expired',count(*) filter(where expires_at<=now() and (status<>'superseded' or marked_expired)
      and booking is distinct from 'booked' and booking is distinct from 'fully_paid'),
    'paymentExceptions',count(*) filter(where payment_exception),
    'failedAutomation',count(*) filter(where failed_automation),
    'verifiedCents',coalesce(sum(verified_cents),0),
    'outstandingCents',coalesce(sum(total_cents-verified_cents),0))
  into result from scoped;
  return result;
end
$$;
revoke all on function public.service_offer_operations() from public,anon,authenticated,service_role;
grant execute on function public.service_offer_operations() to authenticated;
commit;

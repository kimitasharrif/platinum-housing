begin;
set local lock_timeout='5s';

create table ops.service_job_history (
  id bigint generated always as identity primary key,
  quote_id uuid not null references ops.service_offers(quote_id),
  kind text not null,
  state text not null,
  attempts integer not null,
  actor_id uuid references app.profiles(user_id),
  created_at timestamptz not null default clock_timestamp()
);
create index service_job_history_lookup on ops.service_job_history(quote_id,kind,id desc);
alter table ops.service_job_history enable row level security;
alter table ops.service_job_history force row level security;
revoke all on ops.service_job_history from public,anon,authenticated,service_role;

create function ops.record_service_job_history() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  insert into ops.service_job_history(quote_id,kind,state,attempts,actor_id)
    values(new.quote_id,new.kind,new.state,new.attempts,
      case when new.state='queued' and old.state='failed' then ops.actor_id() end);
  return new;
end
$$;
revoke all on function ops.record_service_job_history() from public,anon,authenticated,service_role;
create trigger service_job_history after update on ops.service_offer_jobs for each row
when (old.state is distinct from new.state or old.attempts is distinct from new.attempts)
execute function ops.record_service_job_history();

create function public.service_automation_queue(p_filter text default 'all',p_reference text default '',
  p_offset integer default 0) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare output jsonb;
begin
  perform ops.require_staff('quotes.manage');
  if p_filter is null or p_filter not in ('all','overdue','failed','queued','completed','skipped')
    or p_offset is null or p_offset not between 0 and 10000 or length(coalesce(p_reference,''))>64 then
    raise exception 'Invalid queue filters' using errcode='22023';
  end if;
  with scoped as (
    select j.quote_id,j.kind,j.state,j.due_at,j.attempts,j.finished_at,h.reference,h.id case_id,
      j.state='queued' and j.due_at<=now()-interval '5 minutes' overdue,
      j.state='failed' and exists(select 1 from ops.service_offer_schedule where enabled)
        and not exists(select 1 from ops.service_job_history a where a.quote_id=j.quote_id and a.kind=j.kind and a.actor_id is not null)
        and case when j.kind='expire' then q.status='published' and q.expires_at<=now()
          else ops.unpaid_service_offer(q.id) end as retryable
    from ops.service_offer_jobs j join app.quotes q on q.id=j.quote_id join app.housing_cases h on h.id=q.case_id
    where ops.case_visible(q.case_id) and strpos(lower(h.reference),lower(btrim(coalesce(p_reference,''))))>0
  ), page as (
    select s.*, (select coalesce(jsonb_agg(to_jsonb(a) order by a.id desc),'[]'::jsonb)
      from (select id,state,attempts,created_at,actor_id is not null as operator_retry
        from ops.service_job_history where quote_id=s.quote_id and kind=s.kind order by id desc limit 10) a) history
    from scoped s where p_filter='all' or (p_filter='overdue' and s.overdue) or s.state=p_filter
    order by s.due_at desc,s.quote_id,s.kind offset p_offset limit 26
  )
  select jsonb_build_object('items',coalesce((select jsonb_agg(to_jsonb(rows) order by due_at desc,quote_id,kind)
    from (select * from page limit 25) rows),'[]'::jsonb),
    'nextOffset',case when (select count(*) from page)>25 and p_offset<10000 then p_offset+25 end,
    'failed',(select count(*) from scoped where state='failed'),
    'overdue',(select count(*) from scoped where overdue))
  into output;
  return output;
end
$$;
revoke all on function public.service_automation_queue(text,text,integer) from public,anon,authenticated,service_role;
grant execute on function public.service_automation_queue(text,text,integer) to authenticated;

create function public.retry_service_automation_job(p_quote uuid,p_kind text) returns boolean
language plpgsql security definer set search_path='' as $$
declare quote app.quotes%rowtype;
begin
  perform ops.require_staff('quotes.manage');
  select * into quote from app.quotes where id=p_quote;
  if not found or not ops.case_visible(quote.case_id) then
    raise exception 'Job unavailable' using errcode='P0002';
  end if;
  if not exists(select 1 from ops.service_offer_schedule where enabled)
    or not (case when p_kind='expire' then quote.status='published' and quote.expires_at<=now()
      else ops.unpaid_service_offer(p_quote) end) then return false; end if;
  update ops.service_offer_jobs j set state='queued',attempts=0,due_at=now(),finished_at=null
  where j.quote_id=p_quote and j.kind=p_kind and j.state='failed'
    and not exists(select 1 from ops.service_job_history h where h.quote_id=p_quote and h.kind=p_kind and actor_id is not null);
  return found;
end
$$;
revoke all on function public.retry_service_automation_job(uuid,text) from public,anon,authenticated,service_role;
grant execute on function public.retry_service_automation_job(uuid,text) to authenticated;

alter table ops.email_outbox drop constraint email_outbox_kind_check;
alter table ops.email_outbox add constraint email_outbox_kind_check check (kind in (
  'screening_received','screening_reviewed','housing_opportunity','quote_published','quote_accepted','invoice_issued',
  'payment_recorded','payment_verified','payment_adjusted','invoice_paid','application_available',
  'application_information_requested','application_status_updated','application_landlord_decision','delivery_test','service_offer_reminder',
  'service_booking_confirmed','service_offer_expired','service_refund_confirmed'));

create function ops.enqueue_service_confirmation() returns trigger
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
      and p.evidence_ref=c.payment_intent and p.source='stripe_sandbox'
      where c.account_id=new.account_id and c.payment_intent=new.payment_intent;
    select o.customer_id into target from app.invoices i join ops.service_offers o on o.quote_id=i.quote_id
      where i.id=payment.invoice_id;
    perform ops.enqueue_business_email('refund-confirmed:'||new.account_id||':'||new.object_id,
      target,payment.invoice_id,'service_refund_confirmed');
  end if;
  return new;
end
$$;
revoke all on function ops.enqueue_service_confirmation() from public,anon,authenticated,service_role;
create trigger booking_confirmation_email after insert on ops.service_booking_events
for each row execute function ops.enqueue_service_confirmation();
create trigger offer_expiration_email after insert on ops.service_offer_events
for each row execute function ops.enqueue_service_confirmation();
create trigger stripe_refund_confirmation_email after insert on ops.stripe_adjustment_events
for each row execute function ops.enqueue_service_confirmation();

create function public.prepare_service_confirmation_email(p_id uuid,p_lease uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare email ops.email_outbox%rowtype; eligible boolean;
begin
  select * into email from ops.email_outbox where id=p_id and lease_token=p_lease and state='sending'
    and kind in ('service_booking_confirmed','service_offer_expired','service_refund_confirmed') for update;
  if not found then return jsonb_build_object('state','retry'); end if;
  eligible := exists(select 1 from ops.email_delivery_configuration where enabled)
    and exists(select 1 from app.customers c join app.email_preferences pref on pref.profile_id=c.auth_user_id
      join auth.users u on u.id=c.auth_user_id
      where c.id=email.customer_id and c.auth_user_id=email.recipient_id and c.status='active' and pref.enabled
        and u.email_confirmed_at is not null and u.deleted_at is null and u.email is not null)
    and case email.kind
      when 'service_booking_confirmed' then exists(select 1 from ops.service_bookings b
        where b.invoice_id=email.record_id and b.state in ('booked','fully_paid'))
      when 'service_offer_expired' then exists(select 1 from ops.service_offer_events e
        where e.quote_id=email.record_id and e.state='expired')
      else exists(select 1 from ops.stripe_adjustments_current a
        where email.event_key='refund-confirmed:'||a.account_id||':'||a.object_id and a.state='succeeded')
    end;
  if not eligible then
    update ops.email_outbox set state='failed',lease_token=null,failure_code='cancelled' where id=email.id;
    return jsonb_build_object('state','cancelled');
  end if;
  -- Return the current recipient rather than sending to an address saved before rechecking.
  return jsonb_build_object('state','current','email',(select u.email from auth.users u where id=email.recipient_id));
end
$$;
revoke all on function public.prepare_service_confirmation_email(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.prepare_service_confirmation_email(uuid,uuid) to service_role;

commit;

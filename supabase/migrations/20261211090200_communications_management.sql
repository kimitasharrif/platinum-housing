begin;
set local lock_timeout='5s';

alter table ops.email_delivery_configuration add column test_recipient uuid references auth.users(id);
alter table ops.email_outbox add column customer_id uuid references app.customers(id);
alter table ops.email_outbox add column record_id uuid;
alter table ops.email_outbox add column failure_code text check(failure_code in ('provider_rejected','attempt_limit','cancelled'));
alter table ops.email_outbox drop constraint email_outbox_kind_check;
alter table ops.email_outbox add constraint email_outbox_kind_check check (kind in (
  'screening_received','screening_reviewed','housing_opportunity','quote_published','quote_accepted','invoice_issued',
  'payment_recorded','payment_verified','payment_adjusted','invoice_paid','application_available',
  'application_information_requested','application_status_updated','application_landlord_decision','delivery_test'));

create function ops.enqueue_business_email(p_event text,p_customer uuid,p_record uuid,p_kind text) returns void
language sql set search_path='' as $$
  insert into ops.email_outbox(event_key,recipient_id,customer_id,record_id,kind)
    select p_event,c.auth_user_id,c.id,p_record,p_kind from app.customers c
      join app.email_preferences pref on pref.profile_id=c.auth_user_id and pref.enabled
    where c.id=p_customer and c.status='active' and (select enabled from ops.email_delivery_configuration)
    on conflict(event_key) do nothing
$$;
revoke all on function ops.enqueue_business_email(text,uuid,uuid,text) from public,anon,authenticated,service_role;

create or replace function ops.capture_email_event() returns trigger
language plpgsql security definer set search_path='' as $$
declare target uuid; event text;
begin
  if not (select enabled from ops.email_delivery_configuration) then return new; end if;
  case tg_table_name
    when 'notifications' then
      if new.kind in ('screening_received','quote_published','invoice_issued','invoice_paid','application_available',
        'application_information_requested','application_status_updated','application_landlord_decision') then
        select id into target from app.customers where auth_user_id=new.recipient_id and status='active';
        if target is null and new.kind='screening_received' then
          perform ops.enqueue_email('notification:' || new.id::text,new.recipient_id,new.kind);
        else
          perform ops.enqueue_business_email('notification:' || new.id::text,target,new.entity_id,new.kind);
        end if;
      end if;
    when 'screening_reviews' then
      if new.outcome<>'note' then
        select customer_id into target from app.screening_requests where id=new.screening_id;
        perform ops.enqueue_business_email('screening_review:' || new.id::text,target,new.screening_id,'screening_reviewed');
      end if;
    when 'housing_matches' then
      if old.state is distinct from new.state and new.state='presented' then
        select s.customer_id into target from app.housing_cases h join app.screening_requests s on s.id=h.screening_id where h.id=new.case_id;
        perform ops.enqueue_business_email('match:' || new.id::text,target,new.id,'housing_opportunity');
      end if;
    when 'quotes' then
      if old.status is distinct from new.status and new.status='accepted' then
        select s.customer_id into target from app.housing_cases h join app.screening_requests s on s.id=h.screening_id where h.id=new.case_id;
        perform ops.enqueue_business_email('quote:' || new.id::text,target,new.id,'quote_accepted');
      end if;
    when 'payments' then
      if tg_op='INSERT' then
        if new.status='pending' then event:='payment_recorded'; end if;
      elsif old.status is distinct from new.status then
        event:=case new.status when 'verified' then 'payment_verified' when 'rejected' then 'payment_adjusted'
          when 'reversed' then 'payment_adjusted' end;
      end if;
      if event is not null then
        select s.customer_id into target from app.invoices i join app.quotes q on q.id=i.quote_id
          join app.housing_cases h on h.id=q.case_id join app.screening_requests s on s.id=h.screening_id where i.id=new.invoice_id;
        perform ops.enqueue_business_email('payment:' || new.id::text || ':' || new.status,target,new.id,event);
      end if;
    else null;
  end case;
  return new;
end
$$;
create trigger capture_quote_accepted_email after update of status on app.quotes for each row execute function ops.capture_email_event();
create trigger capture_payment_email after insert or update of status on app.payments for each row execute function ops.capture_email_event();

create or replace function public.notification_email_claim(p_limit integer default 10) returns jsonb
language plpgsql security definer set search_path='' as $$
declare result jsonb;
begin
  if p_limit is null or p_limit not between 1 and 20 then raise exception 'Invalid batch size' using errcode='22023'; end if;
  if not (select enabled from ops.email_delivery_configuration) then return '[]'; end if;
  update ops.email_outbox set state='failed',lease_token=null,failure_code='attempt_limit'
    where state in ('queued','sending') and next_attempt_at<=now() and (attempt>=5 or created_at<=now()-interval '23 hours');
  update ops.email_outbox q set state='failed',lease_token=null,failure_code='cancelled'
    where q.state in ('queued','sending') and q.next_attempt_at<=now() and q.kind<>'delivery_test' and
      (not exists(select 1 from app.email_preferences p where p.profile_id=q.recipient_id and p.enabled)
        or (q.customer_id is not null and not exists(select 1 from app.customers c where c.id=q.customer_id
          and c.auth_user_id=q.recipient_id and c.status='active')));
  with eligible as (
    select q.id,u.email from ops.email_outbox q join auth.users u on u.id=q.recipient_id
    where q.state in ('queued','sending') and q.next_attempt_at<=now() and q.attempt<5 and q.created_at>now()-interval '23 hours'
      and u.email_confirmed_at is not null and u.deleted_at is null and u.email is not null
      and (q.kind<>'delivery_test' or q.recipient_id=(select test_recipient from ops.email_delivery_configuration))
    order by q.next_attempt_at,q.id limit p_limit for update of q skip locked
  ), claimed as (
    update ops.email_outbox q set state='sending',attempt=q.attempt+1,lease_token=gen_random_uuid(),next_attempt_at=now()+interval '5 minutes'
    from eligible e where q.id=e.id returning q.id,q.kind,q.lease_token,e.email
  ) select coalesce(jsonb_agg(to_jsonb(c)),'[]') into result from claimed c;
  return result;
end
$$;

create or replace function public.notification_email_finish(p_id uuid,p_lease uuid,p_state text,p_provider_id text default null) returns boolean
language plpgsql security definer set search_path='' as $$
begin
  if p_state is null or p_state not in ('sent','retry','failed') or
    (p_state='sent' and not coalesce(p_provider_id ~ '^[A-Za-z0-9._-]{1,100}$',false)) then
    raise exception 'Invalid delivery outcome' using errcode='22023';
  end if;
  update ops.email_outbox set state=case when p_state='retry' then case when attempt<5 then 'queued' else 'failed' end else p_state end,
    lease_token=null,provider_id=case when p_state='sent' then p_provider_id end,
    delivered_at=case when p_state='sent' then now() end,
    failure_code=case when p_state='failed' then 'provider_rejected' when p_state='retry' and attempt>=5 then 'attempt_limit' end,
    next_attempt_at=now()+make_interval(secs=>60*(2^attempt))
    where id=p_id and state='sending' and lease_token=p_lease;
  return found;
end
$$;

create function public.communication_settings(p_test boolean default false) returns jsonb
language plpgsql security definer set search_path='' set jit=off as $$
declare
  actor uuid := ops.actor_id();
  config ops.email_delivery_configuration%rowtype;
  history jsonb;
  job uuid;
begin
  if not (ops.has_permission('settings.manage') and ops.has_permission('customers.invite')) then
    raise exception 'Communications permission and MFA required' using errcode='42501';
  end if;
  select * into config from ops.email_delivery_configuration;
  if p_test then
    perform pg_advisory_xact_lock(hashtextextended('phs.email_delivery_test',0));
    if not config.enabled or not exists(select 1 from auth.users where id=config.test_recipient
      and deleted_at is null and email_confirmed_at is not null and email is not null) then
      raise exception 'Approved test inbox and enabled worker required' using errcode='22023';
    end if;
    if exists(select 1 from ops.email_outbox where kind='delivery_test' and created_at>now()-interval '5 minutes') then
      raise exception 'Wait before sending another test' using errcode='P0001';
    end if;
    job:=gen_random_uuid();
    insert into ops.email_outbox(id,event_key,recipient_id,kind) values(job,'test:' || job::text,config.test_recipient,'delivery_test');
    insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome)
      values(actor,'staff','settings.email_test','settings',null,job,'success');
    return jsonb_build_object('queued',true);
  end if;
  select coalesce(jsonb_agg(to_jsonb(entry) order by entry.created_at desc),'[]') into history from (
    select kind,created_at,attempt,provider_id,customer_id,record_id,failure_code,
      case when state='sent' then 'provider_accepted' when failure_code='cancelled' then 'cancelled'
        when state='queued' and attempt>0 then 'retry_scheduled' else state end as state
      from ops.email_outbox order by created_at desc,id desc limit 30
  ) entry;
  return jsonb_build_object('enabled',config.enabled,'testAvailable',config.enabled and config.test_recipient is not null,'history',history);
end
$$;
revoke all on function public.communication_settings(boolean) from public,anon,service_role;
grant execute on function public.communication_settings(boolean) to authenticated;

commit;

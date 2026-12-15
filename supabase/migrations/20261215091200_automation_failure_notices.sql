begin;
set local lock_timeout='5s';

alter table app.notifications drop constraint notifications_kind_check;
alter table app.notifications add constraint notifications_kind_check check (kind in (
  'screening_received','screening_assigned','quote_published','quote_superseded','invoice_issued','invoice_paid','invoice_reopened',
  'application_available','application_status_updated','application_information_requested','application_landlord_decision',
  'service_job_failed','offer_invitation_failed','business_email_failed'));

alter table app.notifications add column automation_event_key text;
create unique index notifications_automation_event_recipient on app.notifications(automation_event_key,recipient_id)
  where automation_event_key is not null;

create function ops.notify_automation_failure() returns trigger
language plpgsql security definer set search_path='' as $$
declare notice_kind text; event_key text;
begin
  case tg_table_name
    when 'service_offer_jobs' then
      notice_kind := 'service_job_failed';
      event_key := notice_kind||':'||new.quote_id||':'||new.kind;
    when 'service_offer_invitation_jobs' then
      notice_kind := 'offer_invitation_failed';
      event_key := notice_kind||':'||new.quote_id;
    when 'email_outbox' then
      notice_kind := 'business_email_failed';
      event_key := notice_kind||':'||new.id;
    else return new;
  end case;

  -- Use the existing staff inbox, with no recipient address or customer details.
  insert into app.notifications(recipient_id,kind,automation_event_key)
  select r.user_id,notice_kind,event_key
  from app.user_roles r
  where r.role_code='super_admin' and ops.staff_eligible(r.user_id,'screening.read')
  on conflict (automation_event_key,recipient_id) where automation_event_key is not null do nothing;
  return new;
end
$$;
revoke all on function ops.notify_automation_failure() from public,anon,authenticated,service_role;

create trigger service_job_failure_notice after update of state on ops.service_offer_jobs for each row
when (new.state='failed' and old.state is distinct from new.state)
execute function ops.notify_automation_failure();

create trigger offer_invitation_failure_notice after update of decision on ops.service_offer_invitation_jobs for each row
when (new.decision='failed' and old.decision is distinct from new.decision)
execute function ops.notify_automation_failure();

create trigger business_email_failure_notice after update of state on ops.email_outbox for each row
when (new.state='failed' and old.state is distinct from new.state and new.failure_code in ('provider_rejected','attempt_limit'))
execute function ops.notify_automation_failure();

commit;

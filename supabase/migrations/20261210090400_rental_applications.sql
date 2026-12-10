begin;

create role phs_application nologin nobypassrls;
grant phs_application to postgres;
grant usage on schema app,ops to phs_application;
grant create on schema public,ops to phs_application;
grant create on schema public to phs_customer;
grant execute on function ops.actor_id(), ops.has_permission(text), ops.case_visible(uuid),
  ops.staff_eligible(uuid,text), ops.match_is_eligible(uuid,uuid), ops.property_is_available(uuid) to phs_application;

insert into app.permissions(code,description) values
  ('applications.manage','Manage applications for assigned housing cases'),
  ('applications.details','Review restricted information for assigned applications');
insert into app.role_permissions(role_code,permission_code)
  select r.code,p.code from app.roles r cross join app.permissions p
  where r.code in ('super_admin','admin') and p.code in ('applications.manage','applications.details');

-- Operators insert only approved, versioned text. There is no enabled policy in this migration.
create table ops.application_policies (
  version text primary key check (version ~ '^[A-Za-z0-9._-]{1,64}$'),
  acknowledgement text not null check (char_length(btrim(acknowledgement)) between 1 and 8000),
  active boolean not null default false,
  landlord_verification boolean not null default false,
  case_messages boolean not null default false,
  created_at timestamptz not null default now()
);
create unique index application_policy_active on ops.application_policies(active) where active;
create function ops.protect_application_policy() returns trigger
language plpgsql set search_path='' as $$
begin
  if (old.version,old.acknowledgement,old.landlord_verification,old.case_messages,old.created_at)
    is distinct from (new.version,new.acknowledgement,new.landlord_verification,new.case_messages,new.created_at) then
    raise exception 'Application policy requires a new version' using errcode='22023';
  end if;
  return new;
end
$$;
create trigger application_policy_immutable before update on ops.application_policies
  for each row execute function ops.protect_application_policy();

create table app.rental_applications (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null unique references app.invoices(id),
  assigned_to uuid not null references app.profiles(user_id),
  status text not null default 'awaiting_information' check (status in (
    'awaiting_information','draft','submitted','staff_review','additional_information_required',
    'awaiting_landlord','approved_by_landlord','declined_by_landlord','completed','withdrawn')),
  version integer not null default 1 check (version>0),
  unlocked_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  submitted_at timestamptz,
  decision_at timestamptz,
  landlord_decision text check (landlord_decision in ('approved_by_landlord','declined_by_landlord')),
  decision_landlord_id uuid references app.landlords(id),
  decision_source_ref text check (decision_source_ref ~ '^[A-Za-z0-9._-]{3,100}$'),
  check (num_nonnulls(decision_at,landlord_decision,decision_landlord_id,decision_source_ref) in (0,4))
);
create index rental_applications_queue on app.rental_applications(status,updated_at);
create index rental_applications_assignee on app.rental_applications(assigned_to,id);

create table app.applicant_details (
  application_id uuid primary key references app.rental_applications(id),
  legal_name text check (char_length(legal_name) between 1 and 120 and legal_name !~ '[[:digit:][:cntrl:]]'),
  phone text check (phone ~ '^\+[1-9][0-9]{9,14}$'),
  updated_at timestamptz not null default now()
);
create table app.application_status_history (
  id uuid primary key default gen_random_uuid(),
  application_id uuid not null references app.rental_applications(id),
  from_state text,
  to_state text not null,
  actor_id uuid not null references app.profiles(user_id),
  reason_code text not null,
  version integer not null check (version>0),
  created_at timestamptz not null default now(),
  unique(application_id,version)
);
create table app.application_requirements (
  id uuid primary key default gen_random_uuid(),
  application_id uuid not null references app.rental_applications(id),
  code text not null check (code in ('identity','income')),
  state text not null default 'pending' check (state in ('pending','complete')),
  completed_at timestamptz,
  check ((completed_at is not null) = (state='complete')),
  unique(application_id,code)
);
create table app.verification_records (
  id uuid primary key default gen_random_uuid(),
  requirement_id uuid not null references app.application_requirements(id),
  landlord_id uuid not null references app.landlords(id),
  external_reference text not null check (external_reference ~ '^[A-Za-z0-9._-]{3,100}$'),
  status text not null check (status in ('verified','failed')),
  reviewer_id uuid not null references app.profiles(user_id),
  created_at timestamptz not null default now(),
  unique(requirement_id,external_reference)
);
create table app.application_acknowledgements (
  application_id uuid not null references app.rental_applications(id),
  policy_version text not null references ops.application_policies(version),
  actor_id uuid not null references app.profiles(user_id),
  acknowledged_at timestamptz not null default now(),
  primary key(application_id,policy_version)
);

alter table ops.audit_logs drop constraint audit_logs_entity_type_check;
alter table ops.audit_logs add constraint audit_logs_entity_type_check
  check (entity_type in ('screening','customer','case','settings','catalog','staff','landlord','property','match','quote','payment','application'));
alter table app.notifications drop constraint notifications_kind_check;
alter table app.notifications add constraint notifications_kind_check check (kind in (
  'screening_received','screening_assigned','quote_published','quote_superseded','invoice_issued','invoice_paid','invoice_reopened',
  'application_available','application_status_updated','application_information_requested','application_landlord_decision'));

do $$
declare relation regclass;
begin
  foreach relation in array array['ops.application_policies','app.rental_applications','app.applicant_details',
    'app.application_status_history','app.application_requirements','app.verification_records',
    'app.application_acknowledgements']::regclass[] loop
    execute format('alter table %s enable row level security',relation);
    execute format('alter table %s force row level security',relation);
    execute format('revoke all on %s from public,anon,authenticated,service_role',relation);
    execute format('create policy application_read on %s for select to phs_application using (true)',relation);
  end loop;
  foreach relation in array array['app.rental_applications','app.applicant_details','app.application_status_history',
    'app.application_requirements','app.verification_records','app.application_acknowledgements']::regclass[] loop
    execute format('grant select,insert on %s to phs_application',relation);
    execute format('create policy application_append on %s for insert to phs_application with check (true)',relation);
  end loop;
end $$;

grant select on ops.application_policies to phs_application;
grant update (status,assigned_to,version,updated_at,submitted_at,decision_at,landlord_decision,decision_landlord_id,decision_source_ref)
  on app.rental_applications to phs_application;
grant update (legal_name,phone,updated_at) on app.applicant_details to phs_application;
grant update (state,completed_at) on app.application_requirements to phs_application;
create policy application_change on app.rental_applications for update to phs_application using (true) with check (true);
create policy application_change on app.applicant_details for update to phs_application using (true) with check (true);
create policy application_change on app.application_requirements for update to phs_application using (true) with check (true);

grant select(id,auth_user_id,status,phone) on app.customers to phs_application;
grant select(id,customer_id) on app.screening_requests to phs_application;
grant select(id,screening_id,reference,status,assigned_to) on app.housing_cases to phs_application;
grant select(id,case_id,match_id,status,accepted_by,accepted_at,terms_version,total_cents) on app.quotes to phs_application;
grant select(id,quote_id,invoice_number,total_cents,verified_cents,status,settled_at) on app.invoices to phs_application;
grant update(id) on app.invoices to phs_application;
create policy application_invoice_lock on app.invoices for update to phs_application using (true) with check (false);
grant select(id,case_id,property_id,state,verified_at) on app.housing_matches to phs_application;
grant select(id,landlord_id,label,state,verified_at,valid_until) on app.properties to phs_application;
grant select(id,state,verified_at) on app.landlords to phs_application;
grant select(invoice_id,status,amount_cents,verifier_id,recorder_id) on app.payments to phs_application;
do $$
declare relation regclass;
begin
  foreach relation in array array['app.customers','app.screening_requests','app.housing_cases','app.quotes','app.invoices',
    'app.housing_matches','app.properties','app.landlords','app.payments']::regclass[] loop
    execute format('create policy application_dependencies on %s for select to phs_application using (true)',relation);
  end loop;
end $$;

grant insert on ops.audit_logs,app.notifications to phs_application;
create policy application_audit on ops.audit_logs for insert to phs_application
  with check (entity_type='application' and actor_id=ops.actor_id() and actor_kind in ('customer','staff'));
create policy application_notice on app.notifications for insert to phs_application
  with check (kind in ('application_available','application_status_updated','application_information_requested','application_landlord_decision'));
create policy portal_application_notices on app.notifications for select to phs_customer
  using (recipient_id=ops.actor_id() and kind like 'application\_%' and exists(select 1 from app.customers));
create policy portal_application_notice_ack on app.notifications for update to phs_customer
  using (recipient_id=ops.actor_id() and kind like 'application\_%' and exists(select 1 from app.customers))
  with check (recipient_id=ops.actor_id() and exists(select 1 from app.customers));

create function ops.application_verified_email(p_actor uuid) returns text
language sql stable security definer set search_path='' as $$
  select lower(email) from auth.users where id=p_actor and email_confirmed_at is not null and deleted_at is null
$$;
revoke all on function ops.application_verified_email(uuid) from public,anon,authenticated,service_role;
grant execute on function ops.application_verified_email(uuid) to phs_application;

create view ops.application_context with (security_invoker=true) as
select i.id as invoice_id,i.invoice_number,h.id as case_id,h.reference as case_reference,h.assigned_to as case_assignee,
  c.auth_user_id as customer_actor,c.status as customer_status,c.phone as customer_phone,m.id as match_id,p.label as opportunity,l.id as landlord_id,
  a.id as application_id,a.assigned_to,a.status,a.version,
  coalesce(c.status='active' and q.status='accepted' and q.accepted_by=c.auth_user_id and q.accepted_at is not null
    and q.terms_version is not null and i.total_cents=q.total_cents and i.status='paid' and i.verified_cents=i.total_cents
    and i.settled_at is not null and h.status not in ('closed','completed') and ops.match_is_eligible(m.id,h.id)
    and i.verified_cents=(select coalesce(sum(pay.amount_cents),0) from app.payments pay
      where pay.invoice_id=i.id and pay.status='verified' and pay.verifier_id<>pay.recorder_id),false) as eligible
from app.invoices i join app.quotes q on q.id=i.quote_id
join app.housing_cases h on h.id=q.case_id join app.screening_requests s on s.id=h.screening_id
join app.customers c on c.id=s.customer_id
join app.housing_matches m on m.id=q.match_id and m.case_id=h.id join app.properties p on p.id=m.property_id
join app.landlords l on l.id=p.landlord_id left join app.rental_applications a on a.invoice_id=i.id;
revoke all on ops.application_context from public,anon,authenticated,service_role;
grant select on ops.application_context to phs_application;

create function ops.application_staff_access(p_case uuid,p_assignee uuid) returns boolean
language sql stable set search_path='' as $$
  select ops.has_permission('applications.manage') and
    (ops.case_visible(p_case) or p_assignee=ops.actor_id())
$$;
revoke all on function ops.application_staff_access(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function ops.application_staff_access(uuid,uuid) to phs_application;

create function ops.application_audit(p_staff boolean,p_action text,p_id uuid,p_details jsonb default '{}'::jsonb) returns void
language sql set search_path='' as $$
  insert into ops.audit_logs(actor_kind,actor_id,action,entity_type,entity_id,correlation_id,outcome,details)
  values(case when p_staff then 'staff' else 'customer' end,ops.actor_id(),p_action,'application',p_id,gen_random_uuid(),'success',p_details)
$$;
revoke all on function ops.application_audit(boolean,text,uuid,jsonb) from public,anon,authenticated,service_role;
grant execute on function ops.application_audit(boolean,text,uuid,jsonb) to phs_application;

create function public.rental_application_read(p_staff boolean,p_invoice uuid default null,p_state text default null,
  p_query text default null,p_after uuid default null) returns jsonb
language plpgsql security definer set search_path='' set jit=off as $$
declare
  actor uuid := ops.actor_id();
  context record;
  active_policy ops.application_policies%rowtype;
  items jsonb;
  details jsonb;
  visible_state text;
begin
  if p_staff is null or actor is null or (p_staff and not ops.has_permission('applications.manage'))
    or (not p_staff and (ops.application_verified_email(actor) is null or
      not exists(select 1 from app.customers where auth_user_id=actor and status='active'))) then
    raise exception 'Application access required' using errcode='42501';
  end if;
  if char_length(p_query)>100 or char_length(p_state)>45 then
    raise exception 'Invalid application filter' using errcode='22023';
  end if;
  select * into active_policy from ops.application_policies where active;
  if p_invoice is null then
    select coalesce(jsonb_agg(to_jsonb(rows) order by rows.invoice_id),'[]') into items from (
      select x.invoice_id,x.invoice_number,x.case_id,x.case_reference,x.opportunity,x.application_id,
        case when p_staff then x.assigned_to end as assigned_to,
        case when x.status in ('withdrawn','completed','approved_by_landlord','declined_by_landlord') then x.status
          when not (x.eligible and active_policy.version is not null) then
            case when x.application_id is null then 'locked' else 'suspended' end
          else coalesce(x.status,'awaiting_information') end as status
      from ops.application_context x
      where (case when p_staff then ops.application_staff_access(x.case_id,x.assigned_to) else x.customer_actor=actor end)
        and (not p_staff or x.application_id is not null or (x.eligible and active_policy.version is not null))
        and (p_after is null or x.invoice_id>p_after)
        and (p_query is null or strpos(lower(concat_ws(' ',x.invoice_number,x.case_reference,x.opportunity)),lower(btrim(p_query)))>0)
        and (p_state is null or (p_state='verification_pending' and exists(select 1 from app.application_requirements r
          where r.application_id=x.application_id and r.state='pending')) or p_state=case when x.status in ('withdrawn','completed','approved_by_landlord','declined_by_landlord') then x.status
          when not (x.eligible and active_policy.version is not null) then
            case when x.application_id is null then 'locked' else 'suspended' end
          else coalesce(x.status,'awaiting_information') end)
      order by x.invoice_id limit 26
    ) rows;
    return jsonb_build_object('items',(select coalesce(jsonb_agg(item order by ord),'[]')
      from jsonb_array_elements(items) with ordinality as page(item,ord) where ord<=25),
      'nextCursor',case when jsonb_array_length(items)>25 then items->24->>'invoice_id' end);
  end if;

  select x.* into context from ops.application_context x where x.invoice_id=p_invoice and
    (case when p_staff then ops.application_staff_access(x.case_id,x.assigned_to) else x.customer_actor=actor and x.customer_status='active' end);
  if not found then raise exception 'Application unavailable' using errcode='P0002'; end if;
  visible_state := case when context.status in ('withdrawn','completed','approved_by_landlord','declined_by_landlord') then context.status
    when not (context.eligible and active_policy.version is not null) then
      case when context.application_id is null then 'locked' else 'suspended' end
    else coalesce(context.status,'awaiting_information') end;
  if context.application_id is not null and context.eligible and active_policy.version is not null and
    (not p_staff or (ops.has_permission('applications.details') and context.status not in ('awaiting_information','draft'))) then
    select jsonb_build_object('legal_name',d.legal_name,'phone',d.phone,'email',ops.application_verified_email(context.customer_actor))
      into details from app.applicant_details d where d.application_id=context.application_id;
    if p_staff and details is not null then perform ops.application_audit(true,'application.details_read',context.application_id); end if;
  end if;
  if not p_staff and context.eligible and active_policy.version is not null and details is null then
    details := jsonb_build_object('email',ops.application_verified_email(actor),'phone',context.customer_phone);
  end if;
  return jsonb_build_object('invoice_id',context.invoice_id,'invoice_number',context.invoice_number,'case_id',context.case_id,
    'case_reference',context.case_reference,'match_id',context.match_id,'opportunity',context.opportunity,'application_id',context.application_id,
    'assigned_to',case when p_staff then coalesce(context.assigned_to,context.case_assignee) end,
    'status',visible_state,'version',context.version,'eligible',context.eligible and active_policy.version is not null,
    'landlord_verification',active_policy.landlord_verification,'details',details,
    'policy_version',active_policy.version,'acknowledgement',case when not p_staff and context.eligible then active_policy.acknowledgement end,
    'landlord_decision',(select landlord_decision from app.rental_applications where id=context.application_id),
    'history',(select coalesce(jsonb_agg(jsonb_build_object('status',h.to_state,'at',h.created_at) order by h.version),'[]')
      from app.application_status_history h where h.application_id=context.application_id),
    'requirements',(select coalesce(jsonb_agg(jsonb_build_object('code',r.code,'state',r.state,'completed_at',r.completed_at,
       'history',(select coalesce(jsonb_agg(jsonb_build_object('status',v.status,'at',v.created_at,'reference',
         case when p_staff and ops.has_permission('applications.details') then v.external_reference end)
         order by v.created_at desc,v.id desc),'[]') from app.verification_records v where v.requirement_id=r.id))
       order by r.code),'[]') from app.application_requirements r where r.application_id=context.application_id));
end
$$;
alter function public.rental_application_read(boolean,uuid,text,text,uuid) owner to phs_application;
revoke all on function public.rental_application_read(boolean,uuid,text,text,uuid) from public,anon,service_role;
grant execute on function public.rental_application_read(boolean,uuid,text,text,uuid) to authenticated;

create function public.rental_application_command(p_staff boolean,p_invoice uuid,p_action text,p_version integer default null,
  p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path='' set jit=off as $$
declare
  actor uuid := ops.actor_id();
  context record;
  target app.rental_applications%rowtype;
  active_policy ops.application_policies%rowtype;
  next_state text;
  previous_state text;
  reason text := p_action;
  legal_name text;
  phone text;
  requirement uuid;
  requirement_code text;
  reference text;
  result text;
  assignee uuid;
  notice_kind text;
begin
  if p_staff is null or actor is null or (p_staff and not ops.has_permission('applications.manage')) then
    raise exception 'Application access required' using errcode='42501';
  end if;
  if p_action is null or p_payload is null or jsonb_typeof(p_payload)<>'object' or octet_length(p_payload::text)>1200 then
    raise exception 'Invalid application action' using errcode='22023';
  end if;
  select x.* into context from ops.application_context x where x.invoice_id=p_invoice and
    (case when p_staff then ops.application_staff_access(x.case_id,x.assigned_to) else x.customer_actor=actor and x.customer_status='active' end);
  if not found then raise exception 'Application unavailable' using errcode='P0002'; end if;

  -- Serialize application writes with existing payment changes, then recheck scope and eligibility.
  perform 1 from app.invoices where id=p_invoice for share;
  select x.* into context from ops.application_context x where x.invoice_id=p_invoice and
    (case when p_staff then ops.application_staff_access(x.case_id,x.assigned_to) else x.customer_actor=actor and x.customer_status='active' end);
  if not found then raise exception 'Application unavailable' using errcode='P0002'; end if;
  select * into active_policy from ops.application_policies where active;
  if not p_staff and ops.application_verified_email(actor) is null then
    raise exception 'Verified customer email required' using errcode='42501';
  end if;
  if (not context.eligible or active_policy.version is null) and p_action not in ('withdraw','complete') then
    raise exception 'Application eligibility is not satisfied' using errcode='22023';
  end if;

  if p_action='start' and not p_staff and p_payload='{}' then
    insert into app.rental_applications(invoice_id,assigned_to) values(p_invoice,context.case_assignee)
      on conflict(invoice_id) do nothing returning * into target;
    if found then
      insert into app.application_status_history(application_id,to_state,actor_id,reason_code,version)
        values(target.id,target.status,actor,'application_started',target.version);
      insert into app.notifications(recipient_id,kind,entity_id) values(actor,'application_available',p_invoice);
      perform ops.application_audit(false,'application.started',target.id);
    else
      select * into strict target from app.rental_applications where invoice_id=p_invoice;
    end if;
    return jsonb_build_object('id',target.id,'version',target.version,'status',target.status);
  end if;

  select * into target from app.rental_applications where invoice_id=p_invoice for update;
  if not found then raise exception 'Application unavailable' using errcode='P0002'; end if;
  if p_staff and not ops.application_staff_access(context.case_id,target.assigned_to) then
    raise exception 'Application unavailable' using errcode='P0002';
  end if;
  if target.version is distinct from p_version then raise exception 'Application changed' using errcode='40001'; end if;
  previous_state := target.status;
  next_state := target.status;

  if not p_staff and p_action='save' and target.status in ('awaiting_information','draft','additional_information_required')
    and p_payload - array['legalName','phone']='{}' then
    legal_name := nullif(btrim(p_payload->>'legalName'),'');
    phone := nullif(btrim(p_payload->>'phone'),'');
    if (p_payload ? 'legalName' and jsonb_typeof(p_payload->'legalName') not in ('string','null')) or
      (p_payload ? 'phone' and jsonb_typeof(p_payload->'phone') not in ('string','null')) then
      raise exception 'Invalid application contact information' using errcode='22023';
    end if;
    insert into app.applicant_details(application_id,legal_name,phone) values(target.id,legal_name,phone)
      on conflict(application_id) do update set legal_name=excluded.legal_name,phone=excluded.phone,updated_at=now();
    next_state := 'draft';
  elsif not p_staff and p_action='submit' and target.status in ('draft','additional_information_required')
    and p_payload - array['policyVersion','acknowledged']='{}' then
    if p_payload->>'policyVersion' is distinct from active_policy.version or p_payload->'acknowledged' is distinct from 'true'::jsonb
      or not exists(select 1 from app.applicant_details d where d.application_id=target.id and d.legal_name is not null and d.phone is not null)
      or exists(select 1 from app.application_requirements r where r.application_id=target.id and r.state<>'complete') then
      raise exception 'Complete the required information and acknowledgement' using errcode='22023';
    end if;
    insert into app.application_acknowledgements(application_id,policy_version,actor_id) values(target.id,active_policy.version,actor)
      on conflict(application_id,policy_version) do nothing;
    target.submitted_at := now();
    next_state := 'submitted';
  elsif not p_staff and p_action='withdraw' and p_payload='{}'
    and target.status not in ('completed','withdrawn','approved_by_landlord','declined_by_landlord') then
    next_state := 'withdrawn';
  elsif p_staff and p_action='assign' and p_payload - 'assignee'='{}'
    and ops.case_visible(context.case_id) and target.status not in ('completed','withdrawn') then
    assignee := (p_payload->>'assignee')::uuid;
    if not coalesce(ops.staff_eligible(assignee,'applications.manage'),false) then
      raise exception 'Choose an eligible application reviewer' using errcode='22023';
    end if;
    target.assigned_to := assignee;
  elsif p_staff and p_action='require_verification' and p_payload - 'code'='{}' and active_policy.landlord_verification
    and target.status in ('awaiting_information','draft','submitted','staff_review','additional_information_required') then
    requirement_code := p_payload->>'code';
    insert into app.application_requirements(application_id,code) values(target.id,requirement_code)
      on conflict(application_id,code) do nothing;
    if not found then raise exception 'Verification already requested' using errcode='23505'; end if;
    notice_kind := 'application_information_requested';
  elsif p_staff and p_action='verify' and p_payload - array['code','result','reference']='{}'
    and active_policy.landlord_verification and ops.has_permission('applications.details')
    and target.status in ('awaiting_information','draft','submitted','staff_review','additional_information_required') then
    result := p_payload->>'result';
    reference := p_payload->>'reference';
    select r.id into requirement from app.application_requirements r
      where r.application_id=target.id and r.code=p_payload->>'code' and r.state='pending';
    if requirement is null or result is null or result not in ('verified','failed')
      or not coalesce(reference ~ '^[A-Za-z][A-Za-z0-9._-]{2,99}$',false) then
      raise exception 'Approved landlord verification evidence required' using errcode='22023';
    end if;
    insert into app.verification_records(requirement_id,landlord_id,external_reference,status,reviewer_id)
      values(requirement,context.landlord_id,reference,result,actor);
    if result='verified' then
      update app.application_requirements set state='complete',completed_at=now() where id=requirement;
    end if;
    notice_kind := 'application_status_updated';
  elsif p_staff and p_action='review' and p_payload='{}' and target.status='submitted' then
    next_state := 'staff_review';
  elsif p_staff and p_action='clarify' and p_payload='{}' and target.status in ('submitted','staff_review') then
    next_state := 'additional_information_required';
    notice_kind := 'application_information_requested';
  elsif p_staff and p_action='refer' and p_payload='{}' and target.status='staff_review' then
    if not exists(select 1 from app.application_acknowledgements a where a.application_id=target.id and a.policy_version=active_policy.version)
      or exists(select 1 from app.application_requirements r where r.application_id=target.id and r.state<>'complete') then
      raise exception 'Application acknowledgement or verification is incomplete' using errcode='22023';
    end if;
    next_state := 'awaiting_landlord';
  elsif p_staff and p_action='decision' and p_payload - array['decision','reference']='{}' and target.status='awaiting_landlord' then
    next_state := p_payload->>'decision';
    reference := p_payload->>'reference';
    if next_state is null or next_state not in ('approved_by_landlord','declined_by_landlord')
      or not coalesce(reference ~ '^[A-Za-z][A-Za-z0-9._-]{2,99}$',false) then
      raise exception 'Record the landlord outcome and its authorized reference' using errcode='22023';
    end if;
    target.landlord_decision := next_state;
    target.decision_landlord_id := context.landlord_id;
    target.decision_at := now();
    target.decision_source_ref := reference;
    notice_kind := 'application_landlord_decision';
  elsif p_staff and p_action='complete' and p_payload='{}' and target.status in ('approved_by_landlord','declined_by_landlord') then
    next_state := 'completed';
  else
    raise exception 'Invalid application transition' using errcode='22023';
  end if;

  update app.rental_applications a set status=next_state,assigned_to=target.assigned_to,
    version=target.version+1,updated_at=now(),submitted_at=target.submitted_at,decision_at=target.decision_at,
    landlord_decision=target.landlord_decision,decision_landlord_id=target.decision_landlord_id,decision_source_ref=target.decision_source_ref
    where a.id=target.id returning a.* into target;
  if previous_state is distinct from next_state then
    insert into app.application_status_history(application_id,from_state,to_state,actor_id,reason_code,version)
      values(target.id,previous_state,next_state,actor,reason,target.version);
    if p_staff then notice_kind := coalesce(notice_kind,'application_status_updated'); end if;
  end if;
  if notice_kind is not null and context.customer_actor is not null then
    insert into app.notifications(recipient_id,kind,entity_id) values(context.customer_actor,notice_kind,p_invoice);
  end if;
  perform ops.application_audit(p_staff,'application.' || reason,target.id,
    jsonb_build_object('from',previous_state,'to',next_state,'version',target.version));
  return jsonb_build_object('id',target.id,'version',target.version,'status',target.status);
end
$$;
alter function public.rental_application_command(boolean,uuid,text,integer,jsonb) owner to phs_application;
revoke all on function public.rental_application_command(boolean,uuid,text,integer,jsonb) from public,anon,service_role;
grant execute on function public.rental_application_command(boolean,uuid,text,integer,jsonb) to authenticated;
revoke create on schema public,ops from phs_application;

grant select(first_name,last_name,phone) on app.customers to phs_customer;
create function public.rental_portal_section(p_section text) returns jsonb
language plpgsql stable security definer set search_path='' set jit=off as $$
declare result jsonb;
begin
  if not exists(select 1 from app.customers) then raise exception 'Customer access required' using errcode='42501'; end if;
  case p_section
    when 'quotes' then
      select coalesce(jsonb_agg(to_jsonb(q)),'[]') into result from (
        select id,status,total_cents as amount_cents,published_at as occurred_at
        from app.quotes order by published_at desc,id limit 50) q;
    when 'invoices' then
      select coalesce(jsonb_agg(to_jsonb(i)),'[]') into result from (
        select id,invoice_number as reference,status,total_cents as amount_cents,total_cents-verified_cents as balance_cents,
          issued_at as occurred_at from app.invoices order by issued_at desc,id limit 50) i;
    when 'payments' then
      select coalesce(jsonb_agg(to_jsonb(p)),'[]') into result from (
        select p.id,p.invoice_id,i.invoice_number as reference,p.amount_cents,p.status,p.received_at as occurred_at
        from app.payments p join app.invoices i on i.id=p.invoice_id order by p.received_at desc,p.id limit 50) p;
    when 'profile' then
      select jsonb_build_object('name',concat_ws(' ',c.first_name,c.last_name),'phone',c.phone)
        into result from app.customers c;
    else raise exception 'Unknown portal section' using errcode='22023';
  end case;
  return result;
end
$$;
alter function public.rental_portal_section(text) owner to phs_customer;
revoke all on function public.rental_portal_section(text) from public,anon,service_role;
grant execute on function public.rental_portal_section(text) to authenticated;
revoke create on schema public from phs_customer;

commit;

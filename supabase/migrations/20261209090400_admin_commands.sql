begin;
grant create on schema public, ops to phs_staff;
grant usage on schema extensions to phs_staff;
grant execute on function extensions.digest(text,text) to phs_staff;

alter policy staff_audit_read on ops.audit_logs using (
  ops.has_permission('audit.read') or (ops.actor_aal() = 'aal2' and actor_id=ops.actor_id() and ops.has_permission('dashboard.read'))
  or (entity_type='screening' and ops.has_permission('screening.read') and ops.screening_visible(entity_id))
  or (entity_type='customer' and ops.has_permission('customers.manage') and ops.customer_visible(entity_id))
  or (entity_type='case' and ops.case_visible(entity_id))
);

alter policy staff_settings_read on app.business_settings using (
  ops.has_permission('settings.manage') or (code='screening_follow_up_days' and ops.has_permission('screening.review'))
);
revoke update (label,unit_cents,active,updated_at) on app.service_catalog from phs_staff;
drop policy staff_catalog_update on app.service_catalog;

create function ops.required_text(value text, maximum integer) returns text
language plpgsql immutable set search_path = '' as $$
begin
  if value is null or char_length(btrim(value)) not between 1 and maximum then
    raise exception 'Required text is missing or too long' using errcode='22023';
  end if;
  return btrim(value);
end;
$$;
alter function ops.required_text(text,integer) owner to phs_staff;
revoke all on function ops.required_text(text,integer) from public;

create function public.admin_command(p_action text,p_id uuid default null,p_payload jsonb default '{}'::jsonb,p_key uuid default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  request_scope text := 'staff:' || ops.actor_id()::text;
  command_key_hash text;
  digest text;
  prior ops.idempotency_keys%rowtype;
  screening app.screening_requests%rowtype;
  housing_case app.housing_cases%rowtype;
  customer app.customers%rowtype;
  actor uuid := ops.actor_id();
  permission text;
  entity_type text;
  result_id uuid := p_id;
  outcome jsonb;
  change_details jsonb := '{}'::jsonb;
  assigned uuid;
  next_status text;
  review_outcome text;
  selected_code text;
  reviewer_note text;
  follow_up timestamptz;
  expected_version integer;
  affected integer;
begin
  permission := case
    when p_action in ('screening.begin','screening.assign','screening.review','screening.note','screening.withdraw') then 'screening.review'
    when p_action in ('customer.update','customer.note') then 'customers.manage'
    when p_action in ('case.create','case.transition','case.note','case.next_step') then 'cases.manage'
    when p_action='case.assign' then 'cases.assign'
    when p_action='settings.update' then 'settings.manage'
    when p_action='notifications.read' then 'screening.read'
  end;
  if permission is null then raise exception 'Unknown operation' using errcode='22023'; end if;
  perform ops.require_staff(permission);
  if p_payload is null or jsonb_typeof(p_payload)<>'object' or octet_length(p_payload::text)>6000 or p_key is null then
    raise exception 'Invalid command payload' using errcode='22023';
  end if;

  command_key_hash := encode(extensions.digest(p_key::text,'sha256'),'hex');
  digest := encode(extensions.digest(p_key::text || ':' || p_action || ':' || coalesce(p_id::text,'') || ':' || p_payload::text,'sha256'),'hex');
  insert into ops.idempotency_keys as existing(scope,key_hash,request_digest,expires_at)
    values (request_scope,command_key_hash,digest,now()+interval '24 hours')
    on conflict(scope,key_hash) do update set request_digest=excluded.request_digest,
      expires_at=excluded.expires_at,outcome_ref=null,response=null,created_at=now()
    where existing.expires_at <= now();
  select k.* into strict prior from ops.idempotency_keys k where k.scope=request_scope and k.key_hash=command_key_hash for update;
  if prior.request_digest is distinct from digest then raise exception 'IDEMPOTENCY_CONFLICT' using errcode='23505'; end if;
  if prior.response is not null then return prior.response; end if;

  entity_type := split_part(p_action,'.',1);
  expected_version := (p_payload->>'expectedVersion')::integer;
  if entity_type='screening' or p_action='case.create' then
    select r.* into screening from app.screening_requests r where r.id=p_id for update;
    if screening.id is null then raise exception 'NOT_FOUND' using errcode='P0002'; end if;
    if expected_version is distinct from screening.version then raise exception 'VERSION_CONFLICT' using errcode='40001'; end if;
    if p_action='case.create' then
      if screening.status<>'reviewed' or not exists (
        select 1 from app.screening_reviews r where r.screening_id=screening.id and r.outcome='case_ready'
      ) then raise exception 'A case-ready review is required' using errcode='23514'; end if;
      assigned := (p_payload->>'assigneeId')::uuid;
      if not ops.staff_eligible(assigned,'cases.manage') then raise exception 'Invalid case assignee' using errcode='22023'; end if;
      reviewer_note := ops.required_text(p_payload->>'reason',300);
      result_id := gen_random_uuid();
      insert into app.housing_cases(id,screening_id,assigned_to) values (result_id,screening.id,assigned);
      insert into app.case_status_history(case_id,to_state,actor_id,reason,version) values (result_id,'open',actor,reviewer_note,1);
      outcome := jsonb_build_object('id',result_id,'version',1);
    else
      if screening.status in ('closed','withdrawn') then raise exception 'Screening is closed' using errcode='23514'; end if;
      next_status := screening.status;
      assigned := screening.assigned_to;
      case p_action
        when 'screening.begin' then
          if screening.status not in ('submitted','needs_clarification') then
            raise exception 'Review cannot begin at the current state' using errcode='23514';
          end if;
          next_status := 'in_review';
          assigned := coalesce(assigned,actor);
        when 'screening.assign' then
          assigned := (p_payload->>'assigneeId')::uuid;
          if not ops.staff_eligible(assigned,'screening.review') then raise exception 'Invalid reviewer' using errcode='22023'; end if;
          perform ops.required_text(p_payload->>'reason',300);
          if assigned is distinct from screening.assigned_to then
            insert into app.notifications(recipient_id,kind,entity_id) values (assigned,'screening_assigned',p_id);
          end if;
          change_details := jsonb_build_object('previousAssignee',screening.assigned_to,'assignee',assigned);
        when 'screening.review' then
          review_outcome := p_payload->>'outcome';
          if screening.status<>'in_review' or review_outcome is null or review_outcome not in ('case_ready','needs_clarification','close') then
            raise exception 'Invalid manual review outcome' using errcode='23514';
          end if;
          next_status := case review_outcome when 'case_ready' then 'reviewed' when 'close' then 'closed' else 'needs_clarification' end;
          follow_up := (p_payload->>'followUpAt')::timestamptz;
          if review_outcome='needs_clarification' then
            follow_up := coalesce(follow_up,now()+make_interval(days => coalesce(
              (select (s.value::text)::integer from app.business_settings s where s.code='screening_follow_up_days'),5)));
          end if;
          insert into app.screening_reviews(screening_id,reviewer_id,outcome,internal_note,follow_up_at)
            values (p_id,actor,review_outcome,nullif(btrim(p_payload->>'note'),''),follow_up);
        when 'screening.note' then
          insert into app.screening_reviews(screening_id,reviewer_id,outcome,internal_note)
            values (p_id,actor,'note',ops.required_text(p_payload->>'note',1500));
        when 'screening.withdraw' then
          if ops.screening_case_exists(p_id) then
            raise exception 'Close the linked case separately' using errcode='23514';
          end if;
          insert into app.screening_reviews(screening_id,reviewer_id,outcome,internal_note)
            values (p_id,actor,'note',ops.required_text(p_payload->>'reason',300));
          next_status := 'withdrawn';
      end case;
      update app.screening_requests set assigned_to=assigned,status=next_status,version=screening.version+1 where id=p_id;
      if not found then raise exception 'STATE_CONFLICT' using errcode='40001'; end if;
      change_details := change_details || jsonb_build_object('from',screening.status,'to',next_status,'version',screening.version+1);
      outcome := jsonb_build_object('id',p_id,'version',screening.version+1);
    end if;
  elsif entity_type='customer' then
    if p_action='customer.note' then
      if not ops.customer_visible(p_id) then raise exception 'NOT_FOUND' using errcode='P0002'; end if;
      insert into app.customer_notes(customer_id,author_id,body) values (p_id,actor,ops.required_text(p_payload->>'note',1500));
    else
      select c.* into customer from app.customers c where c.id=p_id for update;
      if customer.id is null then raise exception 'NOT_FOUND' using errcode='P0002'; end if;
      if (p_payload->>'expectedUpdatedAt')::timestamptz is distinct from customer.updated_at then
        raise exception 'VERSION_CONFLICT' using errcode='40001';
      end if;
      update app.customers set first_name=ops.required_text(p_payload->>'firstName',80),
        last_name=ops.required_text(p_payload->>'lastName',80),
        email=case when customer.auth_user_id is not null then customer.email else nullif(lower(btrim(p_payload->>'email')),'') end,
        phone=nullif(btrim(p_payload->>'phone'),''),preference=p_payload->>'preference',status=p_payload->>'status',updated_at=clock_timestamp()
        where id=p_id;
      if not found then raise exception 'STATE_CONFLICT' using errcode='40001'; end if;
    end if;
    outcome := jsonb_build_object('id',p_id);
  elsif entity_type='case' then
    select h.* into housing_case from app.housing_cases h where h.id=p_id for update;
    if housing_case.id is null then raise exception 'NOT_FOUND' using errcode='P0002'; end if;
    if expected_version is distinct from housing_case.version then raise exception 'VERSION_CONFLICT' using errcode='40001'; end if;
    if housing_case.status in ('closed','completed') then raise exception 'Case is closed' using errcode='23514'; end if;
    case p_action
      when 'case.note' then
        insert into app.case_notes(case_id,author_id,body) values (p_id,actor,ops.required_text(p_payload->>'note',1500));
        update app.housing_cases set version=housing_case.version+1,updated_at=clock_timestamp() where id=p_id;
      when 'case.next_step' then
        update app.housing_cases set next_step=ops.required_text(p_payload->>'nextStep',400),
          version=housing_case.version+1,updated_at=clock_timestamp() where id=p_id;
      when 'case.assign' then
        assigned := (p_payload->>'assigneeId')::uuid;
        if not ops.staff_eligible(assigned,'cases.manage') then raise exception 'Invalid case assignee' using errcode='22023'; end if;
        perform ops.required_text(p_payload->>'reason',300);
        update app.housing_cases set assigned_to=assigned,version=housing_case.version+1,updated_at=clock_timestamp() where id=p_id;
        change_details := jsonb_build_object('previousAssignee',housing_case.assigned_to,'assignee',assigned);
      when 'case.transition' then
        next_status := p_payload->>'to';
        if not coalesce((next_status='searching' and housing_case.status='open')
          or (next_status='closed' and housing_case.status in ('open','searching')),false) then
          raise exception 'Case transition not available before verified matching and payments' using errcode='23514';
        end if;
        reviewer_note := ops.required_text(p_payload->>'reason',300);
        update app.housing_cases set status=next_status,version=housing_case.version+1,updated_at=clock_timestamp() where id=p_id;
        insert into app.case_status_history(case_id,from_state,to_state,actor_id,reason,version)
          values (p_id,housing_case.status,next_status,actor,reviewer_note,housing_case.version+1);
        change_details := jsonb_build_object('from',housing_case.status,'to',next_status);
    end case;
    outcome := jsonb_build_object('id',p_id,'version',housing_case.version+1);
  elsif p_action='settings.update' then
    selected_code := p_payload->>'code';
    update app.business_settings set value=p_payload->'value',version=version+1,edited_by=actor,updated_at=clock_timestamp()
      where code=selected_code and version=expected_version;
    get diagnostics affected = row_count;
    if affected<>1 then raise exception 'STATE_CONFLICT' using errcode='40001'; end if;
    outcome := jsonb_build_object('code',selected_code,'version',expected_version+1);
    change_details := jsonb_build_object('code',selected_code);
  else
    update app.notifications set read_at=coalesce(read_at,now()) where id=p_id and recipient_id=actor;
    if not found then raise exception 'NOT_FOUND' using errcode='P0002'; end if;
    outcome := jsonb_build_object('id',p_id);
  end if;

  if p_action<>'notifications.read' then
    insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome,details)
      values (actor,'staff',p_action,entity_type,result_id,p_key,'success',change_details);
  end if;
  update ops.idempotency_keys k set outcome_ref=result_id,response=outcome
    where k.scope=request_scope and k.key_hash=command_key_hash;
  return outcome;
end;
$$;
alter function public.admin_command(text,uuid,jsonb,uuid) owner to phs_staff;
revoke all on function public.admin_command(text,uuid,jsonb,uuid) from public, anon, authenticated, service_role;
grant execute on function public.admin_command(text,uuid,jsonb,uuid) to authenticated;

revoke create on schema public, ops from phs_staff;
commit;

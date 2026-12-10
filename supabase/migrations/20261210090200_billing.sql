begin;

insert into app.permissions(code,description) values
  ('quotes.manage','Prepare and publish quotes for scoped cases'),
  ('payments.record','Record manual payment evidence'),
  ('payments.verify','Independently verify or reverse manual payments');
insert into app.role_permissions(role_code,permission_code)
  select r.code,p.code from app.roles r cross join app.permissions p
  where (r.code='super_admin' and p.code in ('quotes.manage','payments.record','payments.verify'))
    or (r.code='admin' and p.code='quotes.manage')
    or (r.code='finance_officer' and p.code in ('payments.record','payments.verify'));

create table app.quotes (
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references app.housing_cases(id),
  match_id uuid not null,
  status text not null default 'draft' check (status in ('draft','published','accepted','superseded')),
  terms_version text,
  terms_text text,
  payment_instructions text,
  manual_method text,
  currency text not null default 'USD' check (currency='USD'),
  total_cents bigint not null default 0 check (total_cents between 0 and 1000000000),
  version integer not null default 1 check (version>0),
  expires_at timestamptz,
  published_at timestamptz,
  accepted_at timestamptz,
  accepted_by uuid references app.profiles(user_id),
  created_by uuid not null references app.profiles(user_id),
  created_at timestamptz not null default now(),
  foreign key (match_id,case_id) references app.housing_matches(id,case_id),
  check (status='draft' or (terms_version is not null and terms_text is not null and manual_method is not null
    and payment_instructions is not null and total_cents>0 and published_at is not null and expires_at>published_at)),
  check ((status='accepted') = (accepted_at is not null and accepted_by is not null))
);
create unique index quotes_current_case_idx on app.quotes(case_id) where status in ('published','accepted');
create index quotes_case_status_idx on app.quotes(case_id,status,created_at desc);
create index quotes_match_idx on app.quotes(match_id);

create table app.quote_items (
  id uuid primary key default gen_random_uuid(),
  quote_id uuid not null references app.quotes(id),
  service_id uuid not null references app.service_catalog(id),
  service_code text not null,
  label text not null,
  kind text not null check (kind in ('base','addon')),
  quantity smallint not null default 1 check (quantity=1),
  unit_cents bigint not null check (unit_cents between 1 and 100000000),
  line_cents bigint generated always as (quantity*unit_cents) stored,
  unique(quote_id,service_code)
);
create unique index quote_base_idx on app.quote_items(quote_id) where kind='base';
create index quote_items_service_idx on app.quote_items(service_id);

create sequence ops.invoice_reference_seq;
create table app.invoices (
  id uuid primary key default gen_random_uuid(),
  quote_id uuid not null unique references app.quotes(id),
  invoice_number text not null unique default ('PHS-INV-' || extract(year from timezone('UTC',now()))::text || '-' || nextval('ops.invoice_reference_seq')::text),
  currency text not null default 'USD' check (currency='USD'),
  total_cents bigint not null check (total_cents between 1 and 1000000000),
  verified_cents bigint not null default 0 check (verified_cents between 0 and total_cents),
  status text not null default 'unpaid' check (status in ('unpaid','part_paid','paid')),
  issued_at timestamptz not null default now(),
  settled_at timestamptz,
  check ((status='unpaid' and verified_cents=0 and settled_at is null)
    or (status='part_paid' and verified_cents between 1 and total_cents-1 and settled_at is null)
    or (status='paid' and verified_cents=total_cents and settled_at is not null))
);
create index invoices_status_idx on app.invoices(status,issued_at desc);

create table app.invoice_items (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references app.invoices(id),
  service_code text not null,
  label text not null,
  kind text not null check (kind in ('base','addon')),
  quantity smallint not null check (quantity=1),
  unit_cents bigint not null check (unit_cents between 1 and 100000000),
  line_cents bigint generated always as (quantity*unit_cents) stored,
  unique(invoice_id,service_code)
);

create table app.payments (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references app.invoices(id),
  method text not null check (method ~ '^[a-z][a-z0-9_]{1,39}$'),
  source text not null default 'manual' check (source='manual'),
  evidence_ref text not null check (evidence_ref ~ '^[A-Za-z0-9._-]{3,100}$'),
  amount_cents bigint not null check (amount_cents between 1 and 1000000000),
  currency text not null default 'USD' check (currency='USD'),
  status text not null default 'pending' check (status in ('pending','verified','rejected','reversed')),
  received_at timestamptz not null,
  recorder_id uuid not null references app.profiles(user_id),
  verifier_id uuid references app.profiles(user_id),
  verified_at timestamptz,
  review_reason text check (char_length(btrim(review_reason)) between 1 and 300),
  reversed_by uuid references app.profiles(user_id),
  reversed_at timestamptz,
  reversal_reason text check (char_length(btrim(reversal_reason)) between 1 and 300),
  created_at timestamptz not null default now(),
  check ((status='pending' and verifier_id is null and verified_at is null)
    or (status<>'pending' and verifier_id is not null and verifier_id<>recorder_id and verified_at is not null)),
  check ((status='reversed' and reversed_by is not null and reversed_by<>recorder_id
    and reversed_at is not null and reversed_at>=verified_at and reversal_reason is not null)
    or (status<>'reversed' and num_nonnulls(reversed_by,reversed_at,reversal_reason)=0))
);
create unique index payments_evidence_idx on app.payments(source,lower(evidence_ref));
create index payments_invoice_status_idx on app.payments(invoice_id,status);

do $$
declare t text;
begin
  foreach t in array array['quotes','quote_items','invoices','invoice_items','payments'] loop
    execute format('alter table app.%I enable row level security',t);
    execute format('alter table app.%I force row level security',t);
    execute format('revoke all on app.%I from public,anon,authenticated,service_role',t);
  end loop;
end
$$;
revoke all on sequence ops.invoice_reference_seq from public,anon,authenticated,service_role;

grant select on app.quotes,app.quote_items,app.invoices,app.invoice_items,app.payments to phs_staff;
grant insert,update on app.quotes to phs_staff;
grant insert,update on app.quote_items to phs_staff;
grant update(verified_cents,status,settled_at) on app.invoices to phs_staff;
grant insert on app.payments to phs_staff;
grant update(status,verifier_id,verified_at,review_reason,reversed_by,reversed_at,reversal_reason) on app.payments to phs_staff;
grant update(unit_cents,active,updated_at) on app.service_catalog to phs_staff;

create policy billing_catalog_write on app.service_catalog for update to phs_staff
  using (ops.has_permission('catalog.manage')) with check (ops.has_permission('catalog.manage'));
create policy billing_catalog_quote on app.service_catalog for select to phs_staff using (ops.has_permission('quotes.manage'));
create policy billing_quotes_read on app.quotes for select to phs_staff using (
  (ops.has_permission('quotes.manage') and ops.case_visible(case_id))
  or ((ops.has_permission('payments.record') or ops.has_permission('payments.verify')) and status='accepted')
);
create policy billing_quotes_insert on app.quotes for insert to phs_staff
  with check (ops.has_permission('quotes.manage') and ops.case_visible(case_id) and created_by=ops.actor_id());
create policy billing_quotes_update on app.quotes for update to phs_staff
  using (ops.has_permission('quotes.manage') and ops.case_visible(case_id))
  with check (ops.has_permission('quotes.manage') and ops.case_visible(case_id));
create policy billing_quote_items_read on app.quote_items for select to phs_staff
  using (exists(select 1 from app.quotes q where q.id=quote_id));
create policy billing_quote_items_insert on app.quote_items for insert to phs_staff
  with check (ops.has_permission('quotes.manage') and exists(select 1 from app.quotes q where q.id=quote_id and q.status='draft' and ops.case_visible(q.case_id)));
create policy billing_quote_items_update on app.quote_items for update to phs_staff
  using (ops.has_permission('quotes.manage') and exists(select 1 from app.quotes q where q.id=quote_id and q.status='draft' and ops.case_visible(q.case_id)))
  with check (ops.has_permission('quotes.manage') and exists(select 1 from app.quotes q where q.id=quote_id and q.status='draft' and ops.case_visible(q.case_id)));
create policy billing_invoices_read on app.invoices for select to phs_staff
  using (exists(select 1 from app.quotes q where q.id=quote_id));
create policy billing_invoices_update on app.invoices for update to phs_staff
  using (ops.has_permission('payments.verify')) with check (ops.has_permission('payments.verify'));
create policy billing_invoice_items_read on app.invoice_items for select to phs_staff
  using (exists(select 1 from app.invoices i where i.id=invoice_id));
create policy billing_payments_read on app.payments for select to phs_staff
  using ((ops.has_permission('payments.record') or ops.has_permission('payments.verify')) and exists(select 1 from app.invoices i where i.id=invoice_id));
create policy billing_payments_insert on app.payments for insert to phs_staff
  with check (ops.has_permission('payments.record') and recorder_id=ops.actor_id() and exists(select 1 from app.invoices i where i.id=invoice_id));
create policy billing_payments_update on app.payments for update to phs_staff
  using (ops.has_permission('payments.verify') and recorder_id<>ops.actor_id())
  with check (ops.has_permission('payments.verify') and recorder_id<>ops.actor_id()
    and case when status='reversed' then reversed_by=ops.actor_id() else verifier_id=ops.actor_id() end);
create policy billing_policy_staff on app.business_settings for select to phs_staff
  using (code in ('billing_policy','quote_valid_days') and ops.has_permission('quotes.manage'));
alter policy staff_settings_update on app.business_settings
  using (code in ('quote_valid_days','screening_follow_up_days') and ops.has_permission('settings.manage'))
  with check (code in ('quote_valid_days','screening_follow_up_days') and ops.has_permission('settings.manage') and edited_by=ops.actor_id());

-- Activated by a reviewed owner configuration only. Terms and instructions
-- are copied into a published offer and never read from mutable settings later.
alter table app.business_settings drop constraint business_settings_check;
alter table app.business_settings add check (
  case when code='billing_policy' then
    coalesce(jsonb_typeof(value)='object'
      and value->>'termsVersion' ~ '^[A-Za-z0-9._-]{1,64}$'
      and char_length(btrim(value->>'termsText')) between 1 and 12000
      and value->>'manualMethod' ~ '^[a-z][a-z0-9_]{1,39}$'
      and char_length(btrim(value->>'paymentInstructions')) between 1 and 2000,false)
  when jsonb_typeof(value)='number' and value::text ~ '^[0-9]{1,2}$' then
    (code='quote_valid_days' and (value::text)::integer between 1 and 30)
    or (code='screening_follow_up_days' and (value::text)::integer between 1 and 14)
  else false end
);
alter table ops.audit_logs drop constraint audit_logs_entity_type_check;
alter table ops.audit_logs add constraint audit_logs_entity_type_check
  check (entity_type in ('screening','customer','case','settings','catalog','staff','landlord','property','match','quote','payment'));

create table ops.billing_policy_versions (
  terms_version text primary key check (terms_version ~ '^[A-Za-z0-9._-]{1,64}$'),
  policy jsonb not null,
  created_at timestamptz not null default now()
);
alter table ops.billing_policy_versions enable row level security;
alter table ops.billing_policy_versions force row level security;
revoke all on ops.billing_policy_versions from public,anon,authenticated,service_role;

create function ops.configure_billing_policy(p_policy jsonb) returns void
language plpgsql set search_path='' as $$
begin
  if current_user<>'postgres' then raise exception 'Operator authorization required' using errcode='42501'; end if;
  insert into ops.billing_policy_versions(terms_version,policy) values(p_policy->>'termsVersion',p_policy)
    on conflict(terms_version) do nothing;
  if not exists(select 1 from ops.billing_policy_versions where terms_version=p_policy->>'termsVersion' and policy=p_policy) then
    raise exception 'Changed terms or payment instructions require a new version' using errcode='23514';
  end if;
  insert into app.business_settings as current_setting(code,value)
  values ('billing_policy',p_policy)
  on conflict(code) do update set value=excluded.value,version=current_setting.version+1,updated_at=now()
    where current_setting.value is distinct from excluded.value;
  if found then
    insert into ops.audit_logs(actor_kind,action,entity_type,correlation_id,outcome,details)
      values('operator','settings.billing_policy','settings',gen_random_uuid(),'success',
        jsonb_build_object('termsVersion',p_policy->>'termsVersion'));
  end if;
end
$$;
revoke all on function ops.configure_billing_policy(jsonb) from public,anon,authenticated,service_role;

grant create on schema public,ops to phs_staff;
create function public.billing_list(p_kind text,p_id uuid default null,p_after uuid default null,p_limit integer default 25) returns jsonb
language plpgsql stable security definer set search_path='' set jit=off as $$
declare result jsonb;
begin
  perform ops.validate_page(null,null,p_limit);
  if p_kind='quotes' then
    perform ops.require_staff('quotes.manage');
    select coalesce(jsonb_agg(to_jsonb(q) order by q.id),'[]') into result from (
      select q.id,q.case_id,q.match_id,q.status,q.version,q.total_cents,q.terms_version,q.expires_at,
        c.reference as case_reference,p.label as opportunity,ops.match_is_eligible(q.match_id,q.case_id) as eligible
      from app.quotes q join app.housing_cases c on c.id=q.case_id
      join app.housing_matches m on m.id=q.match_id join app.properties p on p.id=m.property_id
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
alter function public.billing_list(text,uuid,uuid,integer) owner to phs_staff;
revoke all on function public.billing_list(text,uuid,uuid,integer) from public,anon,authenticated,service_role;
grant execute on function public.billing_list(text,uuid,uuid,integer) to authenticated;

create function public.billing_command(p_action text,p_id uuid,p_payload jsonb,p_key uuid) returns jsonb
language plpgsql security definer set search_path='' set jit=off as $$
declare
  actor uuid := ops.actor_id();
  actor_scope text := 'staff:' || actor::text;
  target uuid := coalesce(p_id,p_key);
  prior jsonb;
  permission text;
  target_case uuid;
  target_match uuid;
  q app.quotes%rowtype;
  i app.invoices%rowtype;
  p app.payments%rowtype;
  policy jsonb;
  service_ids uuid[];
  selected integer;
  total bigint;
  amount bigint;
  days integer;
  decision text;
  result_version integer;
  result_status text;
  entity text := split_part(p_action,'.',1);
begin
  permission := case
    when p_action='catalog.update' then 'catalog.manage'
    when p_action in ('quote.draft','quote.publish','quote.supersede') then 'quotes.manage'
    when p_action='payment.record' then 'payments.record'
    when p_action='payment.review' then 'payments.verify'
  end;
  if permission is null or p_key is null or jsonb_typeof(p_payload) is distinct from 'object' or octet_length(p_payload::text)>6000 then
    raise exception 'Invalid billing command' using errcode='22023';
  end if;
  perform ops.require_staff(permission);
  prior := ops.reserve_actor_command(actor_scope,p_key,jsonb_build_array('billing',p_action,p_id,p_payload));
  if prior is not null then
    if entity='quote' and not exists (select 1 from app.quotes where id=(prior->>'id')::uuid and ops.case_visible(app.quotes.case_id)) then
      raise exception 'Quote unavailable' using errcode='P0002'; end if;
    return prior;
  end if;
  case p_action
    when 'catalog.update' then
      update app.service_catalog set unit_cents=(p_payload->>'unitCents')::bigint,
        active=(p_payload->>'active')::boolean,updated_at=clock_timestamp()
      where id=target and updated_at=(p_payload->>'expectedUpdatedAt')::timestamptz returning 1 into selected;
      if selected is null then raise exception 'VERSION_CONFLICT' using errcode='40001'; end if;
    when 'quote.draft' then
      target_case := (p_payload->>'caseId')::uuid;
      target_match := (p_payload->>'matchId')::uuid;
      perform 1 from app.housing_cases c where c.id=target_case and c.status in ('open','searching','matched') for update;
      if not found or not ops.match_is_eligible(target_match,target_case) then
        raise exception 'A verified opportunity for this case is required' using errcode='23514'; end if;
      if jsonb_typeof(p_payload->'serviceIds') is distinct from 'array' then
        raise exception 'Select services' using errcode='22023'; end if;
      select array_agg(s::uuid) into service_ids from jsonb_array_elements_text(p_payload->'serviceIds') s;
      if coalesce(cardinality(service_ids),0) not between 1 and 3 then raise exception 'Invalid service selection' using errcode='22023'; end if;
      insert into app.quotes(id,case_id,match_id,created_by) values(target,target_case,target_match,actor);
      insert into app.quote_items(quote_id,service_id,service_code,label,kind,unit_cents)
        select target,s.id,s.code,s.label,s.kind,s.unit_cents from app.service_catalog s where s.id=any(service_ids) and s.active;
      get diagnostics selected=row_count;
      if selected<>cardinality(service_ids) or not exists(select 1 from app.quote_items x where x.quote_id=target and x.kind='base') then
        raise exception 'Select one active base service and distinct add-ons' using errcode='23514'; end if;
      result_status := 'draft'; result_version := 1;
    when 'quote.publish','quote.supersede' then
      select app.quotes.case_id into target_case from app.quotes where id=target;
      perform 1 from app.housing_cases c where c.id=target_case for update;
      select * into q from app.quotes where id=target for update;
      if q.id is null or not ops.case_visible(q.case_id) then raise exception 'Quote unavailable' using errcode='P0002'; end if;
      if q.version is distinct from (p_payload->>'expectedVersion')::integer then raise exception 'VERSION_CONFLICT' using errcode='40001'; end if;
      if p_action='quote.supersede' then
        if q.status<>'published' then raise exception 'Only a published quote can be superseded' using errcode='23514'; end if;
        update app.quotes set status='superseded',version=version+1 where id=target returning status,version into result_status,result_version;
      else
        perform 1 from app.housing_matches m join app.properties property on property.id=m.property_id
          join app.landlords l on l.id=property.landlord_id where m.id=q.match_id for share of m,property,l;
        if q.status<>'draft' or not ops.match_is_eligible(q.match_id,q.case_id)
          or not exists(select 1 from app.housing_cases c where c.id=q.case_id and c.status in ('open','searching','matched')) then
          raise exception 'Quote or opportunity unavailable' using errcode='23514'; end if;
        select value into policy from app.business_settings where code='billing_policy';
        select (value::text)::integer into days from app.business_settings where code='quote_valid_days';
        if policy is null or days is null then raise exception 'Approved billing policy required' using errcode='23514'; end if;
        update app.quote_items x set unit_cents=s.unit_cents,label=s.label
          from app.service_catalog s where x.quote_id=target and s.id=x.service_id and s.active;
        get diagnostics selected=row_count;
        if selected<>(select count(*) from app.quote_items x where x.quote_id=target) then
          raise exception 'Quote contains a retired service' using errcode='23514'; end if;
        select sum(line_cents) into total from app.quote_items x where x.quote_id=target;
        update app.quotes set status='published',version=version+1,total_cents=total,terms_version=policy->>'termsVersion',
          terms_text=policy->>'termsText',manual_method=policy->>'manualMethod',payment_instructions=policy->>'paymentInstructions',
          published_at=now(),expires_at=now()+make_interval(days=>days) where id=target
          returning status,version into result_status,result_version;
      end if;
    when 'payment.record' then
      select * into i from app.invoices where id=p_id;
      amount := (p_payload->>'amountCents')::bigint;
      select * into q from app.quotes where id=i.quote_id;
      if i.id is null then raise exception 'Invoice unavailable' using errcode='P0002'; end if;
      if amount is null or amount<=0 or amount>i.total_cents-i.verified_cents
        or not coalesce((p_payload->>'receivedAt')::timestamptz between i.issued_at and now(),false) then
        raise exception 'Invalid payment amount or received time' using errcode='23514'; end if;
      target := p_key;
      insert into app.payments(id,invoice_id,method,evidence_ref,amount_cents,received_at,recorder_id)
        values(target,i.id,q.manual_method,btrim(p_payload->>'evidenceRef'),amount,(p_payload->>'receivedAt')::timestamptz,actor);
      result_status := 'pending';
    when 'payment.review' then
      select * into p from app.payments where id=target;
      if p.id is null then raise exception 'Payment unavailable' using errcode='P0002'; end if;
      if p.recorder_id=actor then raise exception 'A different verifier is required' using errcode='42501'; end if;
      select * into i from app.invoices where id=p.invoice_id for update;
      select * into p from app.payments where id=target for update;
      if p.status is distinct from p_payload->>'expectedStatus' then raise exception 'VERSION_CONFLICT' using errcode='40001'; end if;
      decision := p_payload->>'decision';
      if not coalesce((p.status='pending' and decision in ('verified','rejected')) or (p.status='verified' and decision='reversed'),false) then
        raise exception 'Invalid payment review' using errcode='23514'; end if;
      if decision='reversed' then
        update app.payments set status=decision,reversed_by=actor,reversed_at=clock_timestamp(),
          reversal_reason=ops.required_text(p_payload->>'reason',300) where id=target;
      else
        update app.payments set status=decision,verifier_id=actor,verified_at=clock_timestamp(),
          review_reason=ops.required_text(p_payload->>'reason',300) where id=target;
      end if;
      select coalesce(sum(amount_cents),0) into total from app.payments where invoice_id=i.id and status='verified';
      if total>i.total_cents then raise exception 'Payment exceeds outstanding balance' using errcode='23514'; end if;
      update app.invoices set verified_cents=total,status=case when total=0 then 'unpaid' when total<total_cents then 'part_paid' else 'paid' end,
        settled_at=case when total=total_cents then coalesce(settled_at,now()) end where id=i.id;
      result_status := decision;
  end case;
  insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome,details)
    values(actor,'staff',p_action,entity,target,p_key,'success',jsonb_strip_nulls(jsonb_build_object('status',result_status)));
  return ops.finish_actor_command(actor_scope,p_key,target,
    jsonb_strip_nulls(jsonb_build_object('id',target,'status',result_status,'version',result_version)));
end
$$;
alter function public.billing_command(text,uuid,jsonb,uuid) owner to phs_staff;
revoke all on function public.billing_command(text,uuid,jsonb,uuid) from public,anon,authenticated,service_role;
grant execute on function public.billing_command(text,uuid,jsonb,uuid) to authenticated;
revoke create on schema public,ops from phs_staff;

commit;

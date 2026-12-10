begin;

insert into app.permissions(code,description) values
  ('inventory.manage','Maintain landlord and rental opportunity records'),
  ('matches.manage','Verify and present opportunities for scoped cases');
insert into app.role_permissions(role_code,permission_code)
  select r.code,p.code from app.roles r cross join app.permissions p
  where r.code in ('super_admin','admin') and p.code in ('inventory.manage','matches.manage');

create table app.landlords (
  id uuid primary key default gen_random_uuid(),
  display_name text not null check (char_length(btrim(display_name)) between 1 and 120),
  contact_name text check (char_length(btrim(contact_name)) between 1 and 120),
  email text check (char_length(email) <= 254 and email ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'),
  phone text check (phone ~ '^\+[1-9][0-9]{7,14}$'),
  state text not null default 'active' check (state in ('active','inactive')),
  verified_at timestamptz,
  verified_by uuid references app.profiles(user_id),
  verification_ref text check (char_length(btrim(verification_ref)) between 1 and 160),
  version integer not null default 1 check (version > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (num_nonnulls(verified_at,verified_by,verification_ref) in (0,3)),
  check (state='active' or verified_at is null)
);
create index landlords_display_idx on app.landlords(lower(display_name),id);

create table app.properties (
  id uuid primary key default gen_random_uuid(),
  landlord_id uuid not null references app.landlords(id),
  label text not null check (char_length(btrim(label)) between 1 and 120),
  housing_type text not null check (housing_type in ('apartment','single_family','townhome','other')),
  address_line text not null check (char_length(btrim(address_line)) between 1 and 180),
  city text not null check (char_length(btrim(city)) between 1 and 100),
  region text not null check (region ~ '^[A-Z]{2}$'),
  postal_code text not null check (postal_code ~ '^[0-9]{5}(-[0-9]{4})?$'),
  bedrooms smallint not null check (bedrooms between 0 and 20),
  rent_cents bigint not null check (rent_cents between 1 and 100000000),
  deposit_cents bigint check (deposit_cents between 0 and 100000000),
  available_on date,
  requirements_summary text check (char_length(requirements_summary) <= 1000),
  source_url text check (char_length(source_url) <= 500 and source_url ~ '^https://[^[:space:]@]+$'),
  verified_at timestamptz,
  verified_by uuid references app.profiles(user_id),
  valid_until timestamptz,
  verification_ref text check (char_length(verification_ref) between 1 and 160),
  state text not null default 'candidate' check (state in ('candidate','verified','unavailable')),
  version integer not null default 1 check (version > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((verified_at is null and verified_by is null and valid_until is null and verification_ref is null)
    or (verified_at is not null and verified_by is not null and valid_until > verified_at and verification_ref is not null)),
  check (state <> 'verified' or verified_at is not null)
);
create index properties_landlord_idx on app.properties(landlord_id);
create index properties_area_idx on app.properties(region,city,state,bedrooms);

create table app.housing_matches (
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references app.housing_cases(id),
  property_id uuid not null references app.properties(id),
  state text not null default 'proposed' check (state in ('proposed','verified','presented','withdrawn')),
  rationale text not null check (char_length(btrim(rationale)) between 1 and 1000),
  verified_at timestamptz,
  presented_at timestamptz,
  created_by uuid not null references app.profiles(user_id),
  created_at timestamptz not null default now(),
  version integer not null default 1 check (version > 0),
  unique(case_id,property_id),
  unique(id,case_id),
  check (state not in ('verified','presented') or verified_at is not null),
  check (state <> 'presented' or (presented_at is not null and presented_at >= verified_at))
);
create index housing_matches_property_idx on app.housing_matches(property_id,state);
create index housing_matches_case_idx on app.housing_matches(case_id,state);

alter table app.landlords enable row level security;
alter table app.landlords force row level security;
alter table app.properties enable row level security;
alter table app.properties force row level security;
alter table app.housing_matches enable row level security;
alter table app.housing_matches force row level security;
revoke all on app.landlords,app.properties,app.housing_matches from public,anon,authenticated,service_role;
grant select,insert,update on app.landlords,app.properties,app.housing_matches to phs_staff;
create policy landlord_read on app.landlords for select to phs_staff
  using (ops.has_permission('inventory.manage') or ops.has_permission('matches.manage'));
create policy landlord_insert on app.landlords for insert to phs_staff with check (ops.has_permission('inventory.manage'));
create policy landlord_update on app.landlords for update to phs_staff
  using (ops.has_permission('inventory.manage')) with check (ops.has_permission('inventory.manage'));
create policy property_read on app.properties for select to phs_staff
  using (ops.has_permission('inventory.manage') or ops.has_permission('matches.manage'));
create policy property_insert on app.properties for insert to phs_staff with check (ops.has_permission('inventory.manage'));
create policy property_update on app.properties for update to phs_staff
  using (ops.has_permission('inventory.manage')) with check (ops.has_permission('inventory.manage'));
create policy match_read on app.housing_matches for select to phs_staff
  using (ops.has_permission('matches.manage') and ops.case_visible(case_id));
create policy match_insert on app.housing_matches for insert to phs_staff
  with check (ops.has_permission('matches.manage') and ops.case_visible(case_id) and created_by=ops.actor_id());
create policy match_update on app.housing_matches for update to phs_staff
  using (ops.has_permission('matches.manage') and ops.case_visible(case_id))
  with check (ops.has_permission('matches.manage') and ops.case_visible(case_id));
alter table ops.audit_logs drop constraint audit_logs_entity_type_check;
alter table ops.audit_logs add check (entity_type in ('screening','customer','case','settings','catalog','staff','landlord','property','match'));

grant create on schema public,ops to phs_staff;

create function ops.reserve_actor_command(p_scope text,p_key uuid,p_request jsonb) returns jsonb
language plpgsql set search_path='' as $$
declare
  command_hash text := encode(extensions.digest(p_key::text,'sha256'),'hex');
  fingerprint text := encode(extensions.digest(p_request::text,'sha256'),'hex');
  prior ops.idempotency_keys%rowtype;
begin
  insert into ops.idempotency_keys as k(scope,key_hash,request_digest,expires_at)
  values(p_scope,command_hash,fingerprint,now()+interval '24 hours')
  on conflict on constraint idempotency_keys_pkey do update
    set request_digest=excluded.request_digest,expires_at=excluded.expires_at,response=null,outcome_ref=null,created_at=now()
  where k.expires_at<=now();
  select k.* into strict prior from ops.idempotency_keys k
    where k.scope=p_scope and k.key_hash=command_hash for update;
  if prior.request_digest<>fingerprint then raise exception 'IDEMPOTENCY_CONFLICT' using errcode='23505'; end if;
  return prior.response;
end
$$;
alter function ops.reserve_actor_command(text,uuid,jsonb) owner to phs_staff;
revoke all on function ops.reserve_actor_command(text,uuid,jsonb) from public;

create function ops.finish_actor_command(p_scope text,p_key uuid,p_id uuid,p_result jsonb) returns jsonb
language sql set search_path='' as $$
  update ops.idempotency_keys k set response=p_result,outcome_ref=p_id
    where k.scope=p_scope and k.key_hash=encode(extensions.digest(p_key::text,'sha256'),'hex')
    returning k.response
$$;
alter function ops.finish_actor_command(text,uuid,uuid,jsonb) owner to phs_staff;
revoke all on function ops.finish_actor_command(text,uuid,uuid,jsonb) from public;

create function ops.property_is_available(p_id uuid) returns boolean
language sql stable set search_path='' as $$
  select exists (
    select 1 from app.properties p join app.landlords l on l.id=p.landlord_id
    where p.id=p_id and p.state='verified' and p.valid_until>now()
      and l.state='active' and p.verified_at>=l.verified_at
  )
$$;
alter function ops.property_is_available(uuid) owner to phs_staff;
revoke all on function ops.property_is_available(uuid) from public;

create function ops.match_is_eligible(p_id uuid,p_case uuid) returns boolean
language sql stable set search_path='' as $$
  select exists (
    select 1 from app.housing_matches m join app.properties p on p.id=m.property_id
    where m.id=p_id and m.case_id=p_case and m.state in ('verified','presented')
      and m.verified_at>=p.verified_at and ops.property_is_available(p.id)
  )
$$;
alter function ops.match_is_eligible(uuid,uuid) owner to phs_staff;
revoke all on function ops.match_is_eligible(uuid,uuid) from public;

create function public.inventory_list(p_kind text,p_query text default null,p_state text default null,
  p_case uuid default null,p_limit integer default 25,p_after uuid default null) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare
  q text := nullif(lower(btrim(p_query)),'');
  result jsonb;
begin
  perform ops.validate_page(q,null,p_limit);
  if p_kind='landlords' then
    perform ops.require_staff('inventory.manage');
    select coalesce(jsonb_agg(to_jsonb(l) order by l.id),'[]') into result from (
      select id,display_name,contact_name,email,phone,state,version,verified_at from app.landlords
      where (p_state is null or state=p_state) and (p_after is null or id>p_after)
        and (q is null or strpos(lower(concat_ws(' ',display_name,contact_name,email)),q)>0)
      order by id limit p_limit+1
    ) l;
  elsif p_kind='properties' then
    if not (ops.has_permission('inventory.manage') or ops.has_permission('matches.manage')) then
      raise exception 'Staff permission or MFA required' using errcode='42501';
    end if;
    select coalesce(jsonb_agg(to_jsonb(p) order by p.id),'[]') into result from (
      select p.id,p.landlord_id,l.display_name as landlord,p.label,p.housing_type,p.address_line,p.city,p.region,p.postal_code,
        p.bedrooms,p.rent_cents,p.deposit_cents,p.available_on,p.requirements_summary,p.source_url,
        p.verified_at,p.valid_until,p.state,p.version,ops.property_is_available(p.id) as eligible
      from app.properties p join app.landlords l on l.id=p.landlord_id
      where (p_state is null or p.state=p_state) and (p_after is null or p.id>p_after)
        and (q is null or strpos(lower(concat_ws(' ',p.label,p.city,p.region,p.postal_code)),q)>0)
      order by p.id limit p_limit+1
    ) p;
  elsif p_kind='matches' then
    perform ops.require_staff('matches.manage');
    select coalesce(jsonb_agg(to_jsonb(m) order by m.id),'[]') into result from (
      select m.id,m.case_id,m.property_id,c.reference,p.label,p.city,p.region,m.state,m.rationale,m.verified_at,
        m.presented_at,m.version,ops.match_is_eligible(m.id,m.case_id) as eligible
      from app.housing_matches m join app.housing_cases c on c.id=m.case_id join app.properties p on p.id=m.property_id
      where (p_case is null or m.case_id=p_case) and (p_state is null or m.state=p_state) and (p_after is null or m.id>p_after)
        and (q is null or strpos(lower(concat_ws(' ',c.reference,p.label,p.city)),q)>0)
      order by m.id limit p_limit+1
    ) m;
  else
    raise exception 'Unknown inventory list' using errcode='22023';
  end if;
  return jsonb_build_object('items',case when jsonb_array_length(result)>p_limit then result-p_limit else result end,
    'nextCursor',case when jsonb_array_length(result)>p_limit then result->(p_limit-1)->>'id' end);
end
$$;
alter function public.inventory_list(text,text,text,uuid,integer,uuid) owner to phs_staff;
revoke all on function public.inventory_list(text,text,text,uuid,integer,uuid) from public,anon,authenticated,service_role;
grant execute on function public.inventory_list(text,text,text,uuid,integer,uuid) to authenticated;

create function public.inventory_command(p_action text,p_id uuid,p_payload jsonb,p_key uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  actor uuid := ops.actor_id();
  target uuid := coalesce(p_id,p_key);
  entity text := split_part(p_action,'.',1);
  expected integer;
  state_change text;
  result_version integer;
  current_match app.housing_matches%rowtype;
  case_id uuid;
  actor_scope text := 'staff:' || actor::text;
  previous_result jsonb;
begin
  if entity='match' then perform ops.require_staff('matches.manage');
  else perform ops.require_staff('inventory.manage'); end if;
  if p_key is null or jsonb_typeof(p_payload) is distinct from 'object' or octet_length(p_payload::text)>6000 then
    raise exception 'Invalid inventory command' using errcode='22023';
  end if;
  previous_result := ops.reserve_actor_command(actor_scope,p_key,jsonb_build_array('inventory',p_action,p_id,p_payload));
  if previous_result is not null then
    if entity='match' and not exists (select 1 from app.housing_matches where id=(previous_result->>'id')::uuid) then
      raise exception 'Match unavailable' using errcode='P0002';
    end if;
    return previous_result;
  end if;
  expected := (p_payload->>'expectedVersion')::integer;
  state_change := p_payload->>'state';
  case p_action
    when 'landlord.save' then
      insert into app.landlords(id,display_name,contact_name,email,phone,state)
      select target,ops.required_text(p_payload->>'displayName',120),nullif(btrim(p_payload->>'contactName'),''),
        nullif(lower(btrim(p_payload->>'email')),''),nullif(btrim(p_payload->>'phone'),''),coalesce(state_change,'active')
      where p_id is null
      on conflict(id) do nothing returning version into result_version;
      if p_id is not null then
        update app.landlords set display_name=ops.required_text(p_payload->>'displayName',120),
          contact_name=nullif(btrim(p_payload->>'contactName'),''),email=nullif(lower(btrim(p_payload->>'email')),''),
          phone=nullif(btrim(p_payload->>'phone'),''),state=state_change,
          verified_at=null,verified_by=null,verification_ref=null,version=version+1,updated_at=now()
        where id=target and version=expected returning version into result_version;
      end if;
    when 'landlord.verify' then
      update app.landlords set verified_at=clock_timestamp(),verified_by=actor,
        verification_ref=ops.required_text(p_payload->>'evidence',160),version=version+1,updated_at=now()
      where id=target and version=expected and state='active' returning version into result_version;
    when 'property.save' then
      insert into app.properties(id,landlord_id,label,housing_type,address_line,city,region,postal_code,bedrooms,
        rent_cents,deposit_cents,available_on,requirements_summary,source_url)
      select target,(p_payload->>'landlordId')::uuid,ops.required_text(p_payload->>'label',120),p_payload->>'housingType',
        ops.required_text(p_payload->>'address',180),ops.required_text(p_payload->>'city',100),upper(p_payload->>'region'),
        p_payload->>'postalCode',(p_payload->>'bedrooms')::smallint,(p_payload->>'rentCents')::bigint,
        (p_payload->>'depositCents')::bigint,(p_payload->>'availableOn')::date,
        nullif(btrim(p_payload->>'requirements'),''),nullif(btrim(p_payload->>'sourceUrl'),'')
      where p_id is null
      on conflict(id) do nothing returning version into result_version;
      if p_id is not null then
        update app.properties set landlord_id=(p_payload->>'landlordId')::uuid,label=ops.required_text(p_payload->>'label',120),
          housing_type=p_payload->>'housingType',address_line=ops.required_text(p_payload->>'address',180),
          city=ops.required_text(p_payload->>'city',100),region=upper(p_payload->>'region'),postal_code=p_payload->>'postalCode',
          bedrooms=(p_payload->>'bedrooms')::smallint,rent_cents=(p_payload->>'rentCents')::bigint,deposit_cents=(p_payload->>'depositCents')::bigint,
          available_on=(p_payload->>'availableOn')::date,requirements_summary=nullif(btrim(p_payload->>'requirements'),''),
          source_url=nullif(btrim(p_payload->>'sourceUrl'),''),state='candidate',verified_at=null,verified_by=null,valid_until=null,verification_ref=null,
          version=version+1,updated_at=now()
        where id=target and version=expected returning version into result_version;
      end if;
    when 'property.verify','property.withdraw' then
      if p_action='property.verify' then
        if coalesce((p_payload->>'validUntil')::timestamptz,now())<=now()
          or (p_payload->>'validUntil')::timestamptz>now()+interval '30 days' then
          raise exception 'Verification requires a current availability window' using errcode='22023';
        end if;
        update app.properties p set state='verified',verified_at=clock_timestamp(),verified_by=actor,
          valid_until=(p_payload->>'validUntil')::timestamptz,verification_ref=ops.required_text(p_payload->>'evidence',160),
          version=version+1,updated_at=now()
        where p.id=target and p.version=expected
          and exists(select 1 from app.landlords l where l.id=p.landlord_id and l.state='active' and l.verified_at is not null)
        returning p.version into result_version;
      else
        update app.properties set state='unavailable',version=version+1,updated_at=now()
        where id=target and version=expected and state<>'unavailable' returning version into result_version;
      end if;
    when 'match.create' then
      case_id := (p_payload->>'caseId')::uuid;
      perform 1 from app.housing_cases c where c.id=case_id and c.status in ('open','searching','matched') for update;
      if not found then raise exception 'Case unavailable' using errcode='P0002'; end if;
      insert into app.housing_matches(id,case_id,property_id,rationale,created_by)
      values(target,case_id,(p_payload->>'propertyId')::uuid,ops.required_text(p_payload->>'rationale',1000),actor)
      returning version into result_version;
    when 'match.transition' then
      select m.* into current_match from app.housing_matches m where m.id=target for update;
      if current_match.id is null then raise exception 'Match unavailable' using errcode='P0002'; end if;
      if not coalesce((state_change='verified' and current_match.state in ('proposed','verified','presented')
          and ops.property_is_available(current_match.property_id))
        or (state_change='presented' and current_match.state='verified' and ops.match_is_eligible(target,current_match.case_id))
        or (state_change='withdrawn' and current_match.state<>'withdrawn'),false) then
        raise exception 'Invalid or stale opportunity transition' using errcode='23514';
      end if;
      if state_change<>'withdrawn' and not exists (
        select 1 from app.housing_cases c where c.id=current_match.case_id and c.status in ('open','searching','matched')
      ) then raise exception 'Case unavailable' using errcode='P0002'; end if;
      update app.housing_matches set state=state_change,version=version+1,
        verified_at=case when state_change='verified' then clock_timestamp() else verified_at end,
        presented_at=case when state_change='presented' then clock_timestamp() when state_change='verified' then null else presented_at end
      where id=target and version=expected returning version into result_version;
    else raise exception 'Unknown inventory command' using errcode='22023';
  end case;
  if result_version is null then raise exception 'VERSION_CONFLICT' using errcode='40001'; end if;
  insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome)
    values(actor,'staff',replace(p_action,'transition','changed'),entity,target,p_key,'success');
  return ops.finish_actor_command(actor_scope,p_key,target,jsonb_build_object('id',target,'version',result_version));
end
$$;
alter function public.inventory_command(text,uuid,jsonb,uuid) owner to phs_staff;
revoke all on function public.inventory_command(text,uuid,jsonb,uuid) from public,anon,authenticated,service_role;
grant execute on function public.inventory_command(text,uuid,jsonb,uuid) to authenticated;
revoke create on schema public,ops from phs_staff;

commit;

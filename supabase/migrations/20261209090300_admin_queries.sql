begin;
grant create on schema public, ops to phs_staff;
grant create on schema ops to phs_authz;

create function ops.screening_case_exists(screening uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select ops.screening_visible(screening) and exists (select 1 from app.housing_cases c where c.screening_id=screening)
$$;
alter function ops.screening_case_exists(uuid) owner to phs_authz;
revoke all on function ops.screening_case_exists(uuid) from public;
grant execute on function ops.screening_case_exists(uuid) to phs_staff;
revoke create on schema ops from phs_authz;

create function ops.require_staff(permission text) returns void
language plpgsql stable set search_path = '' as $$
begin
  if not ops.has_permission(permission) then
    raise exception 'Staff permission or MFA required' using errcode = '42501';
  end if;
end;
$$;
alter function ops.require_staff(text) owner to phs_staff;
revoke all on function ops.require_staff(text) from public;

create function ops.validate_page(p_query text, p_cursor text, p_limit integer) returns void
language plpgsql immutable set search_path = '' as $$
begin
  if coalesce(char_length(p_query),0) > 80 or coalesce(p_limit,0) not between 1 and 50
    or (p_cursor is not null and (char_length(p_cursor) > 90
      or split_part(p_cursor,'|',1) = '' or split_part(p_cursor,'|',2) = '' or split_part(p_cursor,'|',3) <> '')) then
    raise exception 'Invalid page parameters' using errcode = '22023';
  end if;
end;
$$;
alter function ops.validate_page(text,text,integer) owner to phs_staff;
revoke all on function ops.validate_page(text,text,integer) from public;

create function public.list_screenings(p_query text default null,p_status text default null,p_assigned uuid default null,p_sort text default 'newest',p_cursor text default null,p_limit integer default 25) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare query_text text := nullif(lower(btrim(p_query)),'');
begin
  perform ops.require_staff('screening.read');
  perform ops.validate_page(query_text,p_cursor,p_limit);
  if p_sort is null or p_sort not in ('newest','oldest') then raise exception 'Invalid sort' using errcode='22023'; end if;
  return (
    with picked as (
      select r.id,r.reference,r.status,r.submitted_at,r.assigned_to,r.city_or_area,r.budget_cents,
        concat_ws(' ',c.first_name,c.last_name) as customer_display,p.display_name as assigned_name
      from app.screening_requests r join app.customers c on c.id=r.customer_id
      left join app.profiles p on p.user_id=r.assigned_to
      where (p_status is null or r.status=p_status) and (p_assigned is null or r.assigned_to=p_assigned)
        and (query_text is null or strpos(lower(concat_ws(' ',r.reference,c.first_name,c.last_name,c.email,c.phone)),query_text)>0)
        and (p_cursor is null or (
          (p_sort='newest' and (r.submitted_at,r.id)<(split_part(p_cursor,'|',1)::timestamptz,split_part(p_cursor,'|',2)::uuid))
          or (p_sort='oldest' and (r.submitted_at,r.id)>(split_part(p_cursor,'|',1)::timestamptz,split_part(p_cursor,'|',2)::uuid))))
      order by case when p_sort='newest' then r.submitted_at end desc,case when p_sort='newest' then r.id end desc,
        case when p_sort='oldest' then r.submitted_at end,case when p_sort='oldest' then r.id end
      limit p_limit + 1
    ), numbered as (
      select *,row_number() over (order by case when p_sort='newest' then submitted_at end desc,case when p_sort='newest' then id end desc,
        case when p_sort='oldest' then submitted_at end,case when p_sort='oldest' then id end) as n from picked
    )
    select jsonb_build_object('items',coalesce(jsonb_agg(to_jsonb(numbered)-'n' order by n) filter(where n<=p_limit),'[]'::jsonb),
      'nextCursor',case when count(*)>p_limit then max(submitted_at::text||'|'||id::text) filter(where n=p_limit) end) from numbered
  );
end;
$$;

create function public.get_screening(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare result jsonb;
begin
  perform ops.require_staff('screening.read');
  select to_jsonb(r) || jsonb_build_object(
    'customer',jsonb_build_object('id',c.id,'first_name',c.first_name,'last_name',c.last_name,'email',c.email,'phone',c.phone,'preference',c.preference),
    'case_id',(select id from app.housing_cases where screening_id=r.id), 'has_case',ops.screening_case_exists(r.id),
    'reviews',coalesce((select jsonb_agg(to_jsonb(rev) order by rev.created_at desc,rev.id desc) from (
      select v.id,v.outcome,v.internal_note,v.follow_up_at,v.created_at,p.display_name as author
      from app.screening_reviews v left join app.profiles p on p.user_id=v.reviewer_id
      where v.screening_id=r.id order by v.created_at desc,v.id desc limit 100) rev),'[]'::jsonb),
    'activity',coalesce((select jsonb_agg(to_jsonb(event) order by event.created_at desc) from (
      select a.action,a.created_at,a.details from ops.audit_logs a where a.entity_type='screening'
        and a.entity_id=r.id order by a.created_at desc,a.id desc limit 50) event),'[]'::jsonb))
  into result from app.screening_requests r join app.customers c on c.id=r.customer_id where r.id=p_id;
  if result is null then raise exception 'NOT_FOUND' using errcode='P0002'; end if;
  return result;
end;
$$;

create function public.list_customers(p_query text default null,p_status text default null,p_cursor text default null,p_limit integer default 25) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare query_text text := nullif(lower(btrim(p_query)),'');
begin
  perform ops.require_staff('customers.manage');
  perform ops.validate_page(query_text,p_cursor,p_limit);
  return (
    with picked as (
      select id,first_name,last_name,email,phone,preference,status,updated_at from app.customers
      where (p_status is null or status=p_status)
        and (query_text is null or strpos(lower(concat_ws(' ',first_name,last_name,email,phone)),query_text)>0)
        and (p_cursor is null or (updated_at,id)<(split_part(p_cursor,'|',1)::timestamptz,split_part(p_cursor,'|',2)::uuid))
      order by updated_at desc,id desc limit p_limit + 1
    ), numbered as (select *,row_number() over(order by updated_at desc,id desc) as n from picked)
    select jsonb_build_object('items',coalesce(jsonb_agg(to_jsonb(numbered)-'n' order by n) filter(where n<=p_limit),'[]'::jsonb),
      'nextCursor',case when count(*)>p_limit then max(updated_at::text||'|'||id::text) filter(where n=p_limit) end) from numbered
  );
end;
$$;

create function public.get_customer(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare result jsonb;
begin
  perform ops.require_staff('customers.manage');
  select (to_jsonb(c)-'auth_user_id') || jsonb_build_object(
    'screenings',coalesce((select jsonb_agg(to_jsonb(a) order by a.submitted_at desc) from (
      select id,reference,status,submitted_at from app.screening_requests r where r.customer_id=c.id
      order by submitted_at desc,id desc limit 50) a),'[]'::jsonb),
    'cases',coalesce((select jsonb_agg(to_jsonb(a) order by a.updated_at desc) from (
      select h.id,h.reference,h.status,h.updated_at from app.housing_cases h join app.screening_requests r on r.id=h.screening_id
      where r.customer_id=c.id order by h.updated_at desc,h.id desc limit 50) a),'[]'::jsonb),
    'notes',coalesce((select jsonb_agg(to_jsonb(a) order by a.created_at desc) from (
      select n.id,n.body,n.created_at,p.display_name as author from app.customer_notes n left join app.profiles p on p.user_id=n.author_id
      where n.customer_id=c.id order by n.created_at desc,n.id desc limit 50) a),'[]'::jsonb),
    'activity',coalesce((select jsonb_agg(to_jsonb(a) order by a.created_at desc) from (
      select action,created_at from ops.audit_logs where entity_type='customer' and entity_id=c.id
      order by created_at desc,id desc limit 50) a),'[]'::jsonb)
  ) into result from app.customers c where c.id=p_id;
  if result is null then raise exception 'NOT_FOUND' using errcode='P0002'; end if;
  return result;
end;
$$;

create function public.list_cases(p_query text default null,p_status text default null,p_assigned uuid default null,p_cursor text default null,p_limit integer default 25) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare query_text text := nullif(lower(btrim(p_query)),'');
begin
  perform ops.require_staff('cases.manage');
  perform ops.validate_page(query_text,p_cursor,p_limit);
  return (
    with picked as (
      select h.id,h.reference,h.status,h.assigned_to,h.next_step,h.updated_at,
        concat_ws(' ',c.first_name,c.last_name) as customer_display,p.display_name as assigned_name
      from app.housing_cases h join app.screening_requests r on r.id=h.screening_id
      join app.customers c on c.id=r.customer_id left join app.profiles p on p.user_id=h.assigned_to
      where (p_status is null or h.status=p_status) and (p_assigned is null or h.assigned_to=p_assigned)
        and (query_text is null or strpos(lower(concat_ws(' ',h.reference,r.reference,c.first_name,c.last_name)),query_text)>0)
        and (p_cursor is null or (h.updated_at,h.id)<(split_part(p_cursor,'|',1)::timestamptz,split_part(p_cursor,'|',2)::uuid))
      order by h.updated_at desc,h.id desc limit p_limit + 1
    ), numbered as (select *,row_number() over(order by updated_at desc,id desc) as n from picked)
    select jsonb_build_object('items',coalesce(jsonb_agg(to_jsonb(numbered)-'n' order by n) filter(where n<=p_limit),'[]'::jsonb),
      'nextCursor',case when count(*)>p_limit then max(updated_at::text||'|'||id::text) filter(where n=p_limit) end) from numbered
  );
end;
$$;

create function public.get_case(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare result jsonb;
begin
  perform ops.require_staff('cases.manage');
  select to_jsonb(h) || jsonb_build_object(
    'screening_reference',r.reference,'customer_id',c.id,'customer_display',concat_ws(' ',c.first_name,c.last_name),
    'notes',coalesce((select jsonb_agg(to_jsonb(a) order by a.created_at desc) from (
      select n.id,n.body,n.created_at,p.display_name as author from app.case_notes n left join app.profiles p on p.user_id=n.author_id
      where n.case_id=h.id order by n.created_at desc,n.id desc limit 100) a),'[]'::jsonb),
    'history',coalesce((select jsonb_agg(to_jsonb(a) order by a.version desc) from (
      select s.id,s.from_state,s.to_state,s.reason,s.version,s.created_at,p.display_name as author
      from app.case_status_history s left join app.profiles p on p.user_id=s.actor_id
      where s.case_id=h.id order by s.version desc limit 100) a),'[]'::jsonb),
    'activity',coalesce((select jsonb_agg(to_jsonb(a) order by a.created_at desc) from (
      select action,created_at from ops.audit_logs where entity_type='case' and entity_id=h.id
      order by created_at desc,id desc limit 50) a),'[]'::jsonb)
  ) into result from app.housing_cases h join app.screening_requests r on r.id=h.screening_id
  join app.customers c on c.id=r.customer_id where h.id=p_id;
  if result is null then raise exception 'NOT_FOUND' using errcode='P0002'; end if;
  return result;
end;
$$;

create function public.admin_dashboard() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform ops.require_staff('dashboard.read');
  return jsonb_build_object(
    'screening', (select jsonb_build_object('total',count(*),'submitted',count(*) filter(where status='submitted'),
      'inReview',count(*) filter(where status='in_review'),'clarification',count(*) filter(where status='needs_clarification'))
      from app.screening_requests),
    'cases', (select jsonb_build_object('active',count(*) filter(where status not in ('closed','completed')),
      'completed',count(*) filter(where status='completed')) from app.housing_cases),
    'pendingFollowUps', (select count(*) from app.screening_requests r where r.status in ('in_review','needs_clarification')
      and (select v.follow_up_at from app.screening_reviews v where v.screening_id=r.id and v.outcome<>'note'
        order by v.created_at desc,v.id desc limit 1) <= now()),
    'recent', (select coalesce(jsonb_agg(to_jsonb(s) order by s.submitted_at desc),'[]'::jsonb) from (
      select id,reference,status,submitted_at from app.screening_requests order by submitted_at desc,id desc limit 7) s),
    'activity', (select coalesce(jsonb_agg(to_jsonb(a) order by a.created_at desc),'[]'::jsonb) from (
      select action,entity_type,outcome,created_at from ops.audit_logs order by created_at desc,id desc limit 7) a));
end;
$$;

create function public.staff_directory() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not (ops.has_permission('screening.review') or ops.has_permission('cases.assign')) then
    raise exception 'Staff permission or MFA required' using errcode='42501';
  end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id',user_id,'name',display_name,
    'screening',ops.staff_eligible(user_id,'screening.review'),'cases',ops.staff_eligible(user_id,'cases.manage'))
    order by display_name,user_id),'[]'::jsonb)
    from app.profiles where ops.staff_eligible(user_id,'screening.review') or ops.staff_eligible(user_id,'cases.manage'));
end;
$$;

create function public.read_notifications() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform ops.require_staff('screening.read');
  return jsonb_build_object('unread',(select count(*) from app.notifications where read_at is null),
    'items',(select coalesce(jsonb_agg(to_jsonb(n) order by n.created_at desc),'[]'::jsonb) from (
      select id,kind,created_at,read_at,case when ops.screening_visible(entity_id) then entity_id end as entity_id
      from app.notifications order by created_at desc,id desc limit 20) n));
end;
$$;

create function public.read_admin_settings() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not (ops.has_permission('settings.manage') or ops.has_permission('catalog.manage')) then
    raise exception 'Staff permission or MFA required' using errcode='42501';
  end if;
  return jsonb_build_object(
    'settings',(select coalesce(jsonb_agg(to_jsonb(s)-'edited_by' order by code),'[]'::jsonb) from app.business_settings s),
    'catalog',(select coalesce(jsonb_agg(to_jsonb(c) order by kind desc,unit_cents,code),'[]'::jsonb) from app.service_catalog c));
end;
$$;

alter function public.list_screenings(text,text,uuid,text,text,integer) owner to phs_staff;
revoke all on function public.list_screenings(text,text,uuid,text,text,integer) from public, anon, authenticated, service_role;
grant execute on function public.list_screenings(text,text,uuid,text,text,integer) to authenticated;
alter function public.get_screening(uuid) owner to phs_staff;
revoke all on function public.get_screening(uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_screening(uuid) to authenticated;
alter function public.list_customers(text,text,text,integer) owner to phs_staff;
revoke all on function public.list_customers(text,text,text,integer) from public, anon, authenticated, service_role;
grant execute on function public.list_customers(text,text,text,integer) to authenticated;
alter function public.get_customer(uuid) owner to phs_staff;
revoke all on function public.get_customer(uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_customer(uuid) to authenticated;
alter function public.list_cases(text,text,uuid,text,integer) owner to phs_staff;
revoke all on function public.list_cases(text,text,uuid,text,integer) from public, anon, authenticated, service_role;
grant execute on function public.list_cases(text,text,uuid,text,integer) to authenticated;
alter function public.get_case(uuid) owner to phs_staff;
revoke all on function public.get_case(uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_case(uuid) to authenticated;
alter function public.admin_dashboard() owner to phs_staff;
revoke all on function public.admin_dashboard() from public, anon, authenticated, service_role;
grant execute on function public.admin_dashboard() to authenticated;
alter function public.staff_directory() owner to phs_staff;
revoke all on function public.staff_directory() from public, anon, authenticated, service_role;
grant execute on function public.staff_directory() to authenticated;
alter function public.read_notifications() owner to phs_staff;
revoke all on function public.read_notifications() from public, anon, authenticated, service_role;
grant execute on function public.read_notifications() to authenticated;
alter function public.read_admin_settings() owner to phs_staff;
revoke all on function public.read_admin_settings() from public, anon, authenticated, service_role;
grant execute on function public.read_admin_settings() to authenticated;
revoke create on schema public, ops from phs_staff;
commit;

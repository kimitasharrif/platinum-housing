begin;
set local lock_timeout='5s';
revoke execute on function public.prepare_customer_invite(uuid,uuid) from authenticated;
grant create on schema public to phs_staff;

create function public.property_directory(p_filters jsonb default '{}',p_after uuid default null,p_property uuid default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare items jsonb; result jsonb; v_city text; v_region text; kind text; status text; v_bedrooms integer; minimum bigint; maximum bigint; search text;
begin
  perform ops.require_staff('inventory.manage');
  if jsonb_typeof(p_filters) is distinct from 'object' or octet_length(p_filters::text)>1200 then
    raise exception 'Invalid property filters' using errcode='22023';
  end if;
  v_city := nullif(lower(btrim(p_filters->>'city')),'');
  v_region := nullif(upper(btrim(p_filters->>'region')),'');
  kind := nullif(p_filters->>'type','');
  status := nullif(p_filters->>'state','');
  search := nullif(lower(btrim(p_filters->>'query')),'');
  v_bedrooms := (p_filters->>'bedrooms')::integer;
  minimum := (p_filters->>'minRent')::bigint;
  maximum := (p_filters->>'maxRent')::bigint;
  if char_length(v_city)>100 or char_length(search)>80 or v_region !~ '^[A-Z]{2}$'
    or kind not in ('apartment','single_family','townhome','other')
    or status not in ('candidate','verified','expired','review_required','unavailable')
    or v_bedrooms not between 0 and 20 or minimum not between 0 and 100000000
    or maximum not between 0 and 100000000 or maximum<minimum then
    raise exception 'Invalid property filters' using errcode='22023';
  end if;
  if p_property is not null then
    select jsonb_build_object('matches',coalesce(jsonb_agg(to_jsonb(m)),'[]')) into result from (
      select hm.id,hm.case_id,h.reference,hm.state
      from app.housing_matches hm join app.housing_cases h on h.id=hm.case_id
      where hm.property_id=p_property and ops.case_visible(h.id)
      order by hm.id limit 50
    ) m;
    return result;
  end if;
  with inventory as materialized (
    select p.id,p.landlord_id,l.display_name landlord,p.label,p.housing_type,p.address_line,p.city,p.region,p.postal_code,
      p.bedrooms,p.rent_cents,p.deposit_cents,p.available_on,p.requirements_summary,p.source_url,p.state,p.version,p.valid_until,
      ops.property_is_available(p.id) eligible,
      case when p.state='verified' and p.valid_until<=now() then 'expired'
        when p.state='verified' and not ops.property_is_available(p.id) then 'review_required' else p.state end directory_state
    from app.properties p join app.landlords l on l.id=p.landlord_id
  ), page as (
    select * from inventory p where (p_after is null or p.id>p_after)
      and (v_city is null or strpos(lower(p.city),v_city)>0)
      and (v_region is null or p.region=v_region)
      and (kind is null or p.housing_type=kind)
      and (v_bedrooms is null or p.bedrooms=v_bedrooms)
      and (minimum is null or p.rent_cents>=minimum)
      and (maximum is null or p.rent_cents<=maximum)
      and (status is null or p.directory_state=status)
      and (search is null or strpos(lower(concat_ws(' ',p.label,p.address_line,p.city,p.region,p.postal_code,p.landlord)),search)>0)
    order by p.id limit 26
  )
  select jsonb_build_object('items',(select coalesce(jsonb_agg(to_jsonb(p) order by p.id),'[]') from
    (select * from page order by id limit 25) p),
    'nextCursor',case when (select count(*) from page)>25 then (select id from page order by id offset 24 limit 1) end,
    'counts',(select jsonb_build_object('total',count(*),'verified',count(*) filter(where eligible),
      'candidate',count(*) filter(where directory_state in ('candidate','review_required')),
      'expired',count(*) filter(where directory_state='expired'),
      'unavailable',count(*) filter(where directory_state='unavailable')) from inventory))
  into items;
  return items;
end
$$;
alter function public.property_directory(jsonb,uuid,uuid) owner to phs_staff;
revoke all on function public.property_directory(jsonb,uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.property_directory(jsonb,uuid,uuid) to authenticated;
revoke create on schema public from phs_staff;

create function public.customer_activation_destination() returns jsonb
language sql stable security definer set search_path='' as $$
  select jsonb_build_object('caseId',h.id,'quoteId',
    (select q.id from ops.service_offers o join app.quotes q on q.id=o.quote_id
      where o.customer_id=c.id and q.case_id=h.id and q.status='published' and q.expires_at>now()
        and ops.service_opportunity_current(q.id) order by o.approved_at desc,q.id limit 1))
  from app.customers c join auth.users u on u.id=c.auth_user_id
  join lateral (
    select d.case_id from app.customer_invitations i join ops.customer_invitation_dispatches d on d.invitation_id=i.id
    where i.customer_id=c.id and i.expected_user_id=u.id and i.claimed_at is not null and d.state='provider_accepted'
    order by i.claimed_at desc,i.id limit 1
  ) invitation on true
  join app.housing_cases h on h.id=invitation.case_id
  join app.screening_requests s on s.id=h.screening_id and s.customer_id=c.id
  where u.id=ops.actor_id() and u.email_confirmed_at is not null and u.deleted_at is null and c.status='active'
$$;
revoke all on function public.customer_activation_destination() from public,anon,authenticated,service_role;
grant execute on function public.customer_activation_destination() to authenticated;
commit;

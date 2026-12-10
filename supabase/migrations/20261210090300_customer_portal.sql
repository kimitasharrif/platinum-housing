begin;

create role phs_customer nologin nobypassrls;
grant phs_customer to postgres;
grant usage on schema app,ops to phs_customer;
grant create on schema public,ops to phs_customer;
grant execute on function ops.actor_id() to phs_customer;

insert into app.permissions(code,description) values ('customers.invite','Prepare a portal invitation for a verified scoped customer');
insert into app.role_permissions(role_code,permission_code) values ('super_admin','customers.invite');

create table app.customer_invitations (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references app.customers(id),
  expected_user_id uuid not null references auth.users(id),
  destination text not null,
  expires_at timestamptz not null default now()+interval '1 day',
  claimed_at timestamptz,
  revoked_at timestamptz,
  created_at timestamptz not null default now(),
  check (expires_at>created_at),
  check (claimed_at is null or revoked_at is null)
);
create unique index customer_invites_pending_idx on app.customer_invitations(customer_id)
  where claimed_at is null and revoked_at is null;
create index customer_invites_owner_idx on app.customer_invitations(expected_user_id);
alter table app.customer_invitations enable row level security;
alter table app.customer_invitations force row level security;
revoke all on app.customer_invitations from public,anon,authenticated,service_role;
grant select(id,expected_user_id,expires_at,claimed_at,revoked_at) on app.customer_invitations to phs_customer;
create policy customer_invite_own on app.customer_invitations for select to phs_customer
  using (expected_user_id=ops.actor_id());

alter table ops.audit_logs drop constraint audit_logs_actor_kind_check;
alter table ops.audit_logs add check (actor_kind in ('staff','intake','operator','customer'));
alter table app.notifications drop constraint notifications_kind_check;
alter table app.notifications add check (kind in (
  'screening_received','screening_assigned','quote_published','quote_superseded','invoice_issued','invoice_paid','invoice_reopened'));

-- The operator pairs a specific verified Auth identity with a specific customer.
-- Knowing the contact email from an anonymous intake can never create an invite.
create function ops.prepare_customer_invitation(p_customer uuid,p_expected_user uuid) returns uuid
language plpgsql set search_path='' as $$
declare
  target app.customers%rowtype;
  confirmed_email text;
  invitation uuid;
begin
  if current_user<>'postgres' then raise exception 'Operator authorization required' using errcode='42501'; end if;
  select * into target from app.customers where id=p_customer for update;
  select lower(u.email) into confirmed_email from auth.users u
    where u.id=p_expected_user and u.email_confirmed_at is not null and u.deleted_at is null;
  if target.id is null or target.status<>'provisional' or target.auth_user_id is not null
    or confirmed_email is null or confirmed_email is distinct from target.email
    or exists (select 1 from app.customers c where c.auth_user_id=p_expected_user) then
    raise exception 'Verified, unbound customer identity required' using errcode='22023';
  end if;
  select id into invitation from app.customer_invitations where customer_id=target.id
    and expected_user_id=p_expected_user and destination=confirmed_email and claimed_at is null
    and revoked_at is null and expires_at>now();
  if found then return invitation; end if;
  update app.customer_invitations set revoked_at=now() where customer_id=target.id and claimed_at is null and revoked_at is null;
  insert into app.customer_invitations(customer_id,expected_user_id,destination)
    values(target.id,p_expected_user,confirmed_email) returning id into invitation;
  insert into ops.audit_logs(actor_kind,action,entity_type,entity_id,correlation_id,outcome)
    values('operator','customer.invited','customer',target.id,invitation,'success');
  return invitation;
end
$$;
revoke all on function ops.prepare_customer_invitation(uuid,uuid) from public,anon,authenticated,service_role;

create function public.prepare_customer_invite(p_customer uuid,p_expected_user uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare invitation uuid;
begin
  if not (ops.has_permission('customers.invite') and ops.customer_visible(p_customer)) then
    raise exception 'Invitation preparation unavailable' using errcode='42501';
  end if;
  invitation := ops.prepare_customer_invitation(p_customer,p_expected_user);
  insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome)
    values(ops.actor_id(),'staff','customer.invite_prepared','customer',p_customer,invitation,'success');
  return jsonb_build_object('id',invitation);
end
$$;
revoke all on function public.prepare_customer_invite(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.prepare_customer_invite(uuid,uuid) to authenticated;

create function public.claim_customer(p_invitation uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  actor uuid := ops.actor_id();
  invite app.customer_invitations%rowtype;
  target app.customers%rowtype;
  confirmed_email text;
begin
  select * into invite from app.customer_invitations where id=p_invitation and expected_user_id=actor;
  if invite.id is null then raise exception 'Invitation unavailable' using errcode='P0002'; end if;
  select * into target from app.customers where id=invite.customer_id for update;
  select * into invite from app.customer_invitations where id=p_invitation and expected_user_id=actor for update;
  select lower(u.email) into confirmed_email from auth.users u
    where u.id=actor and u.email_confirmed_at is not null and u.deleted_at is null;
  if confirmed_email is null or confirmed_email is distinct from invite.destination or invite.revoked_at is not null then
    raise exception 'Invitation unavailable' using errcode='P0002'; end if;
  if invite.claimed_at is not null or invite.expires_at<=now() or target.status<>'provisional'
    or target.auth_user_id is not null or target.email is distinct from confirmed_email then
    raise exception 'Invitation unavailable' using errcode='P0002';
  end if;
  insert into app.profiles(user_id,display_name) values(actor,left(concat_ws(' ',target.first_name,target.last_name),120))
    on conflict(user_id) do nothing;
  update app.customers set auth_user_id=actor,status='active',updated_at=now() where id=target.id;
  update app.customer_invitations set claimed_at=now() where id=invite.id;
  insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome)
    values(actor,'customer','customer.claimed','customer',target.id,invite.id,'success');
  return jsonb_build_object('customerId',target.id);
end
$$;
revoke all on function public.claim_customer(uuid) from public,anon,authenticated,service_role;
grant execute on function public.claim_customer(uuid) to authenticated;

grant select(id,auth_user_id,status) on app.customers to phs_customer;
grant select(id,customer_id,reference,status,submitted_at) on app.screening_requests to phs_customer;
grant select(id,screening_id,reference,status,next_step,updated_at) on app.housing_cases to phs_customer;
grant select(case_id,to_state,created_at) on app.case_status_history to phs_customer;
grant select(id,case_id,property_id,state,verified_at,presented_at) on app.housing_matches to phs_customer;
grant select(id,label,housing_type,city,region,bedrooms,rent_cents,deposit_cents,available_on) on app.properties to phs_customer;
grant select(id,case_id,match_id,status,terms_version,terms_text,payment_instructions,total_cents,version,expires_at,published_at) on app.quotes to phs_customer;
grant select(quote_id,service_code,label,kind,unit_cents,line_cents) on app.quote_items to phs_customer;
grant select on app.invoices,app.invoice_items to phs_customer;
grant select(id,invoice_id,amount_cents,status,received_at) on app.payments to phs_customer;
grant select on app.notifications to phs_customer;
grant update(read_at) on app.notifications to phs_customer;

create policy portal_customer on app.customers for select to phs_customer using (auth_user_id=ops.actor_id() and status='active');
create policy portal_screening on app.screening_requests for select to phs_customer
  using (exists(select 1 from app.customers c where c.id=customer_id));
create policy portal_case on app.housing_cases for select to phs_customer
  using (exists(select 1 from app.screening_requests s where s.id=screening_id));
create policy portal_history on app.case_status_history for select to phs_customer
  using (exists(select 1 from app.housing_cases c where c.id=case_id));
create policy portal_match on app.housing_matches for select to phs_customer
  using (state='presented' and exists(select 1 from app.housing_cases c where c.id=case_id));
create policy portal_property on app.properties for select to phs_customer
  using (exists(select 1 from app.housing_matches m where m.property_id=properties.id));
create policy portal_quote on app.quotes for select to phs_customer
  using (status in ('published','accepted','superseded') and exists(select 1 from app.housing_cases c where c.id=case_id));
create policy portal_quote_item on app.quote_items for select to phs_customer
  using (exists(select 1 from app.quotes q where q.id=quote_id));
create policy portal_invoice on app.invoices for select to phs_customer
  using (exists(select 1 from app.quotes q where q.id=quote_id));
create policy portal_invoice_item on app.invoice_items for select to phs_customer
  using (exists(select 1 from app.invoices i where i.id=invoice_id));
create policy portal_payment on app.payments for select to phs_customer
  using (exists(select 1 from app.invoices i where i.id=invoice_id));
create policy portal_notices on app.notifications for select to phs_customer
  using (recipient_id=ops.actor_id() and kind in ('quote_published','quote_superseded','invoice_issued','invoice_paid','invoice_reopened')
    and exists(select 1 from app.customers));
create policy portal_notice_ack on app.notifications for update to phs_customer
  using (recipient_id=ops.actor_id() and kind in ('quote_published','quote_superseded','invoice_issued','invoice_paid','invoice_reopened')
    and exists(select 1 from app.customers))
  with check (recipient_id=ops.actor_id() and exists(select 1 from app.customers));

create function ops.portal_opportunity_current(p_match uuid,p_case uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select exists (
    select 1 from app.housing_matches m join app.properties p on p.id=m.property_id
    join app.landlords l on l.id=p.landlord_id join app.housing_cases hc on hc.id=m.case_id
    join app.screening_requests s on s.id=hc.screening_id join app.customers c on c.id=s.customer_id
    where m.id=p_match and m.case_id=p_case and c.auth_user_id=ops.actor_id() and c.status='active'
      and m.state in ('verified','presented') and m.verified_at>=p.verified_at
      and p.state='verified' and p.valid_until>now() and l.state='active' and p.verified_at>=l.verified_at
      and hc.status not in ('completed','closed')
  )
$$;
revoke all on function ops.portal_opportunity_current(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function ops.portal_opportunity_current(uuid,uuid) to phs_customer;

create function public.portal_read(p_view text,p_id uuid default null) returns jsonb
language plpgsql stable security definer set search_path='' set jit=off as $$
declare
  result jsonb;
  case_row record;
  case_history jsonb;
  opportunities jsonb;
  quotes jsonb;
  invoices jsonb;
  can_progress boolean;
  outstanding boolean;
  settled boolean;
begin
  if p_view='invitation' then
    return (select jsonb_build_object('id',i.id,'expires_at',i.expires_at)
      from app.customer_invitations i where i.id=p_id and i.revoked_at is null and i.claimed_at is null and i.expires_at>now());
  end if;
  if not exists(select 1 from app.customers) then raise exception 'Customer access required' using errcode='42501'; end if;
  case p_view
    when 'summary' then
      result := jsonb_build_object(
        'screenings',(select coalesce(jsonb_agg(to_jsonb(s)),'[]') from (
          select id,reference,status,submitted_at from app.screening_requests order by submitted_at desc limit 50) s),
        'cases',(select coalesce(jsonb_agg(to_jsonb(c)),'[]') from (
          select id,reference,status,updated_at from app.housing_cases order by updated_at desc limit 50) c),
        'notifications',(select coalesce(jsonb_agg(to_jsonb(n)),'[]') from (
          select id,kind,entity_id,created_at,read_at from app.notifications order by created_at desc limit 50) n)
      );
    when 'case' then
      select id,reference,status,updated_at,next_step into case_row from app.housing_cases where id=p_id;
      if not found then raise exception 'Record unavailable' using errcode='P0002'; end if;

      select coalesce(jsonb_agg(jsonb_build_object('status',h.to_state,'at',h.created_at) order by h.created_at desc),'[]')
        into case_history from app.case_status_history h where h.case_id=p_id;
      select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'label',p.label,'city',p.city,'region',p.region,
        'bedrooms',p.bedrooms,'rent_cents',p.rent_cents,'deposit_cents',p.deposit_cents,'verified_at',m.verified_at)
        order by m.presented_at desc),'[]')
        into opportunities from app.housing_matches m join app.properties p on p.id=m.property_id
        where m.case_id=p_id and ops.portal_opportunity_current(m.id,m.case_id);
      select coalesce(jsonb_agg(jsonb_build_object('id',q.id,'status',q.status,'total_cents',q.total_cents)
        order by q.published_at desc),'[]')
        into quotes from app.quotes q where q.case_id=p_id;
      select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'number',i.invoice_number,'status',i.status)
        order by i.issued_at desc),'[]'),
        bool_or(i.status='paid' and ops.portal_opportunity_current(q.match_id,q.case_id)),
        bool_or(i.status<>'paid'),bool_or(i.status='paid')
        into invoices,can_progress,outstanding,settled
        from app.invoices i join app.quotes q on q.id=i.quote_id where q.case_id=p_id;

      result := jsonb_build_object('id',case_row.id,'reference',case_row.reference,'status',case_row.status,'updated_at',case_row.updated_at,
        'next_step',case
          when case_row.status in ('completed','closed') then 'Contact the housing team for follow-up.'
          when can_progress then coalesce(case_row.next_step,'Contact the housing team for the next application steps.')
          when outstanding then 'See your invoice for the current balance.'
          when settled then 'Contact the housing team to review the current opportunity.'
          else 'The housing team will update this case after reviewing your options.' end,
        'history',case_history,'opportunities',opportunities,'quotes',quotes,'invoices',invoices);
    when 'quote' then
      if not exists(select 1 from app.quotes where id=p_id) then
        raise exception 'Record unavailable' using errcode='P0002';
      end if;
      select jsonb_build_object('id',q.id,'case_id',q.case_id,'status',q.status,'total_cents',q.total_cents,
        'version',q.version,'terms_version',q.terms_version,'terms_text',q.terms_text,'expires_at',q.expires_at,
        'can_accept',q.status='published' and q.expires_at>now() and ops.portal_opportunity_current(q.match_id,q.case_id),
        'invoice_id',(select i.id from app.invoices i where i.quote_id=q.id),
        'items',(select coalesce(jsonb_agg(jsonb_build_object('label',x.label,'line_cents',x.line_cents) order by x.kind desc,x.service_code),'[]')
          from app.quote_items x where x.quote_id=q.id))
      into result from app.quotes q where q.id=p_id;
    when 'invoice' then
      if not exists(select 1 from app.invoices where id=p_id) then
        raise exception 'Record unavailable' using errcode='P0002';
      end if;
      select jsonb_build_object('id',i.id,'case_id',q.case_id,'number',i.invoice_number,'status',i.status,
        'total_cents',i.total_cents,'verified_cents',i.verified_cents,
        'payment_instructions',case when i.status<>'paid' and ops.portal_opportunity_current(q.match_id,q.case_id)
          then q.payment_instructions end,
        'items',(select coalesce(jsonb_agg(jsonb_build_object('label',x.label,'line_cents',x.line_cents) order by x.kind desc,x.service_code),'[]')
          from app.invoice_items x where x.invoice_id=i.id),
        'payments',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'amount_cents',p.amount_cents,'status',p.status,'received_at',p.received_at)
          order by p.received_at desc),'[]') from app.payments p where p.invoice_id=i.id))
      into result from app.invoices i join app.quotes q on q.id=i.quote_id where i.id=p_id;
    else raise exception 'Unknown portal view' using errcode='22023';
  end case;
  if result is null then raise exception 'Record unavailable' using errcode='P0002'; end if;
  return result;
end
$$;
alter function public.portal_read(text,uuid) owner to phs_customer;
revoke all on function public.portal_read(text,uuid) from public,anon,authenticated,service_role;
grant execute on function public.portal_read(text,uuid) to authenticated;

create function public.portal_mark_read(p_id uuid) returns boolean
language plpgsql security definer set search_path='' as $$
begin
  update app.notifications set read_at=coalesce(read_at,now()) where id=p_id;
  return found;
end
$$;
alter function public.portal_mark_read(uuid) owner to phs_customer;
revoke all on function public.portal_mark_read(uuid) from public,anon,authenticated,service_role;
grant execute on function public.portal_mark_read(uuid) to authenticated;
revoke create on schema public,ops from phs_customer;

create function public.accept_quote(p_quote uuid,p_expected_version integer,p_terms_version text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  actor uuid := ops.actor_id();
  target_case uuid;
  q app.quotes%rowtype;
  invoice uuid;
  correlation uuid := gen_random_uuid();
begin
  select c.id into target_case from app.quotes x join app.housing_cases c on c.id=x.case_id
    join app.screening_requests s on s.id=c.screening_id join app.customers customer on customer.id=s.customer_id
    where x.id=p_quote and customer.auth_user_id=actor and customer.status='active' and x.status in ('published','accepted')
    for share of customer for update of c;
  if target_case is null then raise exception 'Quote unavailable' using errcode='P0002'; end if;
  select * into strict q from app.quotes where id=p_quote for update;
  if q.status='accepted' and q.accepted_by=actor and p_expected_version=q.version-1 and p_terms_version=q.terms_version then
    select id into strict invoice from app.invoices where quote_id=q.id;
    return jsonb_build_object('invoiceId',invoice);
  end if;
  if q.version is distinct from p_expected_version or q.terms_version is distinct from p_terms_version then
    raise exception 'VERSION_CONFLICT' using errcode='40001'; end if;
  perform 1 from app.housing_matches m join app.properties p on p.id=m.property_id
    join app.landlords l on l.id=p.landlord_id where m.id=q.match_id for share of m,p,l;
  if q.status<>'published' or q.expires_at<=now() or not ops.portal_opportunity_current(q.match_id,q.case_id) then
    raise exception 'Quote or opportunity unavailable' using errcode='23514'; end if;
  update app.quotes set status='accepted',accepted_by=actor,accepted_at=now(),version=version+1 where id=q.id;
  insert into app.invoices(quote_id,total_cents) values(q.id,q.total_cents) returning id into invoice;
  insert into app.invoice_items(invoice_id,service_code,label,kind,quantity,unit_cents)
    select invoice,service_code,label,kind,quantity,unit_cents from app.quote_items where quote_id=q.id;
  insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome)
    values(actor,'customer','quote.accepted','quote',q.id,correlation,'success');
  return jsonb_build_object('invoiceId',invoice);
end
$$;
revoke all on function public.accept_quote(uuid,integer,text) from public,anon,authenticated,service_role;
grant execute on function public.accept_quote(uuid,integer,text) to authenticated;

create function ops.notify_billing_customer() returns trigger
language plpgsql security definer set search_path='' as $$
declare
  recipient uuid;
  target_case uuid;
  notice text;
begin
  if tg_table_name='quotes' then
    if new.status=old.status or new.status not in ('published','superseded') then return null; end if;
    target_case := new.case_id;
    notice := 'quote_' || new.status;
  else
    if tg_op='INSERT' then notice := 'invoice_issued';
    elsif new.status='paid' and old.status<>'paid' then notice := 'invoice_paid';
    elsif old.status='paid' and new.status<>'paid' then notice := 'invoice_reopened';
    else return null; end if;
    select q.case_id into target_case from app.quotes q where q.id=new.quote_id;
  end if;
  select customer.auth_user_id into recipient from app.housing_cases c
    join app.screening_requests s on s.id=c.screening_id join app.customers customer on customer.id=s.customer_id
    where c.id=target_case and customer.status='active';
  if recipient is not null then insert into app.notifications(recipient_id,kind,entity_id) values(recipient,notice,new.id); end if;
  return null;
end
$$;
revoke all on function ops.notify_billing_customer() from public,anon,authenticated,service_role;
create trigger quote_notify after update of status on app.quotes for each row execute function ops.notify_billing_customer();
create trigger invoice_notify after insert or update of status on app.invoices for each row execute function ops.notify_billing_customer();

grant create on schema public to phs_staff;
create function public.audit_list(p_after text default null,p_limit integer default 25) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare items jsonb;
begin
  perform ops.require_staff('audit.read');
  perform ops.validate_page(null,p_after,p_limit);
  select coalesce(jsonb_agg(to_jsonb(a) order by a.created_at desc,a.id desc),'[]') into items from (
    select id,created_at,actor_kind,action,entity_type,entity_id,outcome
    from ops.audit_logs
    where p_after is null or (created_at,id)<(split_part(p_after,'|',1)::timestamptz,split_part(p_after,'|',2)::uuid)
    order by created_at desc,id desc limit p_limit+1
  ) a;
  return jsonb_build_object('items',case when jsonb_array_length(items)>p_limit then items-p_limit else items end,
    'nextCursor',case when jsonb_array_length(items)>p_limit then (items->(p_limit-1)->>'created_at')||'|'||(items->(p_limit-1)->>'id') end);
end
$$;
alter function public.audit_list(text,integer) owner to phs_staff;
revoke all on function public.audit_list(text,integer) from public,anon,authenticated,service_role;
grant execute on function public.audit_list(text,integer) to authenticated;
revoke create on schema public from phs_staff;

commit;

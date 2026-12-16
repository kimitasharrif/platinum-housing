begin;
set local lock_timeout='5s';

create table ops.manual_payment_evidence (
  payment_id uuid primary key references app.payments(id),
  note text check (char_length(note) between 10 and 400),
  media_type text check (media_type in ('image/png','image/jpeg')),
  attachment bytea check (octet_length(attachment) between 4 and 2097152),
  purged_at timestamptz,
  check ((media_type is null)=(attachment is null)),
  check ((purged_at is null and (note is not null or attachment is not null))
    or (purged_at is not null and note is null and attachment is null))
);
alter table ops.manual_payment_evidence enable row level security;
alter table ops.manual_payment_evidence force row level security;
revoke all on ops.manual_payment_evidence from public,anon,authenticated,service_role;

create function public.submit_manual_payment(
  p_invoice uuid,p_request uuid,p_reference text,p_amount_cents bigint,p_paid_at timestamptz,
  p_evidence_note text default null,p_media_type text default null,p_attachment text default null
) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  actor uuid:=ops.actor_id();
  invoice app.invoices%rowtype;
  method text;
  payment_ref text:=nullif(btrim(p_reference),'');
  evidence_note text:=nullif(btrim(p_evidence_note),'');
  proof bytea;
  prior jsonb;
  pending_cents bigint;
  pending_count integer;
begin
  if actor is null or exists(select 1 from app.user_roles where user_id=actor) then
    raise exception 'Customer portal access required' using errcode='42501';
  end if;
  if p_invoice is null or p_request is null or payment_ref is null or payment_ref !~ '^[A-Za-z0-9._-]{3,100}$'
    or p_amount_cents is null or p_amount_cents not between 1 and 1000000000
    or p_paid_at is null or not isfinite(p_paid_at) then
    raise exception 'Enter the payment reference, amount and date' using errcode='22023';
  end if;
  if evidence_note is not null and char_length(evidence_note) not between 10 and 400 then
    raise exception 'Provide 10 to 400 characters of payment evidence details' using errcode='22023';
  end if;
  if (p_attachment is null)<>(p_media_type is null) or
    (p_attachment is not null and (p_media_type not in ('image/png','image/jpeg')
      or length(p_attachment) not between 8 and 2796204 or p_attachment !~ '^[A-Za-z0-9+/]+={0,2}$'))
    or (p_attachment is null and evidence_note is null) then
    raise exception 'Provide payment evidence details or a PNG or JPEG image up to 2 MB' using errcode='22023';
  end if;

  select i.* into invoice from app.invoices i join app.quotes q on q.id=i.quote_id
    join app.housing_cases h on h.id=q.case_id join app.screening_requests s on s.id=h.screening_id
    join app.customers c on c.id=s.customer_id join auth.users u on u.id=c.auth_user_id
    where i.id=p_invoice and c.auth_user_id=actor and c.status='active' and u.email_confirmed_at is not null
      and u.deleted_at is null and not u.is_anonymous and q.status='accepted' and q.accepted_by=actor
      and q.terms_version is not null and q.manual_method is not null and length(btrim(q.payment_instructions))>0
    for share of c for update of i;
  if not found then raise exception 'Invoice unavailable' using errcode='P0002'; end if;

  if p_attachment is not null then
    begin
      proof:=decode(p_attachment,'base64');
    exception when invalid_parameter_value or invalid_text_representation then
      raise exception 'Upload a valid PNG or JPEG image up to 2 MB' using errcode='22023';
    end;
    if octet_length(proof)>2097152
      or (p_media_type='image/png' and substring(proof from 1 for 8)<>decode('89504e470d0a1a0a','hex'))
      or (p_media_type='image/jpeg' and (substring(proof from 1 for 3)<>decode('ffd8ff','hex')
        or substring(proof from greatest(octet_length(proof)-1,1))<>decode('ffd9','hex'))) then
      raise exception 'Upload a valid PNG or JPEG image up to 2 MB' using errcode='22023';
    end if;
  end if;
  prior:=ops.reserve_actor_command('customer:'||actor,p_request,jsonb_build_array('manual_payment',p_invoice,payment_ref,
    p_amount_cents,p_paid_at,evidence_note,p_media_type,encode(extensions.digest(proof,'sha256'),'hex')));
  if prior is not null then return prior; end if;

  if p_paid_at<date_trunc('minute',invoice.issued_at)
    or p_paid_at>clock_timestamp() then
    raise exception 'Use the date and time the payment was made, after the invoice was issued' using errcode='22023';
  end if;
  select coalesce(sum(amount_cents),0),count(*) into pending_cents,pending_count
    from app.payments where invoice_id=p_invoice and status='pending' and source='manual';
  if pending_count>=10 then
    raise exception 'Check your pending submissions before reporting another payment' using errcode='23514';
  end if;
  if p_amount_cents>invoice.total_cents-invoice.verified_cents-pending_cents then
    raise exception 'The amount exceeds the balance available to report after pending payments' using errcode='23514';
  end if;
  select manual_method into strict method from app.quotes where id=invoice.quote_id;
  begin
    insert into app.payments(id,invoice_id,method,evidence_ref,amount_cents,received_at,recorder_id)
      values(p_request,p_invoice,method,payment_ref,p_amount_cents,p_paid_at,actor);
  exception when unique_violation then
    raise exception 'This payment reference or request is already recorded' using errcode='23505';
  end;
  insert into ops.manual_payment_evidence(payment_id,note,media_type,attachment)
    values(p_request,evidence_note,p_media_type,proof);
  insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome,details)
    values(actor,'customer','payment.submitted','payment',p_request,p_request,'success',
      jsonb_build_object('status','pending','invoiceId',p_invoice,'hasAttachment',proof is not null));
  return ops.finish_actor_command('customer:'||actor,p_request,p_request,jsonb_build_object('id',p_request,'status','pending'));
end
$$;
revoke all on function public.submit_manual_payment(uuid,uuid,text,bigint,timestamptz,text,text,text)
  from public,anon,authenticated,service_role;
grant execute on function public.submit_manual_payment(uuid,uuid,text,bigint,timestamptz,text,text,text)
  to authenticated;

create function public.review_manual_payment_evidence(p_payment uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare evidence ops.manual_payment_evidence%rowtype;
begin
  perform ops.require_staff('payments.verify');
  select e.* into evidence from ops.manual_payment_evidence e join app.payments p on p.id=e.payment_id
    join app.invoices i on i.id=p.invoice_id join app.quotes q on q.id=i.quote_id
    where e.payment_id=p_payment and p.source='manual' and q.status='accepted'
      and (p.status='pending' or p.verified_at>now()-interval '30 days');
  if not found or evidence.purged_at is not null then return null; end if;
  insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,entity_id,correlation_id,outcome)
    values(ops.actor_id(),'staff','payment.evidence_read','payment',p_payment,gen_random_uuid(),'success');
  return jsonb_build_object('note',evidence.note,'mediaType',evidence.media_type,'attachment',encode(evidence.attachment,'base64'));
end
$$;
revoke all on function public.review_manual_payment_evidence(uuid) from public,anon,authenticated,service_role;
grant execute on function public.review_manual_payment_evidence(uuid) to authenticated;

-- An operator may clear proof after the review retention window without changing the ledger.
create function ops.purge_manual_payment_evidence(p_limit integer) returns integer
language plpgsql set search_path='' as $$
declare removed integer;
begin
  if current_user<>'postgres' then raise exception 'Operator authorization required' using errcode='42501'; end if;
  if p_limit is null or p_limit not between 1 and 500 then raise exception 'Invalid batch size' using errcode='22023'; end if;
  with expired as (
    select e.payment_id from ops.manual_payment_evidence e join app.payments p on p.id=e.payment_id
    where e.purged_at is null and p.verified_at<=now()-interval '30 days'
    order by p.verified_at,e.payment_id limit p_limit for update of e skip locked
  )
  update ops.manual_payment_evidence e set note=null,media_type=null,attachment=null,purged_at=clock_timestamp()
    from expired where e.payment_id=expired.payment_id;
  get diagnostics removed=row_count;
  if removed>0 then
    insert into ops.audit_logs(actor_kind,action,entity_type,correlation_id,outcome,details)
      values('operator','payment.evidence_purged','payment',gen_random_uuid(),'success',jsonb_build_object('count',removed));
  end if;
  return removed;
end
$$;
revoke all on function ops.purge_manual_payment_evidence(integer) from public,anon,authenticated,service_role;

grant select(manual_method) on app.quotes to phs_customer;
grant select(source,evidence_ref) on app.payments to phs_customer;

create or replace function public.portal_read(p_view text,p_id uuid default null) returns jsonb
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
  catalog_processing boolean;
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
        bool_or(i.status<>'paid'),bool_or(i.status='paid'),bool_or(i.status='paid' and q.match_id is null)
        into invoices,can_progress,outstanding,settled,catalog_processing
        from app.invoices i join app.quotes q on q.id=i.quote_id where q.case_id=p_id;

      result := jsonb_build_object('id',case_row.id,'reference',case_row.reference,'status',case_row.status,'updated_at',case_row.updated_at,
        'next_step',case
          when case_row.status in ('completed','closed') then 'Contact the housing team for follow-up.'
          when can_progress then coalesce(case_row.next_step,'Contact the housing team for the next application steps.')
          when outstanding then 'See your invoice for the current balance.'
          when catalog_processing then 'The housing team can now process your paid housing assistance service.'
          when settled then 'Contact the housing team to review the current opportunity.'
          else 'The housing team will update this case after reviewing your options.' end,
        'history',case_history,'opportunities',opportunities,'quotes',quotes,'invoices',invoices);
    when 'quote' then
      if not exists(select 1 from app.quotes where id=p_id) then
        raise exception 'Record unavailable' using errcode='P0002';
      end if;
      select jsonb_build_object('id',q.id,'case_id',q.case_id,'status',q.status,'total_cents',q.total_cents,
        'version',q.version,'terms_version',q.terms_version,'terms_text',q.terms_text,'expires_at',q.expires_at,
        'can_accept',q.status='published' and q.expires_at>now() and ops.portal_service_quote_current(q.id,q.match_id,q.case_id),
        'invoice_id',(select i.id from app.invoices i where i.quote_id=q.id),
        'items',(select coalesce(jsonb_agg(jsonb_build_object('label',x.label,'line_cents',x.line_cents) order by x.kind desc,x.service_code),'[]')
          from app.quote_items x where x.quote_id=q.id))
        ||coalesce(ops.portal_quotation_price(q.id),'{}'::jsonb)
      into result from app.quotes q where q.id=p_id;
    when 'invoice' then
      if not exists(select 1 from app.invoices where id=p_id) then
        raise exception 'Record unavailable' using errcode='P0002';
      end if;
      select jsonb_build_object('id',i.id,'case_id',q.case_id,'number',i.invoice_number,'status',i.status,
        'total_cents',i.total_cents,'verified_cents',i.verified_cents,
        'issued_at',i.issued_at,'manual_method',q.manual_method,
        'payment_instructions',case when i.status<>'paid' and ops.portal_service_quote_current(q.id,q.match_id,q.case_id)
          then q.payment_instructions end,
        'items',(select coalesce(jsonb_agg(jsonb_build_object('label',x.label,'line_cents',x.line_cents) order by x.kind desc,x.service_code),'[]')
          from app.invoice_items x where x.invoice_id=i.id),
        'payments',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'amount_cents',p.amount_cents,'status',p.status,'received_at',p.received_at,
          'source',p.source,'reference',case when p.source='manual' then p.evidence_ref end)
          order by p.received_at desc),'[]') from app.payments p where p.invoice_id=i.id))
      into result from app.invoices i join app.quotes q on q.id=i.quote_id where i.id=p_id;
    else raise exception 'Unknown portal view' using errcode='22023';
  end case;
  if result is null then raise exception 'Record unavailable' using errcode='P0002'; end if;
  return result;
end
$$;

create or replace function public.billing_list(p_kind text,p_id uuid default null,p_after uuid default null,p_limit integer default 25) returns jsonb
language plpgsql stable security definer set search_path='' set jit=off as $$
declare result jsonb;
begin
  perform ops.validate_page(null,null,p_limit);
  if p_kind='quotes' then
    perform ops.require_staff('quotes.manage');
    select coalesce(jsonb_agg(to_jsonb(q) order by q.id),'[]') into result from (
      select q.id,q.case_id,q.match_id,q.offer_kind,q.status,ops.quotation_publishable(q.id) as publication_eligible,q.version,q.total_cents,q.terms_version,q.expires_at,
        to_jsonb(ops.express_approval_blockers()) as approval_blockers,
        c.reference as case_reference,coalesce(p.label,'Catalog housing assistance') as opportunity,
        case when q.match_id is null then ops.catalog_quote_available(q.id) else ops.match_is_eligible(q.match_id,q.case_id) end as eligible
      from app.quotes q join app.housing_cases c on c.id=q.case_id
      left join app.housing_matches m on m.id=q.match_id left join app.properties p on p.id=m.property_id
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
      select p.id,p.invoice_id,i.invoice_number,p.method,p.evidence_ref,p.amount_cents,p.status,p.received_at,p.source,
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

create or replace function ops.express_customer_summary() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare customer uuid;
begin
  select c.id into customer from app.customers c join auth.users u on u.id=c.auth_user_id
    where c.auth_user_id=ops.actor_id() and c.status='active' and u.email_confirmed_at is not null and u.deleted_at is null
      and not exists(select 1 from app.user_roles where user_id=u.id);
  if not found then raise exception 'Customer portal access required' using errcode='42501'; end if;
  return (select to_jsonb(r)-'invitation' || jsonb_build_object(
    'services',(select coalesce(jsonb_agg(jsonb_build_object('label',label,'kind',kind,'cents',line_cents) order by kind desc,label),'[]')
      from app.quote_items where quote_id=r.quote_id),
    'receipts',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'cents',amount_cents,'received',received_at,'source',source) order by received_at desc,id),'[]')
      from app.payments where invoice_id=r.invoice_id and status='verified'))
    from ops.express_progress(customer) r order by r.payment_open desc,(r.quote_id is not null) desc,r.submitted_at desc limit 1);
end
$$;

commit;

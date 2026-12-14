begin;
set local lock_timeout='5s';

-- Read-only documents use current verified evidence and the existing billing scope.
create function public.service_document(p_invoice uuid,p_payment uuid default null) returns jsonb
language sql stable security definer set search_path='' as $$
  select jsonb_build_object(
    'kind',case when p_payment is null then 'booking' else 'receipt' end,
    'reference',coalesce('PHS-RCT-'||p.id::text,b.reference),
    'customerReference',c.id,'caseReference',h.reference,'invoiceReference',i.invoice_number,
    'bookingReference',b.reference,'bookingState',b.state,'bookedAt',b.booked_at,
    'receivedAt',p.received_at,'amountCents',p.amount_cents,'method',p.method,
    'providerReference',case when p.source='stripe_sandbox' then p.evidence_ref end,
    'serviceFeeCents',i.total_cents,'remainingCents',i.total_cents-i.verified_cents,
    'invoiceStatus',i.status
  )
  from app.invoices i join app.quotes q on q.id=i.quote_id
  join app.housing_cases h on h.id=q.case_id join app.screening_requests s on s.id=h.screening_id
  join app.customers c on c.id=s.customer_id
  left join ops.service_bookings b on b.invoice_id=i.id
  left join app.payments p on p.invoice_id=i.id and p.id=p_payment and p.status='verified'
  where i.id=p_invoice and q.status='accepted'
    and ((p_payment is not null and p.id is not null)
      or (p_payment is null and b.state in ('booked','fully_paid')))
    and (
      (c.status='active' and c.auth_user_id=ops.actor_id() and exists(
        select 1 from auth.users u where u.id=c.auth_user_id and u.email_confirmed_at is not null and u.deleted_at is null))
      or (ops.has_permission('quotes.manage') and ops.case_visible(h.id))
      or ops.has_permission('payments.verify')
    )
$$;
revoke all on function public.service_document(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.service_document(uuid,uuid) to authenticated;

-- Activation may continue directly to the latest still-eligible approved offer.
-- An authenticated customer sees only their own linked account's offer.
create function public.current_customer_service_offer() returns uuid
language sql stable security definer set search_path='' as $$
  select q.id from ops.service_offers o join app.quotes q on q.id=o.quote_id
  join app.customers c on c.id=o.customer_id
  join auth.users u on u.id=c.auth_user_id
  where u.id=ops.actor_id() and u.email_confirmed_at is not null and u.deleted_at is null
    and c.status='active' and q.status='published' and q.expires_at>now()
    and ops.service_opportunity_current(q.id)
  order by o.approved_at desc,q.id limit 1
$$;
revoke all on function public.current_customer_service_offer() from public,anon,authenticated,service_role;
grant execute on function public.current_customer_service_offer() to authenticated;
commit;

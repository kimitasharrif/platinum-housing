begin;
set local lock_timeout='5s';

create function ops.express_approval_blockers() returns text[]
language sql stable set search_path='' as $$
  select array_remove(array[
    case when not coalesce(p.enabled,false) then 'offer_policy_disabled' end,
    case when b.value is null then 'billing_policy_missing' end,
    case when b.value is not null and (b.value->>'termsVersion') is distinct from p.terms_version
      then 'terms_version_mismatch' end,
    case when not ops.catalog_billing_ready(b.value) then 'refund_terms_missing' end
  ],null)
  from (values(true)) k(singleton)
  left join ops.service_offer_policy p using (singleton)
  left join app.business_settings b on b.code='billing_policy'
$$;
revoke all on function ops.express_approval_blockers() from public,anon,authenticated,service_role;

create function ops.service_offer_settings_revision() returns text
language sql stable set search_path='' as $$
  select md5(jsonb_build_array(p.enabled,p.terms_version,p.validity_hours,p.deposit_kind,p.deposit_value,b.version,b.value)::text)
  from ops.service_offer_policy p left join app.business_settings b on b.code='billing_policy' where p.singleton
$$;
revoke all on function ops.service_offer_settings_revision() from public,anon,authenticated,service_role;

create function public.service_offer_settings() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  perform ops.staff_management_actor();
  perform ops.require_staff('settings.manage');
  return (select jsonb_build_object('revision',ops.service_offer_settings_revision(),'enabled',p.enabled,
    'validityHours',p.validity_hours,'depositKind',p.deposit_kind,'depositValue',p.deposit_value,
    'termsVersion',p.terms_version,'billing',b.value,'blockers',to_jsonb(ops.express_approval_blockers()),
    'liveCheckoutEnabled',coalesce((select checkout_enabled from ops.stripe_live_configuration),false))
    from ops.service_offer_policy p left join app.business_settings b on b.code='billing_policy' where p.singleton);
end
$$;
revoke all on function public.service_offer_settings() from public,anon,authenticated,service_role;
grant execute on function public.service_offer_settings() to authenticated;

create function public.approve_service_offer_settings(
  p_policy jsonb,p_enable boolean,p_confirmed boolean,p_expected_revision text,p_request uuid
) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  actor uuid:=ops.staff_management_actor();
  prior jsonb;
  result jsonb;
  enabled_before boolean;
  normalized jsonb;
begin
  perform ops.require_staff('settings.manage');
  if p_confirmed is distinct from true or p_enable is null or p_expected_revision is null or p_request is null then
    raise exception 'Confirm the billing terms, refund conditions and payment policy before saving' using errcode='22023';
  end if;
  if jsonb_typeof(p_policy) is distinct from 'object' or octet_length(p_policy::text)>110000
    or (p_policy-array['termsVersion','termsText','refundTerms','manualMethod','paymentInstructions'])<>'{}'::jsonb
    or exists(select 1 from unnest(array['termsVersion','termsText','refundTerms','manualMethod','paymentInstructions']) k
      where jsonb_typeof(p_policy->k) is distinct from 'string') then
    raise exception 'Supply the terms version, service terms, refund conditions and manual payment instructions' using errcode='22023';
  end if;
  normalized:=jsonb_build_object(
    'termsVersion',btrim(p_policy->>'termsVersion'),'termsText',btrim(p_policy->>'termsText'),
    'refundTerms',btrim(p_policy->>'refundTerms'),'manualMethod',btrim(p_policy->>'manualMethod'),
    'paymentInstructions',btrim(p_policy->>'paymentInstructions')
  );
  if (normalized->>'termsVersion') !~ '^[A-Za-z0-9._-]{1,64}$'
    or length(normalized->>'termsText') not between 1 and 12000
    or not ops.catalog_billing_ready(normalized)
    or (normalized->>'manualMethod') !~ '^[a-z][a-z0-9_]{1,39}$'
    or length(normalized->>'paymentInstructions') not between 1 and 2000 then
    raise exception 'Check the terms version, service terms, refund conditions and manual payment fields' using errcode='22023';
  end if;

  -- The same row is held for share during offer publication.
  select enabled into strict enabled_before from ops.service_offer_policy where singleton for update;
  prior:=ops.reserve_actor_command('staff:'||actor,p_request,
    jsonb_build_array('service_offer_policy',normalized,p_enable,p_expected_revision));
  if prior is not null then return prior; end if;
  if p_expected_revision is distinct from ops.service_offer_settings_revision() then
    raise exception 'Offer settings changed. Reload the policy and review it again' using errcode='40001';
  end if;
  perform ops.configure_billing_policy(normalized);
  update app.business_settings set edited_by=actor where code='billing_policy';
  update ops.service_offer_policy set terms_version=normalized->>'termsVersion',enabled=p_enable where singleton;
  insert into ops.audit_logs(actor_id,actor_kind,action,entity_type,correlation_id,outcome,details)
    values(actor,'staff','settings.offer_policy_approved','settings',p_request,'success',
      jsonb_build_object('termsVersion',normalized->>'termsVersion','enabled',p_enable,'previouslyEnabled',enabled_before));
  result:=jsonb_build_object('enabled',p_enable,'termsVersion',normalized->>'termsVersion');
  return ops.finish_actor_command('staff:'||actor,p_request,null,result);
end
$$;
revoke all on function public.approve_service_offer_settings(jsonb,boolean,boolean,text,uuid) from public,anon,authenticated,service_role;
grant execute on function public.approve_service_offer_settings(jsonb,boolean,boolean,text,uuid) to authenticated;

create or replace function public.express_price_review(p_screening uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare baseline jsonb; blockers text[];
begin
  if p_screening is null then raise exception 'Screening unavailable' using errcode='P0002'; end if;
  baseline:=public.express_operations(p_screening);
  blockers:=ops.express_approval_blockers();
  return baseline||jsonb_build_object('approvalReady',cardinality(blockers)=0,'approvalBlockers',to_jsonb(blockers),
    'row',ops.express_staff_details(p_screening),
    'services',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'label',label,'code',code,'kind',kind,'cents',unit_cents)
      order by kind desc,unit_cents,label),'[]') from app.service_catalog where active));
end
$$;

commit;

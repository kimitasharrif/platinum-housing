-- Run as an authorized database operator after reviewing the target.
-- Requires pg_cron, pg_net and Vault. The entire install leaves every job inactive.
begin;
do $$
declare
  spec record;
  origin text;
  credential_count integer;
  job_id bigint;
begin
  if current_user<>'postgres' then raise exception 'Database operator required'; end if;
  select decrypted_secret into strict origin from vault.decrypted_secrets where name='phs_worker_origin';
  if origin !~ '^https://[a-z0-9-]+[.]supabase[.]co$' then raise exception 'Invalid worker origin'; end if;
  for spec in select * from (values
    ('phs-service-offer-jobs','*/2 * * * *','run-offer-jobs','phs_offer_job_secret'),
    ('phs-service-offer-invitations','*/2 * * * *','customer-invitations/offer-jobs','phs_offer_invitation_job_secret'),
    ('phs-business-email','*/2 * * * *','send-notifications','phs_email_worker_secret')
  ) as jobs(job_name,schedule,route,secret_name)
  loop
    select count(*) into credential_count from vault.decrypted_secrets
      where name=spec.secret_name and length(decrypted_secret)>=32;
    if credential_count<>1 then raise exception 'Worker secret missing or duplicated for %',spec.job_name; end if;
    if exists(select 1 from cron.job j where j.jobname=spec.job_name and j.active) then
      raise exception 'Pause existing schedule before replacement for %',spec.job_name;
    end if;
    job_id := cron.schedule(spec.job_name,spec.schedule,format($job$
      select net.http_post(url := %L, headers := jsonb_build_object(
        'Authorization', 'Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name=%L),
        'Content-Type', 'application/json'), body := '{}'::jsonb, timeout_milliseconds := 30000)
    $job$,origin||'/functions/v1/'||spec.route,spec.secret_name));
    perform cron.alter_job(job_id,active := false);
  end loop;
end
$$;
commit;

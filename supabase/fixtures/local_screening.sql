-- Optional visual fixture. Run only against the disposable local Docker database.
-- The Supabase seed config never runs this file during migration or deployment.
begin;
select public.submit_screening(
  '{"firstName":"Sample","lastName":"Applicant","email":"platinum-local-fixture@example.test","preference":"email","priorEvictions":false,"verifiableIncome":true,
    "budgetCents":125000,"bedrooms":1,"cityOrArea":"Example City","moveTimeframe":"30_days","fundsStatus":"partial",
    "noticeVersion":"local-fixture","privacyAcknowledged":true}'::jsonb,
  repeat('e',64),repeat('f',64),gen_random_uuid()
)
where not exists (select 1 from app.customers where email='platinum-local-fixture@example.test');
commit;

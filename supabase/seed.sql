-- Local reset only. A fictional operations setting exercises the settings screen.
-- The migration contains the production-safe catalog seed. Test users and applicant
-- records are created in rolled-back test transactions, never by deployments.
insert into app.business_settings (code, value)
values ('screening_follow_up_days', '3'::jsonb)
on conflict (code) do nothing;

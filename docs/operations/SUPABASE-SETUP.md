# Supabase setup

Managed project `pidxyvgyetusvseioupp` is the confirmed production environment. Its seven migration versions and the catalog baseline were verified on December 10, 2026. The repository pins Supabase CLI v3.5.0 at the root and the browser SDK at 2.120.0 under `frontend`. [Verified baseline](DATABASE-MIGRATIONS.md)

## R1-M02 local setup

Use Docker Desktop and install the root tooling lockfile. Keep the frontend lockfile independent. The tracked config already initializes the local project.

```powershell
Set-Location C:\apps\platinum-housing
npm ci
npm run supabase -- --version
docker info
npm run supabase -- config validate
npm run supabase -- start -x realtime,storage-api,imgproxy,postgres-meta,studio,logflare,vector,supavisor
npm run supabase -- status
```

Use local output privately. Copy only the local API URL and publishable key to `frontend/.env.local`. Configure an authorized local Auth user with [administrator activation](../security/AUTHENTICATION.md). The protected workspace requires a verified staff role and TOTP. Public screening remains in demo mode until operators supply the matching Edge/runtime and public settings. For isolated Edge testing use `npm run supabase -- functions serve submit-screening --env-file supabase/functions/.env.local` and start Vite separately. Do not use hosted applicant records as fixtures.

For visual review on the disposable Docker stack, provision the local staff account first, then pipe `supabase/fixtures/local_screening.sql` into `docker exec -i supabase_db_platinum-housing-local psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres`. The synthetic fixture is repeatable and separate from the configured seed and hosted migrations.

For local release acceptance, run pgTAP on a freshly replayed disposable stack, then `npm run test:integration` and `npm run test:browser` from the repository root. Supply `PHS_LOCAL_TEST_URL`, `PHS_LOCAL_TEST_PUBLISHABLE_KEY` and `PHS_LOCAL_TEST_KEY` privately from local CLI status. These suites require the loopback gateway, Docker and local Mailpit. The browser suite uses installed Chrome with desktop and mobile viewports. It supplies a synthetic CAPTCHA response to the actual screening handler and persists requests in the real local database. Keep hosted keys out of the test shell.

## Read-only hosted inventory

Use the approved project reference after confirming its environment designation. Authenticate with a Supabase account that can inspect the project and link the checkout. Run commands from the repository root.

```powershell
npm run supabase -- login
$targetRef = 'pidxyvgyetusvseioupp'
npm run supabase -- link --project-ref $targetRef
npm run supabase -- db query --read-only --file supabase/verification/hosted_preflight.sql --output-format json "--remote=$targetRef"
npm run supabase -- migration list --remote
npm run supabase -- db push --dry-run --remote
```

Verify the CLI targets the approved project on each command. The [catalog preflight](../../supabase/verification/hosted_preflight.sql) inventories application namespaces, relations, RLS policies, browser grants, RPC signatures and execution permissions, roles, and Auth and extension prerequisites without selecting customer rows. Reconcile the results with the migration history. If an expected object already exists and its creating migration is missing from history, stop promotion and investigate the baseline. A dry run lists pending migrations without executing the SQL and cannot detect every hosted permission or DDL conflict.

If the direct database connection reports IPv6 is unavailable, use the verified project's Session pooler connection from the Supabase Connect dialog. Load its URI into the operator process from an approved secret store. Pass `"--remote=$env:PHS_SESSION_POOLER_URL"` to the migration history and dry-run commands without echoing the URI. [Supabase database connections](https://supabase.com/docs/guides/database/connecting-to-postgres)

Use a separate preview environment with synthetic data. Keep preview deployments isolated from production credentials and customer data. A hosted push never uses `--include-seed`. The first reviewed migration initializes missing service catalog entries and preserves prices for existing codes. Obtain approval before modifying hosted settings, schema, data or Edge configuration. [Migration promotion](DATABASE-MIGRATIONS.md) · [Supabase CLI target selection](https://supabase.com/docs/guides/local-development/local-and-hosted-projects)

## Hosted screening configuration

`submit-screening` is deployed and active in production. The approved Vercel origin received HTTP 204 for preflight and POST returned HTTP 503 while intake was closed. Configure exact origins and CAPTCHA hostnames, the approved notice version, the Turnstile secret and an independent random HMAC key of at least 32 characters. The owner configured `PHS_CLIENT_IP_HEADER=cf-connecting-ip` and direct Functions ingress attribution remained unverified. Hosted intake uses the [Vercel relay](VERCEL-DEPLOYMENT.md#screening-relay), authenticates each forwarded request and applies the original screening rate limits. The Edge runtime keeps intake closed with a missing or invalid relay key. [Supabase Data API example](https://supabase.com/docs/guides/api/query-plans)

Run in Git Bash from the repository root after deployment approval. The protected environment file holds `PHS_ALLOWED_ORIGINS`, `PHS_CAPTCHA_HOSTNAMES`, `PHS_PRIVACY_NOTICE_VERSION`, `PHS_CAPTCHA_SECRET`, `PHS_RATE_HMAC_KEY`, `PHS_SCREENING_RELAY_KEY` and `PHS_SCREENING_ACCEPTING=false`.

```bash
PHS_PRODUCTION_REF=pidxyvgyetusvseioupp
read -r -p 'Protected Edge environment file: ' PHS_EDGE_ENV_PATH
test -r "$PHS_EDGE_ENV_PATH" &&
  npm run supabase -- secrets set --env-file "$PHS_EDGE_ENV_PATH" --remote="$PHS_PRODUCTION_REF" &&
  npm run supabase -- functions deploy submit-screening --use-api --remote="$PHS_PRODUCTION_REF"
npm run supabase -- functions list --remote="$PHS_PRODUCTION_REF"
```

Use Supabase-managed runtime credentials for `submit-screening`. Rotation and retirement of the previously exposed key require owner confirmation. Record only the confirmation, never the key. [Environment inventory](ENVIRONMENT-VARIABLES.md) · [Supabase key rotation](https://supabase.com/docs/guides/security/rotate-leaked-api-keys)

Keep `PHS_SCREENING_ACCEPTING=false` and `VITE_SCREENING_LIVE=false` while the notice is a draft or hosted security checks remain open. After approval and hosted acceptance, set the approved notice version, then open the backend and redeploy the Vercel frontend with live screening enabled. To close intake immediately, set the backend switch to `false`; then set the Vercel flag to `false` and redeploy. Use an authorized submission to verify the receipt, administrative inbox, dashboard and notifications once the approved workflow is enabled.

## Production Auth email and invitations

In Supabase project `pidxyvgyetusvseioupp`, open **Authentication → Emails → SMTP Settings** and enable custom SMTP. Use these settings. [Supabase SMTP guide](https://supabase.com/docs/guides/auth/auth-smtp) · [Google SMTP on Supabase](https://supabase.com/kb/troubleshooting/using-google-smtp-with-supabase-custom-smtp-ZZzU4Y)

| Setting | Production value |
| --- | --- |
| Sender display name | Platinum Housing Solutions |
| Sender address and SMTP username | `platinumhousingsolutions@gmail.com` |
| SMTP host and port | `smtp.gmail.com`, `587` |
| Encryption | STARTTLS |
| SMTP password | Owner enters the Google app password directly into protected Supabase settings |

Keep public signup disabled and require email confirmation. Enable the email provider and magic-link capability for resending to a reserved account that already verified ownership. In **Authentication → URL Configuration** set Site URL to `https://platinum-housing-solutions.vercel.app` and allowlist exactly `/portal/activate`, `/portal/accept-invite`, `/portal/reset-password` and `/admin/reset-password` on that origin. Set Auth email OTP expiry to 3600 seconds and verify the hosted password policy requires at least 12 characters. A protected routing alias must not be used as a mail redirect. [Supabase Auth templates](https://supabase.com/docs/guides/auth/auth-email-templates)

In **Authentication → Emails → Templates**, use the versioned [HTML templates](../../supabase/templates) for Invite user (`invite.html`), Magic link (`magic_link.html`), Confirm signup (`confirmation.html`), Reset password (`recovery.html`), Change email (`email_change.html`) and applicable security notifications (`security_notification.html`). Match each subject to its heading. HTML includes a text link fallback and image alt text. The matching `.txt` versions are available for transports supporting a separate MIME text part. Preserve the Supabase variables and disable click tracking. Recovery uses the native confirmation URL and existing PKCE callback. Preview the active copies before sending live messages.

After migration review, approval and authorized inbox confirmation, deploy the Edge Function with `PHS_INVITATION_SITE_ORIGIN=https://platinum-housing-solutions.vercel.app`. Keep `PHS_CUSTOMER_INVITATIONS_ENABLED=false` until the redirects and templates have been saved and the approved sender configured. For scoped acceptance set that Edge switch to `true`, use only the authorized test inbox, and enable `VITE_CUSTOMER_INVITATIONS=true` on the verified Vercel deployment. Preserve all existing screening environment settings. Check email submission, SMTP receipt in the inbox, cross-device activation, expired/revoked links, suspension/restoration and password recovery. [Migration runbook](DATABASE-MIGRATIONS.md)

Business notifications use the existing separate Resend worker. Gmail is the official Auth sender and business reply-to address. For business email, use a sender address authorized by the transactional provider and approve the domain and recipients separately. Do not enable the worker or `ops.email_delivery_configuration.enabled` until consent, sender, scheduling and delivery acceptance are in place. The operator may set `test_recipient` to the verified Auth identity of the authorized test inbox. This single destination is the only address supported by the Settings test action.

If an invite email fails, check the SMTP quota, sender identity, redirects and Auth mail audit before resending. Do not share activation links or attempt to bind a conflicting existing account by email. The portal records provider acceptance separately from customer activation. Business messages remain queued or retry on temporary failure and stop after the configured bounds. Inbox delivery is confirmed in the approved inbox or by separately integrated provider delivery evidence.

When the invitation panel reports an eligible existing sign-in account, confirm the customer's identity, saved email and ownership of that account through an established contact channel. Select the case when applicable, check the existing-account confirmation and send the invitation. The customer opens the newest link, proves mailbox access and sets a new password in the same browser tab before continuing to the case or offer. Conflicting staff or other customer accounts remain blocked. If email submission is uncertain, verify the outcome before resending. Use the existing revoke action to invalidate the outstanding link before sending a replacement.

For customer email code sign-in, add the exact `https://platinum-housing-solutions.vercel.app/portal/login` redirect in Supabase Auth and publish the reviewed [Magic Link template](../../supabase/templates/magic_link.html). The template emits a one-time code for the login redirect and preserves the existing staff and customer invitation branches. Complete controlled delivery, incorrect and expired code checks, sign-out and account ownership checks before setting `VITE_CUSTOMER_OTP=true` in the production Vercel environment. The request only targets existing Auth identities, and portal data still requires an active verified customer association. [Supabase email templates](https://supabase.com/docs/guides/auth/auth-email-templates)

## Production staff invitation rollout

After controlled hosted email, activation and MFA acceptance, enable invitation delivery for the matching Vercel production build. Run these commands only after verifying the production project and flags. If a Vercel variable already exists, use `vercel env update` in place of `vercel env add`.

```powershell
npm.cmd run supabase -- secrets set --remote=pidxyvgyetusvseioupp --yes PHS_INVITATION_SITE_ORIGIN=https://platinum-housing-solutions.vercel.app PHS_STAFF_INVITATIONS_ENABLED=true PHS_CUSTOMER_INVITATIONS_ENABLED=true
'true' | vercel env add VITE_STAFF_MANAGEMENT production
'true' | vercel env add VITE_CUSTOMER_INVITATIONS production
vercel redeploy $verifiedProductionDeploymentUrl --target production
```

Repeat readback with the same project before the owner sends the intended staff invitation from Staff Management. If acceptance fails, set both Edge and frontend invitation switches to false and redeploy. Use the current Git-integrated Vercel project.

## Automated offer invitations and business email

After migrating and testing in isolation, deploy `customer-invitations` and `send-notifications` to the matching target. Keep `ops.offer_invitation_policy.enabled`, `VITE_OFFER_INVITATIONS` and `PHS_OFFER_INVITATIONS_ENABLED` off until hosted acceptance. Staff approval includes a specific identity and destination confirmation. Only a confirmed and eligible provisional customer receives an automatic Auth invitation. Existing linked customers use the portal and opted-in email. The activation route looks up the exact approved offer behind the claimed invitation. A provider submission with an uncertain outcome appears in the offer invitation queue for staff review. Do not resend it without reviewing the prior dispatch.

For approved scheduling, store the dedicated `PHS_OFFER_INVITATION_JOB_SECRET` in Supabase Edge secrets and its matching invocation secret in Vault. Configure Cron to send an authenticated POST to the existing `customer-invitations/offer-jobs` route. Test with an approved inbox before enabling the worker, database policy and matching Vercel switch. Disable the Cron entry and both server switches to stop dispatch. Pending jobs remain in the database.

Business Gmail SMTP requires its own `PHS_EMAIL_GMAIL_APP_PASSWORD` and uses TLS port 465. Keep `PHS_EMAIL_PROVIDER=resend` to use the previous transport. Provider submission does not confirm inbox receipt. Test the selected transport with the existing approved test inbox and keep the delivery flags off until receipt is confirmed. [Supabase Edge limits](https://supabase.com/docs/guides/functions/limits) · [Gmail SMTP](https://developers.google.com/workspace/gmail/imap/imap-smtp)

Once the three workers and credentials have passed isolated tests, the [paused Cron installer](../../supabase/verification/install_paused_automation.sql) can register the offer, invitation, and email jobs after explicit deployment approval. It requires Vault entries named `phs_worker_origin`, `phs_offer_job_secret`, `phs_offer_invitation_job_secret`, and `phs_email_worker_secret`. Save credentials privately. Match each secret to its corresponding Edge runtime value. Verify the job names and inactive state in `cron.job`, and activate each one separately only after its own hosted acceptance. Review `cron.job_run_details` for database execution and the HTTP response separately for worker success. An enqueued HTTP request does not prove mail delivery. [Scheduling Edge Functions](https://supabase.com/docs/guides/functions/schedule-functions)

Use the following operator checks in the intended project after installation. The activation example targets offer timing only. Apply the same command to `phs-service-offer-invitations` or `phs-business-email` only after the corresponding provider and worker tests pass. Set `active := false` to pause the selected job. The database feature and Edge runtime switches are independent of Cron.

```sql
select jobid, jobname, schedule, active
from cron.job
where jobname in ('phs-service-offer-jobs','phs-service-offer-invitations','phs-business-email');

select cron.alter_job(jobid, active := true)
from cron.job where jobname = 'phs-service-offer-jobs';
```

After the automation operations migration, `VITE_AUTOMATION_QUEUE` adds a case-scoped dashboard queue. It records worker job transitions and permits one audited retry for a failed job when the schedule and underlying offer still qualify. Existing queue failures and overdue work are visible in the dashboard. Installations do not schedule alert delivery.

On December 14, 2026, the linked production project was updated to require a 12-character minimum for new passwords and allow `/portal/reset-password` alongside the existing staff recovery and both activation redirects. The configuration diff confirmed those were the only two changes. The app uses exact HTTPS destinations on the Vercel production origin.

The owner must revoke the Gmail app password exposed in a screenshot in [Google App Passwords](https://myaccount.google.com/apppasswords). Generate a replacement only after revocation and enter it privately in the [production Supabase SMTP settings](https://supabase.com/dashboard/project/pidxyvgyetusvseioupp/auth/smtp). Set host `smtp.gmail.com`, port `587` with STARTTLS, and use the official Gmail address as both sender and username with display name Platinum Housing Solutions. Save the templates in [Auth email templates](https://supabase.com/dashboard/project/pidxyvgyetusvseioupp/auth/templates) after enabling SMTP. Verify staff activation, customer activation and both password recovery routes with approved test identities before switching on routine invitation sending. Use the respective Edge and production Vercel switches to stop sending if acceptance fails. See [the environment variable reference](ENVIRONMENT-VARIABLES.md).

Use the existing production Auth settings and official SMTP sender above. Preserve the current Site URL and allowlist `https://platinum-housing-solutions.vercel.app/admin/activate` as an exact redirect in **Authentication → URL Configuration**. The staff activation URL was added and verified in production on December 11, 2026 while preserving both existing redirects. Set the Supabase **Invite user** and **Magic Link** template bodies from [invite.html](../../supabase/templates/invite.html) and [magic_link.html](../../supabase/templates/magic_link.html). Each template chooses the staff branch for the exact activation redirect and retains the customer and default branches. Keep public signup disabled, leave TOTP enrollment and verification enabled, and confirm the Auth email OTP expiry is one hour. The hosted dashboard and CLI confirmed on December 11, 2026 that custom SMTP is disabled and that custom templates require an enabled sender. Configure the official Gmail sender, sender display name and SMTP account in the existing project before publishing the templates. Set credentials only in the Supabase Auth interface.

With the Edge switch closed, the function can be deployed independently.

```bash
PHS_PRODUCTION_REF=pidxyvgyetusvseioupp
npm run supabase -- functions deploy staff-invitations --use-api --remote="$PHS_PRODUCTION_REF" --yes
```

After the [migration gate](DATABASE-MIGRATIONS.md#promotion-after-approval), verify delivery and activation with an owner-approved test inbox in isolation. Check wrong-email and reused links, the one-hour expiry, an expired or revoked invitation, no staff access before password and TOTP, and staff access after verified enrollment. Supabase accepts a send request before any inbox receipt can be confirmed. Check SMTP and invitation history if mail fails.

Enable `PHS_STAFF_INVITATIONS_ENABLED` and production-only `VITE_STAFF_MANAGEMENT` after acceptance, with `PHS_INVITATION_SITE_ORIGIN` set to the existing Vercel production origin. A Super Administrator signs in with MFA, opens **Staff Management → Add staff member**, chooses **Operations administrator**, reviews the address, and clicks **Invite staff member**. This action is the authorization to send. The recipient confirms the email invitation, creates a password, and enrolls and verifies their authenticator before receiving staff access. Turning off either flag closes its corresponding invitation surface. Directory access and existing account controls remain available to authorized supervisors. With the frontend flag off the form supports review only, and sending and resending are disabled. Confirm the hosted minimum password length is 12 before enabling delivery. On December 14 the hosted minimum was raised to 12, the exact staff redirect was present and custom SMTP was disabled. Existing staff still use their established sign-in and recovery routes.

After migration `20261215091100` and the matching `staff-invitations` deployment, use the confirmation in **Add staff member** when the intended recipient already has a sign-in account. Confirm the destination and role before sending. The staff detail page shows when the provider accepts the email, the role is actually assigned and activation completes. If the address belongs to a customer or an existing staff account, review the appropriate account and its existing invitations. A recipient reusing an eligible account must finish activation in the browser tab opened by the invitation, set a new password and complete authenticator verification. If they lose the invitation or close the browser tab before completion, reopen the invitation if it is still valid or ask a Super Administrator to resend it.

Migration `20261215091200` adds terminal worker failures to the Super Administrator's existing notification bell. Use the offer and service automation queues on Dashboard and the business delivery view under Settings to review failures. Ordinary cancellations are excluded. An operator retry does not create repeated unread notices for the same event. The alerts use the in-app notification surface and work independently of SMTP.

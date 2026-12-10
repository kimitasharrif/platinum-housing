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

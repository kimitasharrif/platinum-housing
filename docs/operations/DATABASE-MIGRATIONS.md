# Database migrations

Use timestamped SQL migrations under `supabase/migrations/`. Use staging migrations in [schema dependency order](../architecture/DATABASE-ARCHITECTURE.md). New migrations include indexes, denies, grants and RLS immediately. Catalog base prices are approved business reference data and can be inserted in reviewed migration SQL. Test-only fixtures never ship to hosted production.

## Verified production baseline

On December 10, 2026, read-only CLI queries confirmed that production project `pidxyvgyetusvseioupp` has migrations `20261209090100`, `20261209090200`, `20261209090300` and `20261209090400`. The owner reported that a subsequent push found the database up to date. PostgreSQL 17.12 contains `app` and `ops`, 19 tables with forced RLS, 39 policies, 15 public RPCs, four restricted database roles and no direct browser-role table grants. The hosted catalog returned all five approved service prices. [Verification evidence](../releases/IMPLEMENTATION-TRACKER.md)

Production migration history now also includes `20261210090100_housing_inventory`, `20261210090200_billing`, and `20261210090300_customer_portal`. The order is inventory, financial records, then scoped customer access and settlement notices. Before enabling billing, the owner must approve the terms version, full terms, manual payment method and payment instructions and set them through `ops.configure_billing_policy(jsonb)` in an authorized operator session. The JSON fields are `termsVersion`, `termsText`, `manualMethod` and `paymentInstructions`. Store no bank credentials or card data. The migrations create no billing policy or customer identities.

Before the later three migrations were applied, the read-only dry run against `platinumhousing` (`pidxyvgyetusvseioupp`) listed exactly those three files. The physical-backup listing at the time showed PITR disabled and no usable earliest or latest timestamp. Confirm an operator-approved recovery checkpoint before applying future migrations.

## Local checks after M02

These commands use the planned Supabase CLI v3 with local default targeting. Run from repository root after inspecting version and context. Only reset a disposable local stack.

```powershell
npm run supabase -- db reset
npm run supabase -- db lint --schema app,ops,public --level warning --fail-on warning
npm run supabase -- test db
$types = npm run --silent supabase -- gen types --lang typescript --schema public,app
if ($LASTEXITCODE -ne 0 -or -not $types) { throw "Supabase type generation failed" }
$types | Set-Content -LiteralPath frontend/src/types/database.types.ts -Encoding utf8
```

Create the type directory during M02 and verify regeneration yields no diff in CI. Code uses generated types for allowlisted API projections. Workflow tests cover clean install and upgrade from the prior release.

## Promotion after approval

The Release 2 batch is `20261210090400_rental_applications.sql`, `20261210090500_reporting_and_staff.sql` and `20261210090600_notification_outbox.sql`. Production applied this batch on December 14, 2026. Review the dry run and isolated replay evidence, confirm a recovery checkpoint, and keep `VITE_RENTAL_APPLICATIONS` and `VITE_RELEASE_2_OPERATIONS` off until the applicable policy and hosted authorization checks are in place. The email outbox starts disabled and requires separately approved sender configuration and isolated delivery tests.

The invitation batch adds `20261211090100_customer_invitation_delivery.sql` and `20261211090200_communications_management.sql`. These two migrations followed the three Release 2 migrations in the same approved upgrade. Keep both automatic invitation switches off until Gmail SMTP, redirect and hosted activation acceptance. [Auth email setup](SUPABASE-SETUP.md#production-auth-email-and-invitations)

The staff management migration is `20261211090300_staff_invitation_management.sql`. The December 11, 2026 dry run listed six additive migrations, the previously approved five followed by this new staff migration, with zero seeds or roles to import. The owner approved the staff migration subject to a usable recovery checkpoint. The same check confirmed seven applied versions. Supabase reported zero managed backups and PITR disabled. On December 14 the owner authorized a protected native checkpoint. The PostgreSQL 17.12 archive of app, ops, public, auth and supabase_migrations restored in isolation with the project roles and matching checksum. The six-file rehearsal preserved Auth links and operational counts. Production applied the approved six files once, without seeds, and the subsequent dry run was empty. See E28. This application backup excludes storage objects and provider settings. Keep staff invitations and the staff frontend switch closed until the Auth sender, activation redirect, templates and isolated delivery acceptance are verified.

From the repository root in Git Bash, confirm the CLI banner identifies production `pidxyvgyetusvseioupp` on each linked command. Stop if it points anywhere else.

```bash
PHS_PRODUCTION_REF=pidxyvgyetusvseioupp
npm run supabase -- --version
npm run supabase -- db query --read-only --file supabase/verification/hosted_preflight.sql --remote="$PHS_PRODUCTION_REF"
npm run supabase -- migration list --remote
npm run supabase -- db push --dry-run --remote
npm run supabase -- backups list --remote="$PHS_PRODUCTION_REF"

# After explicit production migration approval and a recovery checkpoint.
npm run supabase -- db push --remote
npm run supabase -- migration list --remote
npm run supabase -- db push --dry-run --remote
```

Do not add `--include-seed`. The schema requires the approved business policy to be configured separately. Verify the existing public catalog prices after promotion.

1. Confirm exact hosted target and current history. Review for drift and resolve unexpected objects through a baseline plan before applying new migrations. Capture a recovery checkpoint and prepare compensating SQL if practical.
2. From known commit, run the preview commands below and verify expected target and reviewed result. Placeholder environment variables must be supplied and checked before execution.
3. Repeat approved validation with the production ref and same reviewed migration set after sign-off. Stop on mismatch. Verify history, RLS and workflow smoke tests after deployment.

```powershell
if (-not $env:PHS_PREVIEW_PROJECT_REF) { throw "Set the approved preview project ref" }
npm run supabase -- migration list "--remote=$env:PHS_PREVIEW_PROJECT_REF"
npm run supabase -- db push --dry-run "--remote=$env:PHS_PREVIEW_PROJECT_REF"
# Run only after reviewing the dry run and receiving deployment approval.
npm run supabase -- db push "--remote=$env:PHS_PREVIEW_PROJECT_REF"
```

After the same approval, configure the Edge environment from a protected file and deploy the single public-entry function. The project must already identify its correct environment and approved data handling. Configure exact Auth redirects and staff accounts separately as documented in [authentication](../security/AUTHENTICATION.md).

```powershell
if (-not $env:PHS_PREVIEW_PROJECT_REF -or -not $env:PHS_EDGE_ENV_PATH) { throw "Set the approved project ref and protected Edge env path" }
npm run supabase -- secrets set --env-file "$env:PHS_EDGE_ENV_PATH" "--remote=$env:PHS_PREVIEW_PROJECT_REF"
npm run supabase -- functions deploy submit-screening "--remote=$env:PHS_PREVIEW_PROJECT_REF"
```

Repeat these commands with the independently approved production project reference and its own environment file only after successful isolated preview verification and explicit production approval. Keep the public live flag off until staff provision, CAPTCHA, privacy, and a confirmed preview intake pass.

Use expand/migrate/contract with compatibility across the deployment window. Use a reviewed forward repair for failed or incompatible changes and revert the frontend deployment when compatible. Prefer restoring to isolation for recovery. Never reset a hosted database, silently repair migration history, alter applied SQL, or seed production with fixtures. [Supabase migration workflow](https://supabase.com/docs/guides/local-development/cli-workflows)

The service automation migration set starts at `20261215090100` and continues with `20261215090200` and `20261215090300`. Rehearse the entire set in isolation. Review the payment constraint change and confirm that legacy manual payments retain two-person verification. The offer policy, sandbox provider and schedule are written disabled. Configure the approved terms version and validity in `ops.service_offer_policy` only after sign-off. Sandbox acceptance uses its own database, merchant account and frontend. Keep all paths off in production. Roll back availability by turning off the client switches and database enable flags first, then pausing the scheduled worker. Preserve ledger and booking history.

Readback confirmed all 16 versions on `pidxyvgyetusvseioupp` after the owner applied the three service automation migrations. The approved follow-up applied `20261215090400_service_documents` and `20261215090500_offer_invitation_dispatch` only after a protected native checkpoint was restored in isolation and both files passed rehearsal. Production readback confirmed 18 applied versions, verified supervisor TOTP, disabled offer, business mail, invitation job, Stripe and schedule gates, and denial of anonymous document and browser worker execution. The new `20261215090600_stripe_adjustments` migration remains outside that approval.
Production applied `20261215090900_property_directory_and_invite_resume.sql` after explicit owner approval, a protected checkpoint restore and one-file rehearsal. Readback confirmed 22 applied migrations with none pending, anonymous denial for the directory, authenticated denial for legacy UUID provisioning, disabled automatic offer invitations, and preserved Super Administrator MFA. The internal operator recovery routine remains restricted.

Production applied `20261215091100_staff_identity_readiness.sql` after explicit owner approval, an offline restore of the native 22-migration checkpoint and an isolated rehearsal. Supabase then deployed `staff-invitations` v4. Readback confirmed 23 applied migrations and that only `20261215091200_automation_failure_notices.sql` remains pending. The promotion preserved the existing supervisor's TOTP and left the requested Operations administrator unprovisioned. Complete controlled email and activation acceptance before sending the routine invitation from Staff Management.

The owner separately approved `20261215091300_customer_invitation_identity_recovery.sql` after a verified 23-migration recovery checkpoint. The scoped release applied just that file and deployed `customer-invitations` v6. Production has 24 applied migrations. `20261215091200_automation_failure_notices.sql` still requires separate approval. Because its version precedes the latest applied migration, a future approved rollout must explicitly include and dry-run that earlier pending version. No delivery settings changed.

The Express rollout applied only `20261216090100_express_housing.sql` after separate approval, an offline restore of the protected 24-migration checkpoint and a successful isolated rehearsal. Production now has 25 migrations. The earlier automation migration remains excluded by the scoped dry run. Existing invitation, business email and live Checkout settings were preserved. Express service publication still requires an enabled offer policy paired with approved billing terms.

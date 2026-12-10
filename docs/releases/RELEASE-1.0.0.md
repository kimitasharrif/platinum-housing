# Release 1.0.0

Core platform scope is 70 effort points in the [tracker](IMPLEMENTATION-TRACKER.md). Preserve the public homepage while introducing anonymous screening, scoped administration, real cases and matches, historical billing, verified manual payments, and an invitation-based private portal. Check the [release strategy](RELEASE-STRATEGY.md) for the deadline assessment.

| Milestone | Dependencies | Deliverables | Acceptance and completion gate |
| --- | --- | --- | --- |
| R1-M01 Repository audit and documentation | Local checkout and owner directive | Audited baseline, repository rules, docs, tracker and plan | File/links, route, schema and tracker checks; lint, TS and build evidence. |
| R1-M02 Supabase integration and database foundation | M01; approved CLI/runtime; owner access for any hosted inventory | Config and private schema, B01/B02 migrations, locally seeded service prices, generated DB types, SDK and safe configuration | Replay clean local DB, constraints and RLS tested, no types drift, demo builds without hosted credentials, approved drift plan before any remote changes. |
| R1-M03 Auth, authorization and provisioning | M02; named owner and staff; email/callback configuration | Login, recovery, invitation and binding, live role checks, mandatory AAL2 and bootstrap procedure | AAL1 denied; scoped AAL2, recovery, claim, revocation and privileged bootstrap tested in isolated preview. |
| R1-M04 Live screening submission | M02; approved fields/notice; CAPTCHA creds and deployment context | Guarded screening/contact Edge Functions, idempotent writes, operational receipt and UI | Real synthetic request stored once, considered only through manual review, no anonymous reads, rate/abuse and replay proven. |
| R1-M05 Dashboard and request management | M03/M04 | Scoped dashboard, queues, review, detail, assignment and status | Staff can review actual synthetic records with no unassigned or wrong-role access, notice shown from committed record. |
| R1-M06 Customers and cases | M05 | Customer profiles, case creation, scoped reassignment/notes and status history | Eligibility and one-case-per-request enforced under concurrency; ownership and audit verified. |
| R1-M07 Landlords, properties and matching | M06; approved opportunity policy | Private directories, dated verification/presentation and match state | Stale or withdrawn opportunities cannot authorize a quote; customer sees only permitted match fields. |
| R1-M08 Catalog, quotes, invoices and manual payments | M07, M03 customer binding; approved terms and finance operators | Configurable pricing, immutable snapshots, scoped customer acceptance, one invoice, independent payment verification | Verify retries, price changes, exact cents, partial and reversed payments, duplicate handling and reconciliation. |
| R1-M09 Basic portal and notifications | M08, M03 | Own screening, case, quote, invoice, payment, in-app notices and next-step guidance | Two-customer isolation; entitled customer acceptance/view; no restricted fields. |
| R1-M10 Integration testing and readiness | M04–M09; isolated hosted environments | Preview regression, authorization/security, migration and recovery checkpoint evidence, operator sign-off | Approved release checklist, working core E2E with database records and zero unresolved critical security findings. |

## R1-M02 implementation requirements

1. Confirm Docker readiness and pin a supported Supabase CLI v3 patch. Initialize local-only with reviewed ignore rules and a placeholder environment template.
2. Implement B01 and B02 from the [schema dictionary](../architecture/DATABASE-ARCHITECTURE.md). Add private executor roles, explicit grants, RLS, immutable audit mechanism and safe sequence references before any applicant-facing endpoint. Seed `STUDIO_1BR=22500`, `TWO_PLUS_BR=30000`, `SINGLE_FAMILY=45000`, `EVICTION_ASSISTANCE=7500` and `INCOME_ASSISTANCE=7500` in USD cents. Default deny ordinary roles until authorized operations are introduced.
3. Add versioned database tests for unique concurrent references, FK/check constraints, no unauthenticated reads, denied direct writes, scope fixtures, audit immutability and published catalog projection. Use local fixtures, source control and reviewed SQL.
4. Add the typed browser SDK config and generation path from [operations](../operations/DATABASE-MIGRATIONS.md). Keep demo UX working when backend settings are absent. Verify regenerated types, migration replay, database lint/tests and frontend lint/type/build.
5. Request non-secret hosted refs, designated preview/production owners, and authorization for schema/history/grant inventory. Reconcile drift before a separate hosted push approval. Local work can progress independently of credential delivery.

R1-M02 excludes live intake, staff route implementation, payment integration, remote mutations, and sensitive document collection. For the complete list of gated functionality see [acceptance criteria](../testing/ACCEPTANCE-CRITERIA.md).

## R1-M02–M06 implementation boundary

Production carries the four M02–M06 migrations. Read-only schema evidence and public API checks are recorded in the [tracker](IMPLEMENTATION-TRACKER.md). Authenticated production administrator verification still requires the specific verified Auth identity and the owner's sign-in and TOTP participation.

Local core evidence covers clean database replay and type regeneration, Auth/MFA and recovery, concurrent intake persistence, and the authenticated Chromium workflow. Keep public intake disabled until approved notices, Turnstile configuration, hosted authorization and end-to-end submission are verified.

## R1-M07–M09 local increment

Local migrations and routes cover landlord authority and listing verification, matching, price and terms snapshots, one invoice per accepted quote, manual payment reconciliation, explicit invitation binding and a private portal with billing notices. Overlapping requests tested against the local database returned the same invoice and prevented concurrent payment over-allocation. The portal reveals the approved next step after full verified payment on a current opportunity, and reversal restores the applicable balance gate. Local Mailpit delivered synthetic invitation links. Owner-approved terms, payment methods and delivery channel remain production gates. [Migration runbook](../operations/DATABASE-MIGRATIONS.md)

## R1-M10 acceptance

The local database replay, authorization checks and four desktop and mobile browser scenarios passed. The full browser workflow used synthetic CAPTCHA and Mailpit, with local Auth and database persistence. The production history and dry run matched the four deployed versions and planned only the three additive migrations. Production staff provisioning, Auth sender and exact redirect checks, Turnstile and gateway client-IP verification, recovery readiness, and an approved hosted smoke test remain required. The stable release remains untagged. [Acceptance evidence](IMPLEMENTATION-TRACKER.md)

Current production evidence supersedes the initial deployment snapshot. All seven Release 1 migrations are installed. The owner confirmed approved live intake and staff MFA access. Read-only checks confirmed persisted screening consent and receipts, staff notifications, review and case creation. The verified scope is 58 of 70 points. Hosted matching, invitations and the downstream financial journey still need authorized acceptance, and release publication remains gated on documented service terms, recovery and sign-off. [Updated evidence](IMPLEMENTATION-TRACKER.md)

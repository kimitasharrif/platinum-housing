# Release 1.1.0

Complete the platform after R1 acceptance. Preserve R1 public, staff, portal and ledger behavior with backward-compatible migrations and a full rerun of the core regression suite.

| Workstream | Requires | Release gate |
| --- | --- | --- |
| Portal and application | Verified R1 payment/case lifecycle, approved application fields | Paid-only progression, authorized applicant detail access, requirements and landlord decisions |
| Verification and documents | Approved provider or verified landlord process, owner/privacy sign-off, sandbox and private storage controls | Validated handoffs and signed callbacks. Approved document lane proves type/size, scanning, restricted access and deletion. Production blocks when required verification or document policy is unresolved. |
| Online payments | Processor enrollment and sandbox/live keys, approved reconciliation/refund process | Hosted checkout, signed events, duplicate and mismatch tests, reconciliation and refunds. Keep provider disabled until verified. |
| Email and communications | Verified sender/domain, approved text/preferences | Timeline, delivery retries and status notification evidence with minimal data. |
| Financial and operational reports | Verified ledger and scoped case/application data | Accurate metrics, downloadable professional invoices/reports, authorized grouping and lead source tracking. |
| Production website and usability | Approved domain/DNS, public assets and terms | Canonical URL, production SEO, accessibility and performance review, supported-device checks. |
| Guides, security and deployment | All required workstreams, operations sign-off and approved scope | Admin and customer guides for tested surfaces, audit and restore drill, production acceptance and verified rollout. |

Provider, document and sender limitations stay visible in the [tracker](IMPLEMENTATION-TRACKER.md). If the owner approves a reduced pilot scope, record explicit deferrals and feature flags before any release claim. Launch still needs [release checklist](RELEASE-CHECKLIST.md) evidence.

The first application increment is in `20261210090400_rental_applications.sql`. It adds the paid-only workflow, minimum draft fields, staff review, scoped landlord verification metadata and in-app lifecycle notices. The migration installs no active application policy, and Vercel application navigation defaults off. Before activation, approve the required application information, versioned acknowledgement wording, retention and landlord verification procedure. Review the production dry run, obtain the migration approval required by the repository, verify the upgrade and only then enable the application routes for authorized acceptance. Leave provider, document, email and online payments disabled until their own approval and testing.

The next two migrations implement least-privilege operations reporting, supervisor-only staff role changes, scoped case messages and the opt-in transactional email outbox. Portal navigation adds owned screening and case summaries, application and verification views, scoped quotations and invoices, payments, messages, notifications and a profile. Case messages use approved templates and a case-scoped timeline. Document collection remains approval-gated. Authorized customers can download their invoices as A4 PDFs. Staff reports use UTC date ranges and count independently verified, unreversed payments as revenue. Hosted reporting and staff routes remain disabled until their migrations are approved and applied.

The staff directory extends the existing role work with supervised email invitations, first-time password and TOTP activation, profile and role management, invitation and audit history, suspension, and immediate revocation of old staff sessions. The frontend and mail flags default off. Production activation requires the new staff migration, the exact Auth callback, branded templates and authorized SMTP delivery acceptance. [Production staff rollout](../operations/SUPABASE-SETUP.md#production-staff-invitation-rollout)

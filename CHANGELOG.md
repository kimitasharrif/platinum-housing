# Changelog

## Stripe Checkout readiness

- The invoice shows online payment status and the current balance. Manual payment instructions and reporting appear under a separate expandable section.
- An approved billing policy can use Stripe without a manual method. Payment activation and customer acceptance still check that an authorized method is available.

## Manual payment reporting

- Customers can report a manual payment against an accepted invoice using a payment reference and redacted evidence. The report stays pending until an independent verifier checks it.
- Finance reviews supporting evidence through the existing Payments queue. Verified partial payments update the remaining balance and qualify for receipts without Stripe.
- The existing service offer settings show the authorized manual method and where to approve service terms, refund conditions, and instructions.

## Non-payable quotation publication

- Valid drafts can be published to the customer's portal with their saved service prices and discounts before payment configuration.
- Payment activation is a separate action. It preserves the published amount and applies approved billing terms before customer acceptance.

## Express screening and quotation preparation

- Screening approval now creates or reuses the case and saves a non-payable quotation before billing policy approval.
- Authorized staff can open the case-linked invitation preview and review the draft in Quotations. Payable publication stays a separate action with its existing policy checks.
- Customers can see the prepared service and quoted price while payment configuration is pending.

## Express service offer readiness

- Shows specific reasons when service approval is blocked and links Super Administrators to the policy editor in Settings.
- Adds an MFA-protected review of versioned service terms, refund conditions and manual payment instructions. The service offer switch is separate from Stripe and invitation delivery.

## Express catalog service approval

- Approve a housing assistance service from Screening or Customers without selecting a property.
- Show the screening-based catalog recommendation, service override reason, discounts and estimated payable fee in one review.
- Publish approved refund conditions with the service terms and use the existing customer invoice, payment and receipt workflow.

## Express Housing pricing

- Preselects the active catalog service from the original screening and asks staff to resolve ambiguous answers.
- Adds fixed and percentage discounts with an audit trail and versioned offer revisions before customer acceptance.
- Adds a compact customer pricing summary and an availability-aware Pay Now action backed by the existing quote, invoice and ledger.

## Express Housing Workflow

- Added consolidated screening approval and scoped operations filters with existing case, match, quotation, and audit operations.
- Added desktop and mobile customer portal links, a gated email code sign-in flow, and a service-first account dashboard.
- Kept approved payment policy, permission, invitation, and provider checks in the existing backend paths.

## Customer invitation conflict correction

- Added authorized reuse of eligible existing sign-in accounts with fresh mailbox proof and password setup before portal activation.
- Added actionable invitation failures, preserved the selected case after errors, and aligned the confirmation checkbox in the email preview.

## Staff access and integration follow-up

- Added an explicit Super Administrator invitation path for eligible existing Auth identities, with a fresh email challenge, new password and verified MFA before role assignment.
- Added staff readiness indicators, role-specific administration landing pages and account-specific recovery messages.
- Added terminal automation, invitation and business email failures to the Super Administrator notification bell.

## Unreleased

- Made the direct customer invitation panel available while sending is paused and removed normal Auth UUID provisioning.
- Added a four-step property editor, searchable inline landlord registration, property inspection, and searchable verified matching with customer-stated preferences.
- Prepared an additive migration for property counts and filters, case-linked customer activation continuation, and retirement of browser access to the old invitation RPC.

- Added separate gated live Stripe Checkout and signed webhook functions with live ledger reconciliation.
- Added a scoped automation queue with overdue and failure counts, execution history, and a bounded staff retry.
- Added branded booking, expiration, and refund emails with a final consent and state check.

- Added sandbox Stripe refund and dispute reconciliation with immutable provider observations, net invoice settlement, adjusted receipts and financial review exports.
- Added a reviewed operator script to register the offer, invitation and business mail schedules in an inactive state.

- Added authorized A4 payment receipts and booking confirmations, offer-linked customer invitation dispatch and a scoped invitation queue.
- Added a gated Gmail SMTP adapter with branded HTML and plain-text email, preserving the Resend transport.

- Added gated service offer approvals with immutable quote pricing, deposit snapshots and customer-only offer links.
- Added isolated Stripe Checkout with signed sandbox payment reconciliation, service bookings, durable reminder jobs and scoped dashboard counts.

- Added an Integrations section for authorized supervisors with Auth configuration links, paused invitation guidance and existing business email diagnostics. Set the production Auth password minimum to 12 and added the customer recovery redirect.
- Labeled newly submitted screening requests Pending and added a service-price estimate to the quotation draft form.

### Added

- Separated staff directory access from invitation delivery, added a Gmail readiness notice and made role permissions reviewable before inviting or changing staff.
- Added rollout-gated Staff Management with Super Administrator invitations, email and TOTP activation, profile and role controls, and invitation and activity history.
- Added rollout-gated automatic customer invitations, portal activation and suspension, branded Supabase Auth mail templates, and scoped communications delivery history.
- Added a gated Release 2 rental application workflow for eligible paid invoices, with save-and-resume, versioned acknowledgement, staff review, approved landlord verification tracking and customer lifecycle notices.
- Added scoped portal billing lists and A4 invoice downloads, case messages using approved templates, date-filtered operations reports with A4 and CSV exports, authorized staff role management, and an opt-in notification outbox with disabled transactional delivery.
- Published privacy policy draft version `1.0.0` at `/privacy-policy` for owner review with indexing disabled. Verified direct navigation, refresh and footer links on desktop and mobile.

- Repository engineering instructions and product, architecture, workflow, security, design, operations, release, and test documentation.
- Weighted requirements tracker, dependency-ordered milestones, and a proposed relational database and API contract.
- Local Supabase configuration, database migrations, permission-scoped staff operations, intake Edge Function, and automated tests for the R1-M02–M06 increment.
- Administrator sign-in, TOTP MFA, recovery, a scoped dashboard, screening review, and customer and housing case administration.
- Read-only Supabase catalog preflight for reconciling hosted application objects with migration history before deployment.
- Local R1-M07–M09 workflows for property verification and matching, quotation and invoice snapshots, independent manual payment review, and the invitation-based customer portal with in-app billing notices.
- Separate landlord verification, supervised invitation preparation and a restricted audit history viewer.

### Changed

- Updated the privacy page to reflect the owner's approval of the published screening notice. Verified the reported live screening intake through read-only production evidence.
- Root README now links to the audited demo and the two-release delivery plan.
- Public screening displays an availability message while closed and shows a screening reference only after the backend confirms persistence. The receipt explains manual review and that no upfront payment is required.
- Confirmed that production carries all seven Release 1 migration versions. Deployed `submit-screening` with intake closed and verified approved-origin CORS and the closed response.
- Recorded the production database baseline on December 10, 2026. All four R1-M02–M06 migration versions are present. The hosted public catalog prices and anonymous staff endpoint rejection were verified.

### Fixed

- Payment reversals retain the original verifier and review evidence. Approved billing policy versions reject conflicting content. Claimed invitations are rejected on reuse.
- Form fields have explicit labels. Customer detail requests reject out-of-scope records before composing their projections. Billing and portal queries avoid JIT compilation overhead under the existing statement timeout.
- MFA-verified finance officers open their payment workspace with their existing permissions.
- Local desktop and mobile acceptance covers the screening-to-settlement workflow, cross-customer access denial, and portal password recovery.

### Security

- Pending staff receive no grants. Suspension and session revocation immediately remove staff access, and the management interface protects existing Super Administrators.
- Specified role isolation, staff MFA, restricted verification, and data-handling gates for future releases.
- Screening now requires a valid client address from the configured gateway header. It canonicalizes the address before applying keyed rate limits and rejects missing or invalid values before calling backend dependencies. Hosted gateway attribution remains an activation gate.
- Hosted screening routes through an authenticated Vercel relay. Verified signed delivery with intake closed, rejection of unsigned direct requests, both database rate limits and restricted data access. The relay sends a keyed client fingerprint to Supabase.

The homepage demo predates this changelog. Release versions and tags require verified release evidence. See [release strategy](docs/releases/RELEASE-STRATEGY.md).

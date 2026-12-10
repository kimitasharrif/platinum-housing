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

# Product requirements

## Outcome

Convert the existing site into a service platform where customers submit preliminary screening without creating an account, staff process cases against real records, and invited customers can see their own next steps. Preserve the public design and transparent pricing.

| Release | Outcome | Evidence |
| --- | --- | --- |
| 1.0.0 | Live screening, manual operational workbench, tenant-scoped customer portal, quotes, invoices, and manual payment verification | Real test records traverse public request through verified payment and customer-visible next step under RLS and admin MFA |
| 1.1.0 | Post-payment application, approved verification/document/payment integrations, communications, reporting, guides, and production readiness | Full regression plus isolated integration, recovery, privacy, accessibility, and production smoke evidence |

Use the [feature requirements](FUNCTIONAL-REQUIREMENTS.md), [non-functional requirements](NON-FUNCTIONAL-REQUIREMENTS.md), and [weighted tracker](../releases/IMPLEMENTATION-TRACKER.md). Success measures during pilot are request-to-review elapsed time, percentage of requests that reach a case, reconciliation exceptions, and delivery failures. Count actual records and aggregate by time window. Define targets with the owner after baseline collection.

Payments relate to service assistance. The product never auto-rejects screening based on a renter's circumstances or asserts landlord approval. Analytics, advertising trackers, document uploads, and live payment integrations require their applicable release and privacy gates.

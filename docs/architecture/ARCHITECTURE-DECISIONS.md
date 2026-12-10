# Architecture decisions

Accepted decisions reflect the current delivery directive. Proposed decisions require technical and applicable owner review in the named milestone.

| ID | Status | Decision and rationale | Impact |
| --- | --- | --- | --- |
| ADR-001 | Accepted | Retain the existing React/Vite/Tailwind SPA and Vercel frontend. Use managed Supabase for Auth, database, Edge Functions and approved Storage. | Minimal hosting footprint and incremental feature changes. |
| ADR-002 | Proposed for M02 | Private application schemas, explicit API RPCs and RLS on every table with separate executor roles. | Protects direct browser access and preserves database enforcement. Requires privilege and negative tests. |
| ADR-003 | Accepted | Anonymous intake and a later verified invitation. Separate screening, staff review, case and application. | No automatic claim by unverified email and no early account friction. |
| ADR-004 | Accepted | Free screening, potential verified match and accepted terms precede invoice. Verified payment gates application. USD integer cents and immutable financial snapshots. | Concurrency and ledger tests are required. Manual payment R1, provider only after approval R2. |
| ADR-005 | Accepted | Delegate highly sensitive identity/income collection to authorized parties where practical. Persist minimal status and opaque references. | Keep restricted features gated on privacy approval and provider readiness. |
| ADR-006 | Proposed for staged gates | Consolidate assignments into current owner plus audit, one payment per invoice, and one email outbox. Use bounded rules before introducing more tables or services. | Add dedicated entities only after a demonstrated operational requirement. |
| ADR-007 | Accepted | Version all schema changes. Use local and isolated preview first, production after reviewed migration and recovery evidence. | No remote changes during documentation. |
| ADR-008 | Proposed for M02/M04 | Derive concurrent receipt numbers from PostgreSQL sequences, use provisional customer creation on anonymous intake and resolve possible duplicates after identity verification. | Avoids account enumeration and silently merging two people with the same contact data. |
| ADR-009 | Implemented, hosted acceptance pending | On December 10, 2026, selected a same-origin Vercel Function as the production intake relay for PHS-SCR-001. It derives a keyed fingerprint from Vercel's platform client IP and authenticates the full request to the existing Supabase Edge Function. The direct Supabase IP header was considered and its runtime attribution could not be verified. | Browser submissions keep their existing payload, receipts and idempotency contract. Supabase still applies both rate limits, CAPTCHA, notice validation and atomic intake. The hosting projects, database and local fixtures stay in place. Requires a server-only relay key in each approved environment. |

For new decisions record date, owner, alternatives, security and compatibility impact, and affected tracker IDs. Link final implementation from the tracker.

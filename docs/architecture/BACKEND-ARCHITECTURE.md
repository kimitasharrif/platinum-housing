# Backend architecture

| Lane | Responsibility |
| --- | --- |
| Public Edge | Validate schema and size, exact CORS policy, CAPTCHA, source quotas and request IDs. Call a narrowly scoped ingestion RPC after approval. Keep returned references non-secret and applicant rows private. |
| Authenticated RPC | Use caller identity and live scopes for reads and database commands. Enforce state/version checks, ownership, transactions, and audit. Expose explicit list/detail projections. |
| Staff-only Edge | Require verified staff JWT, AAL2 and permission before using Auth admin APIs or approved private object operations. Maintain idempotent intent and reconciliation. |
| Provider callbacks/workloads | Verify provider signature or workload credential and authorize event type. Apply event receipt and ledger change atomically, hand off retryable external effects to a bounded worker. |
| Postgres | Constraints, RLS and grants, immutable ledgers and history, eligibility checks, permission lookup, and scoped aggregation. Avoid network calls within database transactions. |
| Storage R2 | Private quarantine and approved access lane. Separate metadata from file contents. Verify ownership and status before short-lived authorization. |

For public or signed-provider functions that lack a Supabase user JWT, configure the per-function gateway setting explicitly and enforce the handler's own authentication and abuse controls. For protected functions validate user JWT through the platform and trusted SDK as applicable, then verify grants. Treat the key in `apikey` as project access only. Favor user-scoped clients. Restrict use of hosted elevated keys to reviewed adapters and separate workflows. Configure timeouts and retries for providers and use generic error messages with internal correlation.

Use PostgreSQL for durable rate buckets, idempotency and notification outbox. Feed logs with route, status, duration and request ID. Redact payloads and third-party secrets. Validate provider integrations first in preview. See [API reference](API-REFERENCE.md), [operations](../operations/ENVIRONMENT-VARIABLES.md), and [Supabase Edge Function authorization](https://supabase.com/docs/guides/functions/auth).

## Proposed Storage policy for approved R2 documents

Keep marketing assets in the existing Vercel bundle. If document retention is approved, use a private `customer-documents` bucket with opaque per-document object keys. A database upload intent authorizes a single customer/key and expires after a proposed five minutes. Standard authenticated upload checks ownership, eligibility and expiry in Storage RLS. Keep upserts and raw list/download access denied. The native signed upload credential lasts two hours and has different policy timing, so it cannot implement this proposed five-minute authorization. [Supabase upload authorization behavior](https://supabase.com/docs/guides/storage/uploads/faq)

Quarantine every object until the worker verifies its actual type, size and scan outcome. Only current authorized users or staff can request a clean document. Prefer a re-authorized download path for immediate revocation. If the owner approves signed downloads, use a very short TTL, private no-store and audited issuance, recognizing the link remains valid until expiry. Use an approved allowlist and minimize or redact unnecessary account numbers before upload. Run expiration and hold-aware deletion jobs. Keep backups subject to the same access limits. [Supabase private buckets](https://supabase.com/docs/guides/storage/buckets/fundamentals)

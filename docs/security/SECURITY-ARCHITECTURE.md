# Security architecture

- Treat browser input, JWT claims before verification, and callbacks as untrusted. Verify signed identities, current role grants, customer linkage and row scope server-side. Staff operations also need AAL2.
- Separate public Vercel assets, Supabase gateway/Auth, Edge Functions, app tables, restricted applicant data, private Storage and external providers into trust boundaries. Use per-environment keys and exact origins. CORS does not authenticate a caller.
- Use server-only secrets for narrowly scoped ingestion, invitation and provider tasks. Keep service-role usage inside a reviewed adapter. Ordinary authenticated operations keep the user's identity through PostgreSQL authorization.
- Deny raw Data API access to applicant tables, enable explicit table-level grants/RLS and keep privileged functions narrowly executable. Redact inputs, secrets and personal data from observability. Use short-lived sensitive links and private responses with `Cache-Control: no-store`.
- Add request caps, server-verified CAPTCHA, keyed rate controls and replay-safe idempotency before opening intake. Deduplicate callbacks and verify signatures against the original request bytes.
- Enable CSP compatible with Auth and any approved CAPTCHA, HSTS in production, frame restrictions, content-type safeguards and referrer controls. Smoke-test actual Vercel headers and provider redirects. Keep deployment and recovery evidence sanitized.

See [authorization](AUTHORIZATION-AND-RLS.md), [threat model](THREAT-MODEL.md), and [security tests](../testing/SECURITY-TESTING.md).

# Release checklist

Attach requirement IDs, commit, environment, version, evidence, and reviewer. Each gate requires actual results.

- [ ] Confirm approved scope, owner decisions and terms, contact paths, retention and service-area policy.
- [ ] Install dependencies from lockfile and pass TypeScript, Oxlint, production build, unit and API validation.
- [ ] Replay and upgrade migrations, check RLS and grants, constraints, generated types and concurrent data integrity. Reconcile approved remote migration target and expected changes.
- [ ] Verify staff MFA/revocation and permissions, recovery, customer invitations and two-customer isolation through UI and API.
- [ ] Run complete R1 synthetic case from initial screening to staff review, verified match, accepted quote, invoice, independently verified payment and customer next steps. Test rejected transitions and immutable financial snapshots.
- [ ] Run responsive, keyboard and accessibility checks, verify production headers, Auth redirects and Vercel/Supabase isolation.
- [ ] Confirm backup checkpoint, recovery plan, operator access and agreed RPO/RTO. R2 includes timed isolated restore and approved Storage recovery/deletion verification.
- [ ] R2 only: rerun R1 regression, test gated applications, provider/payment/email, reports, security audit, final performance/accessibility, and production domain/SEO as approved. Include guides and sanitized acceptance evidence.
- [ ] Resolve or formally disposition open issues. No unresolved critical security issue can ship. Required provider/security gates cannot be assumed met.
- [ ] Confirm rollback plan, sign-offs and smoke monitoring. Update tracker evidence and changelog, then tag only the verified release.

See [test strategy](../testing/TEST-STRATEGY.md), [acceptance criteria](../testing/ACCEPTANCE-CRITERIA.md) and [deployment](../operations/VERCEL-DEPLOYMENT.md).

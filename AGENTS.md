# Engineering instructions

These instructions apply throughout the repository.

1. Start with [docs/README.md](docs/README.md), the [tracker](docs/releases/IMPLEMENTATION-TRACKER.md), and the architecture, workflow, security, and acceptance documents affected by the change.
2. Inspect Git state, relevant entry points, tests, and existing schema or migration history before writing code. Reuse established patterns and preserve working business behavior, backwards compatibility, approved design identity, and the React/Vite/Tailwind/Supabase/Vercel stack.
3. Implement the approved release and milestone scope. Record architectural changes and compatibility decisions in [Architecture decisions](docs/architecture/ARCHITECTURE-DECISIONS.md). Current documentation governs until a documented, approved decision supersedes it.
4. Version all database changes. Compare against existing migrations before adding one. Use local and isolated preview databases for testing. Never reset a hosted database or delete production data without explicit approval. Identify the hosted target and obtain approval before a production migration.
5. Keep secrets and applicant data out of browser bundles, source control, examples, logs, analytics, and development fixtures. Use [data classification](docs/security/DATA-CLASSIFICATION.md) and [retention rules](docs/security/PRIVACY-AND-RETENTION.md).
6. Implement input validation, server-side authorization, RLS and least-privilege grants as part of every affected change. Verify customer isolation and privileged paths. A deadline cannot waive a security or release gate.
7. Run the applicable checks in the [test strategy](docs/testing/TEST-STRATEGY.md) before declaring completion. Report commands, environments, results, and remaining gaps. Use actual records for production metrics, and record only tests or deployments that occurred.
8. Update affected documentation, the tracker, and changelog with the code. Include requirement IDs, implementation references, verification evidence, blockers, and compatibility impact. Mark a requirement VERIFIED only when its acceptance criteria have evidence.
9. Preserve approved copy and styling. Customer-facing copy must distinguish a potential opportunity from a landlord decision, service fees from rent, and demo behavior from live submission.
10. Keep the project's license unchanged until the owner authorizes a decision.

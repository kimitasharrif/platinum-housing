# Test strategy

| Layer | Required gates | Proposed tooling and evidence |
| --- | --- | --- |
| Frontend static | TypeScript strict, Oxlint and production build | `npm exec -- tsc -b`, `npm run lint`, `npm run build` run in `frontend`. Store commit, versions and exit codes. |
| Unit | Validation, integer amount and quote math, state machines, permission-derived UI logic | Add a small TS-capable test runner during feature work. Test exact cents, boundaries and stale transitions. |
| Database | Migration replay and upgrade, CHECK/FK/unique constraints, RLS/direct grants, auth claims, locks | Supabase CLI v3, synthetic pgTAP and concurrent integration fixtures. Store target, SQL migrations and negative test outcomes. |
| API | Auth/recovery, AAL, request validation, rate caps, ownership, retries, audit, signed providers | Local integration with real Auth/RPC/Edge behavior. Run two-customer/staff fixtures and approved provider sandboxes. |
| Browser | Public and staff/customer workflows end to end, responsive layouts, keyboard, critical AT and contrast | Chromium plus supported cross-browser targets using Playwright and accessibility checks. Manual assistive-tech review for key flows. |
| Operations | Build config and secrets, preview isolation, production headers, migration verification, recovery | Review deployment settings and logs, run isolated restore drill, record RPO/RTO and approval. |

Run pre-merge checks against clean installs and disposable local data. Run end-to-end and negative authorization tests on an isolated preview. R2 repeats the R1 regression suite and inspects new provider, document and finance paths. The baseline repo has no committed automated suite. During the documentation milestone only the frontend commands and documentation validations listed in the [tracker](../releases/IMPLEMENTATION-TRACKER.md) are execution evidence.

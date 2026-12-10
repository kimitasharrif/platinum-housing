# System architecture and repository audit

## Audited baseline

Inspection on December 9, 2026 covered local Git, tracked and relevant hidden files, config, public assets, source entry points, and package manifests/lockfile. Baseline `main` and local `origin/main` both pointed to `a52399e` (frontend push) after `2d52325`. The initial working tree was clean. No tags, preexisting agent instructions, license file, or `docs/` tree appeared. No Git fetch was needed for the local snapshot.

| Area | Actual repository state | Treatment |
| --- | --- | --- |
| Frontend | npm lockfile v3. React, TypeScript, Vite, Tailwind through `@tailwindcss/vite`, and Oxlint. Browser entry in `main.tsx`, root in `App.tsx`. React Router installed without active routes. | Preserve homepage and the build chain. Add routes and backend adapters incrementally. |
| Homepage | Single-page anchor navigation, responsive header, services, static catalog, FAQ, locally hosted fonts, placeholder SVG mark and responsive WebP assets. | Reuse current layout and tokens. Approve brand, contact, policy, domain and photo choices before launch. |
| Screening | Keyboard-aware demo dialog, local-only validation, pricing presets and demo confirmation. Demo fields differ from the seven owner questions. | Reuse interaction patterns. Introduce server submit and approved field mapping in M04. |
| Configuration | Contact/social and policy values empty. `PLATINUM_SITE_ORIGIN` is optional in the static HTML finalizer. HTML and robots directives prevent intended demo indexing. | Keep safe defaults. Add environment-specific backend config at M02 and live contact only after approval. |
| Backend | No checked-in Supabase directory, CLI config, migrations, Edge Functions, generated types, SDK integration, Auth or RLS. The owner reports a hosted project exists. Its remote state is uninspected. | Local-first foundation and authorized hosted inventory before promotion. |
| Operational features | No admin, customer portal, live contact, case, matching, payment, document, or notification code. | Planned in the tracker. |
| Tests/deployment | No tracked automated suite, CI pipeline, `vercel.json`, or hosted deployment evidence. Frontend lint, TypeScript and production build scripts exist. | Baseline commands in [tracker](../releases/IMPLEMENTATION-TRACKER.md). Add gates with each milestone. |
| Hygiene | Four unrelated tracked zero-byte files in frontend (`cva`, `frontend@0.0.0`, `npx`, `vite`). | Leave for separate reviewed housekeeping. No build failure observed in this milestone. |

## Target architecture

```mermaid
flowchart LR
  B["React on Vercel: public / admin / portal"] --> H["Supabase Auth: user identity and MFA"]
  B --> E["Edge Functions: intake, invitations, providers"]
  B --> G["Supabase Data API: approved RPCs"]
  E --> G
  H --> G
  G --> D["PostgreSQL: private app and ops schemas with RLS"]
  E --> S["Private Storage (R2 and approved)"]
  E <--> P["Approved payment, email and verification providers (R2)"]
```

Vercel serves the existing SPA. Supabase provides Auth, PostgreSQL, Edge Functions and approved private Storage. Thin Edge endpoints handle external protocols and privileged service operations; database functions enforce business invariants, ownership and atomicity. Public catalog and authenticated operations use explicit projections; application tables are unexposed. Keep environments isolated. No additional application server or database is required by this design.

See [frontend](FRONTEND-ARCHITECTURE.md), [backend](BACKEND-ARCHITECTURE.md), [schema](DATABASE-ARCHITECTURE.md), and [decisions](ARCHITECTURE-DECISIONS.md).

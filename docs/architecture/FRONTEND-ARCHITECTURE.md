# Frontend architecture

## Current

`frontend/src/main.tsx` mounts `App.tsx`. Home modules live under `features/home`; `features/screening` owns the local demo, pricing preset, and validation; shared layout and UI are in `components`. `src/index.css` imports Tailwind and defines CSS-first tokens. Brand and raster assets are under `public/`. Keep the current source and asset layout unless a reviewed change improves a real feature. The current router dependency has no configured routes.

## Proposed

- Add a small React Router composition for public `/`, Auth callback/recovery, protected `/admin/*`, and `/portal/*`. Preserve the public section anchors and asset paths. Enable SPA deep-link handling when protected routes ship.
- Put route shells and authorization-aware navigation in layout composition. Use lazy feature bundles for protected workflows. Route checks guide UX while APIs and RLS enforce access.
- Keep typed form state, DTO validation, authorization policy, and data access separate. Centralize browser config, Supabase client and database-generated types. Keep demo mode truthful and keep auth/deployment failures visible.
- Key query state by identity and environment. Clear it at sign-out or account switch. Exclude private records from static HTML, analytics, custom persistent cache, and error messages. Preserve focus on pending/retry states and prevent double submits without losing idempotency.
- Use same-origin verified links through Auth. Avoid arbitrary URL redirects. Use explicit previews and navigation items only for available routes.

See [design system](../design/DESIGN-SYSTEM.md), [admin routes](../design/ADMIN-DASHBOARD.md), and [customer portal](../design/CUSTOMER-PORTAL.md).

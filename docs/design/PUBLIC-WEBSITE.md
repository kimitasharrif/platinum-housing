# Public website

The existing homepage lives at `/` with in-page sections for Home, About, Process, Housing Solutions, Pricing, FAQ, and Contact. Keep the hero, responsive anchors and transparent pricing. Current Get Pre-Screened opens a local-only demo with category preset. Contact details and live submissions are pending. Use the [audit](../architecture/SYSTEM-ARCHITECTURE.md) as the baseline.

R1: map the [confirmed questions](../workflows/PRE-SCREENING.md), add owner-approved notices and a resilient live intake flow. Show receipt only after commit. Preserve corrected form inputs on recoverable failures. Add approved contact channel and protect the contact form if used. Confirm published service prices are consistent with the active catalog.

R2: approve canonical domain, SEO and visual regression; keep preview noindex and protect preview access. Approve policy pages before adding links. Preserve accessible dialogs, FAQ interactions, supported widths and color contrast. See [deployment](../operations/VERCEL-DEPLOYMENT.md).

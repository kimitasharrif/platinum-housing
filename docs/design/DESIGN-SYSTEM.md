# Design system

The CSS-first Tailwind tokens are defined in [index.css](../../frontend/src/index.css). Use navy surfaces, gold accents, readable body text, Poppins and Montserrat Variable. Reuse Button variants, SectionHeading, Accordion, ResidentialImage and Reveal where suitable. Retain visible focus behavior, minimum practical touch size, breakpoints and user reduced-motion preferences.

| Pattern | Standard |
| --- | --- |
| Forms | Explicit labels, grouped fields, help text, field errors and summary focus. Preserve valid inputs on failure; expose disabled processing state and correction readiness. |
| Navigation | Landmark labels, keyboard and focus restoration, stack/drawer on small screens. Active route reflects context and permissions. |
| Data views | Scoped loading, no-data, retry/error and stale-edit states. Add semantic headers, sort status and filter reset. |
| State and feedback | Use text plus icons, avoid color-only meaning, provide live announcements for changes. Display meaningful payment and landlord statuses separately. |
| Dialogs | Label, focus trap, escape, return focus to trigger. Use as a focused interaction, not as a long-running case workspace. |

See [admin dashboard](ADMIN-DASHBOARD.md) and [public website](PUBLIC-WEBSITE.md).

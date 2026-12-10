# Functional requirements

| Module | 1.0.0 | 1.1.0 |
| --- | --- | --- |
| Public | Preserve homepage, responsive navigation, service copy, pricing and FAQ. Approved contact channel or secure contact form. Screening with seven confirmed questions, receipt and manual queue. | Approved production SEO, custom domain and private-route discovery controls. |
| Identity | Admin and customer Auth, recovery, invites, session handling, admin MFA, authorized provisioning, protected routes and server authorization. | Revalidate controls and incident runbooks across new surfaces. |
| Staff | Dashboard with real aggregates, requests and reviews, customer profiles, cases with notes and history, landlord/property/match management, service catalog, quotes, invoices, manual payment, in-app notifications, settings and audit. | Application queues, authorized document review, communications and delivery history, operational and financial reports and downloads. |
| Customer | Own screening, case, quote, invoice, payment and next-step status. Accept proposed service terms through a versioned quote. | Complete post-payment profile and steps, provider handoffs, approved uploads, application status, online payments when available, and invoice downloads. |
| Data | Versioned PostgreSQL migrations, grants/RLS, types, Edge Functions and environment isolation. | Reporting, verification, Storage and integrations with tested maintenance, recoverability and retention. |

Full completion is defined by the [acceptance criteria](../testing/ACCEPTANCE-CRITERIA.md) and individual [tracker rows](../releases/IMPLEMENTATION-TRACKER.md). Implementation state is tracked there.

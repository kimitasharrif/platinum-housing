# User roles

| Role or principal | Allowed scope | Provisioning |
| --- | --- | --- |
| Visitor | Published marketing and safe catalog projection, anonymous screening/contact submission | Public |
| Customer | Own customer-visible screening, cases, quotes, invoices, and notifications. Own application actions after gate | Verified invitation and explicit customer-to-Auth binding |
| Admin (operations) | Intake, reviews, assigned cases, approved matching, catalog/quote actions with explicit grants, and operational notifications | Owner-approved staff grant and AAL2 |
| Finance officer | Invoice and payment work, with independent verification and audit | Separate authenticated staff account, explicit grants and AAL2 |
| Super admin | Explicit administrative permissions for users, settings, and audits. High-risk access remains permission-scoped | Controlled first bootstrap and owner-approved role changes, AAL2 |
| Integration worker | One operation or provider event lane, narrowly scoped server grant | Environment-specific managed credential |

A staff title does not grant access to restricted application identity or documents. Require explicit permission plus an assigned case or approved financial scope. The R1 admin role covers case management. Separate case-manager roles can be added through a documented change. See [RLS](../security/AUTHORIZATION-AND-RLS.md) and [admin routes](../design/ADMIN-DASHBOARD.md).

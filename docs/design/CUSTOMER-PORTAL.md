# Customer portal

The R1 route shell, sign-in, operator-prepared invitation claim, scoped case and financial views, and in-app notices are implemented locally. Hosted rollout requires its migrations, approved invitation delivery, recovery configuration and functional checks. Invite acceptance binds a customer to a verified Auth user. The public site remains accessible without an account. [Authentication](../security/AUTHENTICATION.md)

| Route | Release | Content and action |
| --- | --- | --- |
| /portal/login and /portal/accept-invite | R1 | Sign in, recover, accept valid invitation, re-request help if expired. |
| /portal | R1 | Own active cases, screening status, notices and plain-language next step. |
| /portal/cases/:id | R1 | Own timeline, presented opportunities, quote and invoice links, no staff notes. |
| /portal/quotes/:id | R1 | Review and accept live exact terms/fees, show expired or superseded offer state. |
| /portal/invoices/:id | R1 | Issued snapshot, verified amount and approved payment instructions. R2 adds gated online checkout and invoice download. |
| /portal/applications/:id | R2 | Current payment eligibility, application steps, authorized provider handoffs, optional approved documents and landlord status. |

All pages have accessible loading, empty, action failure and unavailable states. Render status in words and use a short next-action description. Hide unavailable release navigation. On closure or payment reversal provide a safe contact/follow-up route rather than showing restricted details. Test direct URLs and two-customer isolation. See [application workflow](../workflows/RENTAL-APPLICATIONS.md).

# Case management

A reviewer manually qualifies a screening request for assistance. Case creation locks that request, verifies its eligible review outcome, inserts one case, assigns an authorized staff owner, writes initial status history, and records the action in the audit log. A repeated request returns the same case for the same idempotency key. A second unrelated attempt conflicts.

| Current state | Allowed next states |
| --- | --- |
| open | searching, closed |
| searching | matched, closed |
| matched | searching, assisting, closed |
| assisting | searching, completed, closed |
| completed or closed | Terminal. Reopening needs a reviewed policy or a new case. |

Entering matched requires a verified eligible match. Entering assisting requires accepted service terms and qualifying verified payment. Status changes require an explicit reason, expected row version and matching permission. Append history in the same transaction. Internal case notes remain separate from customer-facing next-step copy. Reassignment updates the active owner and records prior and new staff IDs in audit. Customer enquiries and status notices use sanitized summaries. R2 adds inline follow-up and communication history. See [matching](HOUSING-MATCHING.md) and [authorization](../security/AUTHORIZATION-AND-RLS.md).

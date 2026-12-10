# User stories

| Actor | Story | Observable outcome |
| --- | --- | --- |
| Renter | I want to ask for help without a login or payment. | A valid free submission receives a receipt and appears once in the staff queue. |
| Renter | I want to know what is needed before I agree. | Approved pricing, match context, terms version, and fee summary are visible on my quote. |
| Reviewer | I need to retain the original responses as I learn more. | Intake answers remain intact. A review or clarification creates a separate timeline item. |
| Case admin | I need to offer a real potential rental and track its availability. | A proposal opens only from a verified match on my case, and pulls availability as of its verification. |
| Finance reviewer | I need retries to preserve one ledger entry. | Retried acceptance returns the same invoice. Duplicate payment evidence or provider events do not count twice. |
| Customer | I want status for my own case without learning anything about another. | URLs and direct endpoint requests for another customer are denied. No internal notes appear. |
| Applicant | I want to complete verification with a trusted provider. | A valid paid case gets a short-lived handoff and the portal shows status without retaining underlying secrets. |
| Owner | I want to know what needs attention and what has been delivered. | Dashboard values reconcile to permitted records and the tracker traces status to evidence. |

See the [acceptance criteria](../testing/ACCEPTANCE-CRITERIA.md) for end-to-end scenarios.

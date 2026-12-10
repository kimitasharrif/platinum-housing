# Preliminary screening

The initial request needs no account or payment. A receipt gives the applicant a reference for later communication. It is not a lookup credential.

| Owner-confirmed question | Proposed normalized answer |
| --- | --- |
| Do you have any previous evictions? | Boolean |
| Do you have verifiable proof of income? | Boolean. Collect no evidence at this stage. |
| What is your monthly rental budget? | Integer USD cents, greater than zero |
| How many bedrooms are you looking for? | Non-negative small integer with 0 for studio |
| What city or area would you prefer? | Bounded city or area string |
| How soon are you looking to move? | Controlled timeframe, optional calendar date |
| Do you currently have funds available for the security deposit and move-in costs? | Yes, no or partial. Do not collect balances. |

Proposed operational fields pending final field/copy approval are first name, last name, email, phone, preference for email/phone/SMS, US state, housing type, optional notes, referral source, and versioned privacy acknowledgement. Collect a contact destination for the chosen method and verify ownership separately during invite. Use SMS only when enabled and approved. Referral capture/reporting is R2. Explain that notes should exclude identity numbers, financial details, and documents.

### States and validation

`submitted → in_review ↔ needs_clarification → reviewed → closed`. Withdrawal is allowed before closure under staff permission or an authenticated linked customer workflow. A review can recommend opening a case, waiting for clarification, or closing the request. A case tracks searching and matching independently.

The public endpoint validates size, types, length, allowed values, contact formats and active notice version. Retries preserve the idempotency key for the same payload. Submit creates a provisional customer, request, acknowledgement and notification together. The system returns a generic reference without account enumeration. Staff reconcile possible duplicates later using verified identity evidence. See [API](../architecture/API-REFERENCE.md) and [intake acceptance](../testing/ACCEPTANCE-CRITERIA.md).

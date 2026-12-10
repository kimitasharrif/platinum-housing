# Post-payment rental applications

Release 1 shows payment and authorized next-step instructions in the private portal. Release 1.1 adds application records and submission. A backend transaction opens the application only for an eligible case, customer, match and fully verified invoice. The same gate is checked before sensitive edits, provider handoffs and submission.

| Owner-identified information | Collection design |
| --- | --- |
| Full legal name, birth date, current residential address | In a restricted application record only after approval and gate |
| Email and phone | Reuse customer's existing verified contact when applicable. Record purpose-specific verification status separately. |
| Identity and income verification | Prefer an authorized provider or verified landlord. Store verification type, status, timestamps and opaque non-secret reference. |
| SSN and identity security questions | Direct to the authorized party when legitimate and approved. No platform fields or storage for full SSN or identity security answers. |
| Bank statements and recent pay stubs | Optional production blocker pending necessity and safeguards. Prefer a provider outcome. Original files only through an approved, restricted and expiring workflow. |

State model: `awaiting_information → draft → submitted → staff_review → awaiting_landlord → approved_by_landlord | declined_by_landlord → completed`. The system can enter `suspended` on lost payment eligibility and `withdrawn` by an authorized path. Collect signed acknowledgement and ensure approved requirements are complete before submission. Record landlord source and time with a decision. Keep operational follow-up distinct from the landlord decision. See [data handling](../security/PRIVACY-AND-RETENTION.md).

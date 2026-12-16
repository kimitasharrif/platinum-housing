# Privacy and retention

Owner and appropriate privacy/legal reviewers must approve notice text, purposes, consent/acknowledgement distinctions, customer rights process, service territories, document handling and retention before live intake. Assess applicable tenant-screening, housing, consumer, payments and privacy requirements with qualified review. The durations below are design proposals. [FTC guide to protecting personal information](https://www.ftc.gov/business-guidance/resources/protecting-personal-information-guide-business)

The owner confirmed that [public screening notice](https://platinum-housing-solutions.vercel.app/privacy-policy) version `1.0.0` was approved and live intake was activated. The notice carries a noindex header and the owner-supplied privacy contact. Operational retention and rights-request evidence and the separate application collection policy remain launch gates for their respective release requirements.

| Code | Class and proposed schedule |
| --- | --- |
| PUB | Approved public material, while active and approved. Archive old assets as required for change history. |
| CFG | Staff grants/settings, while effective plus 12 months of change evidence. |
| ID | Customer and contact records, active plus 12 months after last case closure or last contact if no case. |
| CASE | Screening, matching and case work, 12 months from final closure or last activity if abandoned. |
| FIN | Financial records, proposed 7 years pending tax, contractual and statutory review. Retain minimum identifying fields. |
| APP | Approved application information and verification summaries, proposed 90 days from final decision or withdrawal. |
| DOC | Approved supporting objects and review metadata, as short as practical with proposed 30-day maximum after verification or closure unless approved hold applies. |
| OPS | Delivery, idempotency and rate controls. Delivery 90 days, ingress keys 24 hours, rate buckets 24 hours. |
| AUD | Audit/security events and privacy request decisions, proposed 12 months subject to approved legal and security policy. |
| CONS | Privacy acknowledgement and relevant authorization, proposed 12 months after closure or longer when needed to establish legitimate basis. |

Before R1 live intake, name the privacy owner and verify the controlled manual procedure for rights requests, holds and expiry. R2 adds the application queue and retention worker. Compute expiry from defined lifecycle events. Use narrowly scoped executors and audit deletion jobs without copying deleted data. An authorized hold pauses deletion, and closed holds resume it. Verify a rights requester through an approved channel and redact exports. Delete Storage objects and metadata consistently, track failure/retry, and ensure restored backups reapply deletions and holds before returning to service. Keep backups isolated under provider retention. See [backup and recovery](../operations/BACKUP-AND-RECOVERY.md).

Manual payment proof uses the supporting-object schedule. Reviewed proof is hidden from ordinary staff review after 30 days. The protected operator function `ops.purge_manual_payment_evidence` clears expired proof in bounded batches and audits the count while preserving the financial ledger. Run it under the approved retention procedure after checking for authorized holds. No production cleanup schedule is installed by the migration.

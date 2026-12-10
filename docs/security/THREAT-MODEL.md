# Threat model

| Boundary and threat | Control | Evidence required |
| --- | --- | --- |
| Visitor to intake, bulk abuse and account discovery | CAPTCHA and server rate buckets, idempotency, generic receipt, no lookup endpoint | Concurrent retry, quota and differential response tests |
| Portal to database, object reference swapping | Purpose-scoped RPC, Auth UUID linkage, RLS and allowlisted projections | Two users exercise APIs directly with each other's IDs |
| Staff takeover or elevation | MFA/AAL2, live role lookup, local callback validation and restricted bootstrap | AAL1 mutation denial, grant revocation, final-supervisor invariant |
| Fraudulent quote or payment | Locked snapshots, integer cents, independent verifier and provider signature/idempotency | Tampered amount, duplicate and reversed payment tests |
| External document intake, malicious or oversized file | Private quarantine, allowlist inspected MIME, malware scanning, short-lived grants and deletion | Blocked access before scanning and revoked expired object access |
| Logs/backups and preview, disclosure | Redaction, isolated environments, restricted exports and rotation | Build/log review, deployment target evidence and isolated restore test |
| Staff insider, browsing or destroying records | Assignment and permission scope, audit, reason capture and separate operator privileges | Unassigned access denied, audit immutability and negative deletion tests |
| Callback and in-flight races | Signature verification, locked rows, event receipts, monotonic transitions and reconciliation | Duplicate, reordered, concurrent, and re-entrant fixtures |

Owners assign incident contacts and response times before rollout. Review this model for new integrations, data fields or privileges. See [release checklist](../releases/RELEASE-CHECKLIST.md).

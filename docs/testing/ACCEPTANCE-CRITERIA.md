# Acceptance criteria

| Scenario | Preconditions and exercised behavior | Expected evidence |
| --- | --- | --- |
| Public usability | Build frontend; visit homepage and navigate on mobile/desktop; submit valid approved screening without login | Current homepage survives, request writes exactly once, receipt shows after commit, no personal data in URLs/telemetry |
| Intake recovery | Replay same key, change payload under same key, hit cap, submit malformed payload and run concurrent valid submissions | Same result, conflict, rate response, field guidance, unique references and no orphan records |
| Staff access | Test password recovery, AAL1 and AAL2, assigned/unassigned users and revocation | Auth succeeds in designated scope only; direct endpoints deny before privileged actions |
| Operational chain | Manual review then case, verification, presented match and quote | Audit and state history agree. Unverified or withdrawn match cannot produce a new offer. |
| Finance | Accept terms twice concurrently, issue invoice, change catalog, record pending/partial payment and verify with separate user | One invoice; historical totals preserved; pending and partial still gated; full verified amount exposes approved next step. |
| Customer privacy | Two invited customers use same URLs and API IDs including match and billing records | Only own safe summaries, no internal notes or customer existence leak |
| R2 application | Attempt before payment, proceed after paid, verify provider, suspend after reversal and record landlord outcome | Authorized steps only during eligibility, no prohibited fields, duplicate provider callbacks safe, accurate final attribution |
| R2 delivery and reports | Exercise templates, provider test payment/refund, downloads, lead source and authorized reports | Minimal email content, ledger reconciliation, safe export, accurate attribution and download scope |
| Release operations | Rebuild from lockfile, preview and production config, migration upgrade, backup restore | Recorded environment evidence and sign-offs. Security and launch gates satisfied. |

All scenarios require actual executed evidence before VERIFIED status. See [security tests](SECURITY-TESTING.md), [release checklist](../releases/RELEASE-CHECKLIST.md) and detailed [tracker](../releases/IMPLEMENTATION-TRACKER.md).

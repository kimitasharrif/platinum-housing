# Troubleshooting

| Symptom | Check | Safe recovery |
| --- | --- | --- |
| Vite demo errors after change | Root path, Node 24, npm lock, lint/type/build logs | Reinstall using `npm ci` from frontend when needed; rerun build and preview. |
| Local Supabase unavailable | CLI pin, Docker readiness, local ports, config | Start local stack, inspect status and fix port collisions without contacting production. |
| Auth callback or MFA fails | Approved origin/redirect, token expiry, AAL, live staff grant | Use exact environment URL, reset process on approved recovery channel, avoid privilege bypass. |
| Unexpected 404 or 403 | Verified user, current assignment, permission and privacy projection | Reproduce using synthetic A/B accounts, inspect sanitized request ID. |
| Intake retry or provider timeout | Idempotency scope, CAPTCHA result, queue/outbox and intent | Retry same request key for same payload. Reconcile provider before replay of external side effects. |
| Payment not reflected | Invoice, verifier, evidence reference, provider event/dedup, ledger | Reconcile external proof and retry the authorized operation. Keep application gated while disputed. |
| Migration mismatch | Target banner, local history, approved dry run | Stop promotion, inventory drift and prepare a reviewed baseline or forward repair. |
| File unavailable | Approved access, scan, expiry, owner/assignment | Resolve through approved review or request replacement. Re-issue a narrowly scoped short-lived grant for safe files. |

Attach redacted correlation IDs and environment info to troubleshooting records. See [migrations](DATABASE-MIGRATIONS.md), [security](../security/SECURITY-ARCHITECTURE.md) and [runbook](BACKUP-AND-RECOVERY.md).

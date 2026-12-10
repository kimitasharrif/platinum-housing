# Backup and recovery

Before live pilot, confirm the production project's backup/PITR plan, schedule and operator access. Proposed RPO 24 hours and RTO 4 hours are acceptance targets pending a timed drill. Keep recovery evidence and sensitive data access restricted.

| Surface | Backup and recovery evidence |
| --- | --- |
| PostgreSQL | Confirm usable recovery point, restore to isolated target, check counts/invariants and run integrity, RLS and Auth linkage smoke tests. |
| Private Storage | Use a separately approved object backup or recovery process. Supabase database backups retain metadata but do not restore deleted object bytes. Verify control of object history, keys, expiry and deletion holds. |
| Auth and runtime configuration | Catalogue authorized origins, MFA settings, roles and configuration. Re-establish required secrets and third-party connections through their managers, with non-production replacements in drills. |
| Frontend and functions | Restore a known Git revision and compatible migration/API set. Confirm Vercel configuration and project references. |

For a drill, nominate operator and observer, freeze test writes if necessary, record start and recovery point, isolate restore from providers and customer traffic, reconcile payments and file metadata, reapply deletion/hold ledger, and validate permissions before any possible cutover. Do not overwrite a live database as a routine rollback. Keep sanitized RPO/RTO evidence in the release review and schedule periodic drills after launch. [Supabase database backup guidance](https://supabase.com/docs/guides/platform/backups)

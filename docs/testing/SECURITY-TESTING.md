# Security testing

Use synthetic data and an authorized local/isolated preview stack. Test both permitted and denied forms of each operation. The absence of a visible UI action is not sufficient evidence.

1. Test anonymous raw applicant reads/payloads and privileged RPC execution, then verify customer A cannot read or mutate customer B records by direct URL, API call, relation path, or filter.
2. Test live grant changes, user-supplied metadata and revoked sessions, AAL1 denial vs AAL2, assignment restrictions, final supervisor preservation and customer link claim limits. Check no customer can add a staff grant.
3. Run malformed and oversize intake, CAPTCHA failure, public quota recovery, parallel submissions and duplicate keys. Compare response shape for existing and new contact addresses.
4. Reject illegal or stale case transitions and wrong-case invoice operations. Verify issued snapshots immutable, different manual verifier enforced, ledger idempotent and post-payment state rechecked on reversal.
5. Confirm the protected object namespace, actual type and size checks, quarantine, upload intent creation and expiry, revocation and deletion. If signed downloads are approved, verify their short TTL and audit. Use harmless fixture files. Verify workers retain limited scope.
6. Review direct grants, function owners and execution roles, RLS predicates, RPC response allowlists, browser bundle, logs, emails, events and headers for exposures. Verify audit cannot be changed by ordinary users.
7. Validate backup access, restore isolation and known object exclusions. Check preview cannot reach production records or provider production accounts.

Ship no release with unresolved critical findings. Log issue severity, environment, test case, redacted evidence, fix and retest. See [threat model](../security/THREAT-MODEL.md).

# Authorization and row-level security

Application tables live in unexposed `app` and `ops` schemas. Deny direct access to browser roles. Expose named RPCs in the API schema and route flows needing abuse protection, Auth admin APIs, provider callbacks or secrets through Edge Functions. Revoke PUBLIC execute on app functions. Grant only deliberate entry points and keep their argument schemas narrow.

| Principal | Select | Mutation |
| --- | --- | --- |
| Anonymous | Allowlisted published catalog projection | Public screening/contact ingress through guarded Edge Functions only |
| Authenticated customer | Explicit projections where verified `auth.uid()` matches the case/customer binding | Own quote acceptance, preferences and allowed application steps through constrained operations |
| Staff AAL2 | Canonical role-permission check plus case assignment or approved module scope | Purpose-specific functions. Finance verifies separately from recorder. Audit readers have explicit privilege. |
| Worker / integration | Only rows and columns required for the operation | Narrow service operations with authenticated provider actor/event and deduplication where relevant |
| Schema operator | Approved migration or recovery context | Role/config operations with limited operator access and reviewed evidence |

The M02–M06 migrations use `ops.actor_id()` and `ops.actor_aal()` to read PostgREST's validated request JWT claims without granting the executors access to the managed Auth schema. Executor roles remain private. Repository tests set synthetic JWT claims under controlled local SQL roles to verify the same policies.

Enable RLS when creating each application table. Specify USING and WITH CHECK where applicable. Internal definer RPCs must have fixed safe search paths, fully qualified objects, isolated NOLOGIN/NOBYPASSRLS executor roles with narrow grants, and keep `auth.uid()`/verified AAL checks. Separate authorization lookup from row-policy recursion. Confirm effective role and FORCE RLS behavior in tests, since privileged database roles can bypass policies. Use current permission rows for immediate revocation. Customer reads of staff-managed data use allowlisted projections, never whole-table projections or unrestricted SECURITY DEFINER views. Parent foreign keys and indirect ownership checks enforce consistency across records. See [table policy matrix](../architecture/DATABASE-ARCHITECTURE.md) and [database tests](../testing/SECURITY-TESTING.md). [Supabase RLS guidance](https://supabase.com/docs/guides/database/postgres/row-level-security)

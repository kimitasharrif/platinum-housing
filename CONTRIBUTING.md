# Contributing

1. Start at the [tracker](docs/releases/IMPLEMENTATION-TRACKER.md) and identify the requirement and milestone. Inspect the current implementation before changing it.
2. Use a topic branch from current `main`. Preserve the public homepage and isolate schema changes in timestamped migrations. Review [database migration rules](docs/operations/DATABASE-MIGRATIONS.md).
3. Use synthetic fixtures in local or approved preview environments. Run the relevant frontend, database, permissions, and workflow tests from the [test strategy](docs/testing/TEST-STRATEGY.md).
4. Include requirement IDs, commands with results, screenshots for user-visible changes, and schema or deployment impact in the review. Attach sanitized evidence. Update the relevant docs, tracker, and changelog.
5. Ask for security review when touching permissions, Auth, payments, sensitive data, Storage, or recovery. Use the [release checklist](docs/releases/RELEASE-CHECKLIST.md) for release sign-off.

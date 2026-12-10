# Non-functional requirements

| Attribute | Proposed measure and release gate |
| --- | --- |
| Accessibility | WCAG 2.2 AA target. Verify keyboard, focus, responsive reflow and screen-reader paths for screening, login, quotes and payment status. Release 2 includes full audit and critical fixes. |
| Performance | Candidate budgets under comparable conditions: public LCP at or below 2.5 seconds at p75 and p95 core API at or below 1 second before external provider time. Record profile, sample size and budgets before acceptance; use pagination and image optimization. |
| Availability | Agree operational support hours, alert ownership and error budgets with the owner. Measure submission failures and queue age using sanitized telemetry. Keep demo mode honest when live intake is unavailable. |
| Data integrity | Atomic state changes, immutable issued financial snapshots, concurrency tests, append-only audit, and integer USD cents. |
| Security and privacy | Deny by default, admin MFA, per-object access, environment isolation, retention gates, and incident response. No open critical security findings. |
| Maintainability | Strict TypeScript, generated database types, Vite lockfile, versioned migrations, documented compatibility, and reproducible checks. |
| Recoverability | Owner signs off on RPO/RTO after isolated restore timing. Proposed RPO 24 hours and RTO 4 hours for pilot, subject to plan and drill evidence. |

See [test strategy](../testing/TEST-STRATEGY.md), [recovery](../operations/BACKUP-AND-RECOVERY.md) and [security architecture](../security/SECURITY-ARCHITECTURE.md).

# Release strategy

| Version | Planned share | Delivery |
| --- | ---: | --- |
| v1.0.0 | 70 of 100 effort points | First live operational pilot platform, after core end-to-end and security gates |
| v1.1.0 | 30 of 100 effort points | Verified production platform completion and approved integrations |
| v1.0.1 and later patches | Outside initial scope allocation | Critical compatible fixes with applicable regression and security checks |

Follow semantic versioning and keep the [changelog](../../CHANGELOG.md) under Unreleased until a release is verified. Create a signed-off release tag only after approval and recorded evidence. Track planned, blocked and verified work in the [tracker](IMPLEMENTATION-TRACKER.md). A release may be technically staged before approval, but a required blocked feature remains incomplete unless the owner formally changes scope. A dormant integration must be disabled and honestly presented.

The final target is **Thursday, December 10, 2026 at 6:00 PM Africa/Nairobi (EAT, UTC+3)**. As of the December 9 audit, only the documentary milestone and preserved demo have verification credit. Both functional releases by that deadline are not feasible based on the missing backend, credential and privacy dependencies and required independent testing. The attainable near-term objective is a reviewed documentation baseline and, subject to tooling readiness, progress on the local foundation. Set new release dates once the foundation is proven and owners confirm dependencies.

Critical sequence: M01 audit → M02 foundation → M03 staff auth plus M04 intake → M05 review → M06 customer/case → M07 verified match → M08 quote/invoice/settlement → M09 portal → M10 security and preview sign-off. Isolated environment configuration, approved privacy/terms, finance staffing and CAPTCHA are parallel gates. Release 2 adds the gated application, integration/recovery evidence and full R1 regression before launch.

See [Release 1.0.0](RELEASE-1.0.0.md), [Release 1.1.0](RELEASE-1.1.0.md), and [release checklist](RELEASE-CHECKLIST.md).

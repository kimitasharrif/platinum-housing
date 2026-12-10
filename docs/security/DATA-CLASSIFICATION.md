# Data classification

| Class | Examples | Handling |
| --- | --- | --- |
| Public | Brand assets, published rates, approved public contact details | Public cache allowed. Review for data leaks on publish. |
| Internal | Staff assignment, property sourcing, operational configuration and audit correlation IDs | Staff need-to-know, retain audit references and redact operational exports. |
| Personal | Contact details, rental circumstances, review content, customer profile, case notes, billing metadata | Restricted projection, staff permissions, private caches and audit of sensitive reads. Use synthetic fixture data outside production. |
| Restricted | DOB, legal name and current address in application context, income/identity verification status, approved original supporting files | Minimize collection, require extra permission and purpose, isolate storage, time-bound access and deletion. |
| Prohibited in platform | Full SSN, identity security answers, bank login or account credentials, card data, CPNs or falsified documents | Keep outside platform data models, forms, file requests, telemetry and support tooling. Use the authorized party's workflow where legitimate and approved. |

Customer receipt references and identifiers are not authenticators. Signed URLs and payment checkout tokens are secrets, even when related records use non-secret references. See [privacy](PRIVACY-AND-RETENTION.md).

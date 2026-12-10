# Entity relationships

Logical R1 and R2 views. Parent keys, join restrictions, nullability and details are in the [database dictionary](DATABASE-ARCHITECTURE.md).

## R1 identity, intake and cases

```mermaid
erDiagram
  AUTH_USERS ||--o| PROFILES : supplies
  AUTH_USERS o|--o| CUSTOMERS : binds
  PROFILES ||--o{ USER_ROLES : holds
  ROLES ||--o{ USER_ROLES : grants
  ROLES ||--o{ ROLE_PERMISSIONS : includes
  PERMISSIONS ||--o{ ROLE_PERMISSIONS : maps
  CUSTOMERS ||--o{ CUSTOMER_INVITATIONS : receives
  CUSTOMERS ||--o{ SCREENING_REQUESTS : submits
  CUSTOMERS ||--o{ CONSENT_RECORDS : acknowledges
  SCREENING_REQUESTS o|--o{ CONSENT_RECORDS : relates
  SCREENING_REQUESTS ||--o{ SCREENING_REVIEWS : reviewed_by_staff
  SCREENING_REQUESTS ||--o| HOUSING_CASES : opens
  PROFILES ||--o{ HOUSING_CASES : assigned
  HOUSING_CASES ||--o{ CASE_NOTES : has
  HOUSING_CASES ||--o{ CASE_STATUS_HISTORY : tracks
  PROFILES ||--o{ NOTIFICATIONS : receives
```

## R1 inventory and billing

```mermaid
erDiagram
  LANDLORDS ||--o{ PROPERTIES : offers
  PROPERTIES ||--o{ HOUSING_MATCHES : considered_for
  HOUSING_CASES ||--o{ HOUSING_MATCHES : contains
  HOUSING_MATCHES ||--o{ QUOTES : supports
  HOUSING_CASES ||--o{ QUOTES : receives
  QUOTES ||--o{ QUOTE_ITEMS : snapshots
  SERVICE_CATALOG ||--o{ QUOTE_ITEMS : sources
  QUOTES ||--o| INVOICES : issues
  INVOICES ||--|{ INVOICE_ITEMS : snapshots
  INVOICES ||--o{ PAYMENTS : settles
```

## R2 applications and operations

```mermaid
erDiagram
  INVOICES ||--o| RENTAL_APPLICATIONS : qualifies
  RENTAL_APPLICATIONS ||--o| APPLICANT_DETAILS : restricts
  RENTAL_APPLICATIONS ||--o{ APPLICATION_REQUIREMENTS : defines
  RENTAL_APPLICATIONS ||--o{ APPLICATION_STATUS_HISTORY : tracks
  APPLICATION_REQUIREMENTS ||--o{ VERIFICATION_RECORDS : verifies
  APPLICATION_REQUIREMENTS ||--o{ DOCUMENTS : authorizes
  DOCUMENTS ||--o{ DOCUMENT_REVIEWS : assessed
  PAYMENTS ||--o{ REFUNDS : offsets
  HOUSING_CASES ||--o{ CASE_COMMUNICATIONS : includes
  SCREENING_REQUESTS ||--o| LEAD_ATTRIBUTIONS : sourced
  NOTIFICATIONS ||--o{ NOTIFICATION_DELIVERIES : dispatches
  CUSTOMERS ||--o{ PRIVACY_REQUESTS : raises
  CUSTOMERS ||--o{ RETENTION_HOLDS : protected_by
```

Contact inquiries are independent. Audit targets and notification entity references are opaque polymorphic identifiers and never confer access. Rate buckets, provider receipts, business settings and idempotency are infrastructure records. See [RLS](../security/AUTHORIZATION-AND-RLS.md) for indirect owner predicates.

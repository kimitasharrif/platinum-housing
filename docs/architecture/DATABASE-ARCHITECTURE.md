# Database architecture

PostgreSQL schema and proposed extensions for Releases 1.0.0 and 1.1.0. Examples below are synthetic tuples, not production records or complete inserts. R2 document and provider tables require the security and approval gates in [privacy](../security/PRIVACY-AND-RETENTION.md).

The four original [R1 migrations](../../supabase/migrations/) cover the hosted M02–M06 baseline. The local M07–M09 migrations add private inventory, dated match verification, price and terms snapshots, payment reconciliation, explicit invitation binding, and a non-login portal projection role. Existing catalog prices stay in place until an authorized administrator changes them. The production catalog role remains separate from the customer projection role. [Migration status](../operations/DATABASE-MIGRATIONS.md)

## Column and access conventions

Tables use schema `app` unless prefixed with `ops.`. Supabase owns `auth.users` and `storage.objects`. Shorthand: `u=uuid`, `t=text`, `z=timestamptz`, `d=date`, `b=boolean`, `i2=smallint`, `i4=integer`, `i8=bigint`, `j=jsonb`. `id` expands to `id uuid PRIMARY KEY DEFAULT gen_random_uuid()`. All columns are NOT NULL and have no default unless specified. `?` marks nullable, `=value` marks a default, `now` means `DEFAULT now()`, `DBSEQ` is an atomic sequence-based reference assigned by the database, and `→ table` is a foreign key to its default `id` unless qualified. Ordinary foreign keys restrict parent deletion unless retention design explicitly approves another action. Auth bindings can be explicitly unbound through the approved account lifecycle. Use referenced composite keys where ownership must travel together.

`PK`, `UK`, and `IX` indicate primary key, unique constraint/index, and supporting index. Index uncovered foreign keys by their leading column(s), even where the dictionary does not repeat them. Normalize bounded text at the API; add database CHECKs for ranges, domain values, length, and state invariants. A generated amount is stored generated PostgreSQL bigint. USD amounts are capped at 100,000,000 cents per line/record as a proposed validation ceiling. IDs such as `U1` and `C1` stand for fixture UUIDs. `→ app.*` references use the current schema unless qualified.

The Access column is the per-table RLS/operation design in addition to [common deny-by-default policies](../security/AUTHORIZATION-AND-RLS.md). Browser roles receive zero raw table grants. Owner means the linked Auth UUID validated through the chain of foreign keys. Staff means live permission, AAL2 and applicable assignment/module scope. Each mutation or read grant goes to a reviewed operation and scoped role. Unlisted actions are denied. Retention codes link to the schedules in [privacy and retention](../security/PRIVACY-AND-RETENTION.md).

## Schema dictionary

### `profiles` · R1

Staff/customer account display metadata. **Sensitivity and retention** — Internal / CFG. **Access** — Self and staff directory projection; operator and self update allowlisted fields.

**Columns** — `user_id:u PK → auth.users; display_name:t; created_at:z now; updated_at:z now`.

**Constraints and indexes** — Nonblank display_name up to 120; PK covers Auth join.

**Example** — `user_id=U1, display_name=Demo Operator`.

### `roles` · R1

Seeded staff role catalog. **Sensitivity and retention** — Internal / CFG. **Access** — Admin directory read with users.manage; migration writes.

**Columns** — `code:t PK; label:t`.

**Constraints and indexes** — Stable unique code and nonblank label.

**Example** — `code=finance_officer, label=Finance reviewer`.

### `permissions` · R1

Code-defined permissions. **Sensitivity and retention** — Internal / CFG. **Access** — Admin directory read with users.manage; migration writes.

**Columns** — `code:t PK; description:t`.

**Constraints and indexes** — Dotted allowlisted code; PK index.

**Example** — `code=payments.verify, description=Verify manual payment`.

### `role_permissions` · R1

Grant permissions to staff role. **Sensitivity and retention** — Internal / CFG. **Access** — Admin directory read; migration writes.

**Columns** — `role_code:t → roles.code; permission_code:t → permissions.code`.

**Constraints and indexes** — Composite PK(role_code,permission_code); IX(permission_code); seed least privilege.

**Example** — `role_code=finance_officer, permission_code=payments.verify`.

### `user_roles` · R1

Live role membership. **Sensitivity and retention** — Internal / CFG. **Access** — Directory read and grants by users.manage AAL2 through controlled RPC; operator bootstrap.

**Columns** — `user_id:u → profiles.user_id; role_code:t → roles.code; granted_by:u? → profiles.user_id; granted_at:z now`.

**Constraints and indexes** — Composite PK(user_id,role_code); IX(role_code,user_id); grant no self-escalation, bootstrap with audited actor kind.

**Example** — `user_id=U1, role_code=finance_officer, granted_by=U2`.

### `customers` · R1

Case owner and contact record. **Sensitivity and retention** — Personal / ID. **Access** — Own projection; intake create provisional; staff customers.manage scoped read and update; explicit invite binds.

**Columns** — `id; auth_user_id:u? → auth.users; first_name:t; last_name:t; email:t?; phone:t?; preference:t; status:t =provisional; created_at:z now; updated_at:z now`.

**Constraints and indexes** — UK(auth_user_id); IX(lower(email)) nonunique for staff reconciliation; IX(phone); bounded names; normalized contact; preference email|phone|sms and destination present; status provisional|active|inactive.

**Example** — `id=C1, first_name=Demo, last_name=Renter, email=demo@example.test, preference=email`.

### `customer_invitations` · R1

Durable invitation intent and one-time claim. **Sensitivity and retention** — Personal / ID. **Access** — The local operator prepares the binding after email verification. The customer claims through an authenticated RPC for the expected verified identity. Staff-initiated delivery remains prospective.

**Columns** — `id; customer_id:u → customers; expected_user_id:u → auth.users; destination:t; expires_at:z now+1d; claimed_at:z?; revoked_at:z?; created_at:z now`.

**Constraints and indexes** — UK partial(customer_id) when unclaimed and unrevoked; IX(expected_user_id); expected UUID and confirmed normalized email verified at claim; one customer per Auth UUID enforced by the existing customer uniqueness constraint.

**Example** — `id=J1, customer_id=C1, expected_user_id=U3, destination=demo@example.test, expires_at=2026-12-15T00:00Z`.

### `screening_requests` · R1

Immutable original screening answers plus operational state. **Sensitivity and retention** — Personal / CASE. **Access** — Submit via validated worker; owner status projection; authorized intake/reviewer scope and controlled state updates.

**Columns** — `id; reference:t DBSEQ; customer_id:u → customers; prior_evictions:b; verifiable_income:b; budget_cents:i8; bedrooms:i2; city_or_area:t; state:t?; housing_type:t?; move_timeframe:t; desired_move_on:d?; funds_status:t; notes:t?; status:t =submitted; assigned_to:u? → profiles.user_id; version:i4 =1; submitted_at:z now`.

**Constraints and indexes** — UK(reference); IX(customer_id,submitted_at); IX(status,submitted_at,id); IX(assigned_to,status); positive bounded cents; bedrooms 0–20; state allowlist; funds yes|no|partial; controlled states and length.

**Example** — `id=S1, reference=PHS-SCR-2026-42, customer_id=C1, prior_evictions=false, verifiable_income=true, budget_cents=150000, bedrooms=1, city_or_area=Sample City, move_timeframe=30_days, funds_status=partial, status=reviewed`.

### `screening_reviews` · R1

Append-only review and clarification record. **Sensitivity and retention** — Personal / CASE. **Access** — Scoped screening.review read and append; customer receives separate status only.

**Columns** — `id; screening_id:u → screening_requests; reviewer_id:u → profiles.user_id; outcome:t; internal_note:t?; follow_up_at:z?; created_at:z now`.

**Constraints and indexes** — IX(screening_id,created_at); IX(reviewer_id); outcome case_ready|needs_clarification|close; bounded note.

**Example** — `screening_id=S1, reviewer_id=U1, outcome=case_ready`.

### `housing_cases` · R1

Track a customer engagement opened from one review. **Sensitivity and retention** — Personal / CASE. **Access** — Own projection; staff cases.manage via admin or active assignment; controlled create/assign/change.

**Columns** — `id; screening_id:u → screening_requests; assigned_to:u → profiles.user_id; status:t =open; next_step:t?; version:i4 =1; created_at:z now; updated_at:z now`.

**Constraints and indexes** — UK(screening_id); IX(assigned_to,status,updated_at); approved status and next-step text; customer inferred through screening.

**Example** — `id=K1, screening_id=S1, assigned_to=U1, status=open`.

### `case_notes` · R1

Internal case notes. **Sensitivity and retention** — Personal / CASE. **Access** — Scoped cases.manage read/append only, corrections as new notes.

**Columns** — `id; case_id:u → housing_cases; author_id:u → profiles.user_id; body:t; created_at:z now`.

**Constraints and indexes** — IX(case_id,created_at); bounded nonblank note; no customer read.

**Example** — `case_id=K1, author_id=U1, body=Example follow-up scheduled`.

### `case_status_history` · R1

Immutable lifecycle history. **Sensitivity and retention** — Internal / CASE. **Access** — Scoped staff read, case transition inserts; customer status uses case projection.

**Columns** — `id; case_id:u → housing_cases; from_state:t?; to_state:t; actor_id:u → profiles.user_id; reason:t; version:i4; created_at:z now`.

**Constraints and indexes** — UK(case_id,version); IX(case_id,created_at); known states; from only null for create; nonblank reason.

**Example** — `case_id=K1, from_state=null, to_state=open, actor_id=U1, reason=Opened after review, version=1`.

### `landlords` · R1

Verified contact directory. **Sensitivity and retention** — Personal / CASE. **Access** — Inventory staff query/maintain, customer projection through match only.

**Columns** — `id; display_name:t; contact_name:t?; email:t?; phone:t?; state:t =active; created_at:z now; updated_at:z now`.

**Constraints and indexes** — IX(lower(display_name)); normalized optional contact; state active|inactive.

**Example** — `id=L1, display_name=Sample Landlord, email=listing@example.test`.

### `properties` · R1

Identified rental candidate and verification. **Sensitivity and retention** — Internal / CASE. **Access** — Inventory staff query/maintain; restricted property fields only through eligible match projection.

**Columns** — `id; landlord_id:u → landlords; label:t; housing_type:t; address_line:t; city:t; region:t; postal_code:t; bedrooms:i2; rent_cents:i8; deposit_cents:i8?; available_on:d?; requirements_summary:t?; source_url:t?; verified_at:z?; verified_by:u? → profiles.user_id; state:t =candidate; created_at:z now; updated_at:z now`.

**Constraints and indexes** — IX(landlord_id); IX(region,city,state,bedrooms); nonnegative amounts; positive rent; state candidate|verified|unavailable; verified time and actor paired.

**Example** — `id=P1, landlord_id=L1, label=Demo Unit, housing_type=apartment, address_line=10 Example Way, city=Sample City, region=DC, postal_code=20001, bedrooms=1, rent_cents=135000, state=verified, verified_at=2026-12-07T16:00Z, verified_by=U1`.

### `housing_matches` · R1

Trace a potential opportunity to its case. **Sensitivity and retention** — Internal / CASE. **Access** — Scoped matches.manage; linked owner reads presented projection; validated status changes.

**Columns** — `id; case_id:u → housing_cases; property_id:u → properties; state:t =proposed; rationale:t?; verified_at:z?; presented_at:z?; created_by:u → profiles.user_id; created_at:z now`.

**Constraints and indexes** — UK(case_id,property_id); UK(id,case_id) for composite billing FK; IX(property_id,state); IX(case_id,state); state proposed|verified|presented|withdrawn; required verification time for verified/presented.

**Example** — `id=M1, case_id=K1, property_id=P1, state=presented, verified_at=2026-12-07T16:30Z, presented_at=2026-12-07T17:00Z, created_by=U1`.

### `service_catalog` · R1

Active public pricing and staff controls. **Sensitivity and retention** — Public / CFG. **Access** — Anonymous active projection, staff catalog.manage write and audit.

**Columns** — `id; code:t; label:t; kind:t; unit_cents:i8; currency:t =USD; active:b =true; updated_at:z now`.

**Constraints and indexes** — UK(code); IX(active,kind); kind base|addon; USD and positive bounded amount; deactivate rather than delete referenced services.

**Example** — `id=T1, code=STUDIO_1BR, label=Studio / One-bedroom, kind=base, unit_cents=22500`.

### `quotes` · R1

Versioned service offer bound to a verified match. **Sensitivity and retention** — Personal / FIN. **Access** — Own published projection and acceptance RPC; finance/staff with quotes.manage draft and publish.

**Columns** — `id; case_id:u → housing_cases; match_id:u; status:t =draft; terms_version:t?; currency:t =USD; total_cents:i8 =0; version:i4 =1; expires_at:z?; published_at:z?; accepted_at:z?; accepted_by:u? → profiles.user_id; created_by:u → profiles.user_id; created_at:z now`.

**Constraints and indexes** — FK(match_id,case_id) → housing_matches(id,case_id); IX(case_id,status,created_at); partial UK(case_id) where status=published; draft|published|accepted|declined|expired|superseded; require snapshot fields at publish and actor at accept.

**Example** — `id=Q1, case_id=K1, match_id=M1, created_by=U1, status=accepted, terms_version=terms-1, total_cents=22500, published_at=2026-12-07T17:30Z, accepted_at=2026-12-08T11:00Z, accepted_by=U3, expires_at=2026-12-14T17:30Z`.

### `quote_items` · R1

Independent quote price snapshots. **Sensitivity and retention** — Personal / FIN. **Access** — Own through authorized quote; scoped draft edits only.

**Columns** — `id; quote_id:u → quotes; service_id:u → service_catalog; service_code:t; label:t; kind:t; quantity:i2 =1; unit_cents:i8; line_cents:i8 GENERATED quantity*unit_cents`.

**Constraints and indexes** — UK(quote_id,service_code); partial UK(quote_id) for kind=base; one base required at publish; quantity=1 for approved catalog; bounded cents; immutable after publish.

**Example** — `quote_id=Q1, service_id=T1, service_code=STUDIO_1BR, label=Studio / One-bedroom, kind=base, unit_cents=22500`.

### `invoices` · R1

Payable issued service snapshot. **Sensitivity and retention** — Personal / FIN. **Access** — Own issued projection; billing RPC issues in acceptance transaction and reconciles.

**Columns** — `id; quote_id:u → quotes; invoice_number:t DBSEQ; currency:t =USD; total_cents:i8; verified_cents:i8 =0; status:t =unpaid; issued_at:z now; settled_at:z?`.

**Constraints and indexes** — UK(quote_id); UK(invoice_number); IX(status,issued_at); integer positive total; 0≤verified≤total; status unpaid|part_paid|paid|void; state and settled timestamp enforced by ledger RPC.

**Example** — `id=I1, quote_id=Q1, invoice_number=PHS-INV-2026-9, total_cents=22500, verified_cents=22500, status=paid, issued_at=2026-12-08T11:00Z, settled_at=2026-12-08T13:00Z`.

### `invoice_items` · R1

Issued price lines copied from accepted quote. **Sensitivity and retention** — Personal / FIN. **Access** — Own invoice projection; issued only in acceptance transaction then immutable.

**Columns** — `id; invoice_id:u → invoices; service_code:t; label:t; kind:t; quantity:i2; unit_cents:i8; line_cents:i8 GENERATED quantity*unit_cents`.

**Constraints and indexes** — UK(invoice_id,service_code); approved service kind and positive bounded quantities and amounts.

**Example** — `invoice_id=I1, service_code=STUDIO_1BR, label=Studio / One-bedroom, kind=base, quantity=1, unit_cents=22500`.

### `payments` · R1

Single-invoice ledger evidence and verification. **Sensitivity and retention** — Personal / FIN. **Access** — Finance payments.record or payments.verify; own portal sees redacted status; worker in R2 handles approved provider.

**Columns** — `id; invoice_id:u → invoices; method:t; source:t; evidence_ref:t; amount_cents:i8; currency:t =USD; status:t =pending; received_at:z; recorder_id:u? → profiles.user_id; verifier_id:u? → profiles.user_id; verified_at:z?; created_at:z now`.

**Constraints and indexes** — UK(source,evidence_ref); IX(invoice_id,status); positive amounts; status pending|verified|rejected|reversed; require recorder for manual and distinct verifier for verified manual; approved provider source reserved for R2.

**Example** — `id=Y1, invoice_id=I1, method=manual_transfer, source=manual, evidence_ref=demo-receipt-9, amount_cents=22500, received_at=2026-12-08T12:00Z, recorder_id=U1, verifier_id=U2, verified_at=2026-12-08T13:00Z, status=verified`.

### `notifications` · R1

Safe in-app operational and customer updates. **Sensitivity and retention** — Personal / OPS. **Access** — Own receipt projection/read acknowledgement; scoped worker or domain transaction inserts.

**Columns** — `id; recipient_id:u → profiles.user_id; kind:t; entity_id:u?; created_at:z now; read_at:z?`.

**Constraints and indexes** — IX(recipient_id,read_at,created_at,id); safe template types; opaque entity reference is not an authorization grant.

**Example** — `recipient_id=U1, kind=screening_received, entity_id=S1`.

### `contact_inquiries` · R1

General public inquiry separate from screening. **Sensitivity and retention** — Personal / ID. **Access** — Guarded public ingress; staff contact.manage read and close; no public reads.

**Columns** — `id; name:t; email:t; topic:t; message:t; state:t =new; created_at:z now; closed_at:z?`.

**Constraints and indexes** — IX(state,created_at); normalized email; bounded plain text; state new|closed; ask for no identity/financial details.

**Example** — `id=H1, name=Demo Renter, email=demo@example.test, topic=services, message=Can you describe the process?`.

### `consent_records` · R1

Versioned privacy acknowledgement or authorization evidence. **Sensitivity and retention** — Personal / CONS. **Access** — Scoped consent reading; ingress or authorized customer operation append only.

**Columns** — `id; customer_id:u → customers; screening_id:u? → screening_requests; kind:t; policy_version:t; actor_id:u? → profiles.user_id; recorded_at:z now`.

**Constraints and indexes** — IX(customer_id,kind,recorded_at); partial UK(screening_id,kind,policy_version); closed kind; screening ownership match enforced in transaction; privacy acknowledgement distinct from application authorization.

**Example** — `customer_id=C1, screening_id=S1, kind=privacy_acknowledgement, policy_version=notice-1`.

R2 adds nullable `application_id:u → rental_applications` after creating applications. An `application_authorization` record requires that application ID and the linked customer's verified actor. Add a partial unique index on `(application_id, kind, policy_version)`. The eligibility transaction verifies that the application invoice belongs to the same customer and checks the currently approved authorization version.

### `business_settings` · R1

Versioned non-secret business knobs. **Sensitivity and retention** — Internal / CFG. **Access** — Settings managers see/edit allowlisted typed values; public reads dedicated projection only.

**Columns** — `code:t PK; value:j; version:i4 =1; edited_by:u? → profiles.user_id; updated_at:z now`.

**Constraints and indexes** — Validate known key and shape; no arbitrary secrets; optimistic version; seeding may have null actor.

**Example** — `code=quote_valid_days, value=7`.

### `ops.audit_logs` · R1

Append-only sanitized security and business actions. **Sensitivity and retention** — Internal / AUD. **Access** — Audit staff scoped read with AAL2; executor append; dedicated retention writer only.

**Columns** — `id; actor_id:u?; actor_kind:t; action:t; entity_type:t; entity_id:u?; correlation_id:u; outcome:t; details:j ={}; created_at:z now`.

**Constraints and indexes** — IX(created_at,id); IX(entity_type,entity_id,created_at); actor ID opaque to support retention; allowlisted details only; reject authenticated update/delete.

**Example** — `actor_id=U1, actor_kind=staff, action=case.open, entity_type=housing_case, entity_id=K1, correlation_id=R1, outcome=success`.

### `ops.idempotency_keys` · R1

Retry and conflict ledger for ingress and writes. **Sensitivity and retention** — Internal / OPS. **Access** — Operation executor read/insert, retention executor deletes.

**Columns** — `scope:t; key_hash:t; request_digest:t; outcome_ref:u?; expires_at:z; created_at:z now`.

**Constraints and indexes** — PK(scope,key_hash); IX(expires_at); HMAC for personal payload digest; sensitive inputs absent; per actor/function scope; public scope is current browser key plus operation.

**Example** — `scope=screening.submit, key_hash=fixture-hmac-a, request_digest=fixture-hmac-b, outcome_ref=S1, expires_at=2026-12-10T00:00Z`.

### `ops.rate_buckets` · R1

Atomic counters for ingress and privileged quotas. **Sensitivity and retention** — Internal / OPS. **Access** — Ingress/operation worker increments; cleanup executor deletes.

**Columns** — `scope:t; subject_hash:t; window_start:z; hits:i4 =0; expires_at:z`.

**Constraints and indexes** — PK(scope,subject_hash,window_start); IX(expires_at); hits ≥0; server-side HMAC excludes raw IP/email.

**Example** — `scope=screening.submit, subject_hash=fixture-hmac-c, window_start=2026-12-09T00:00Z, hits=1, expires_at=2026-12-10T00:00Z`.

### `lead_attributions` · R2

Optional owner-approved referral capture. **Sensitivity and retention** — Personal / CASE. **Access** — Owner-linked reporting projection or operational report role; captured with screening.

**Columns** — `screening_id:u PK → screening_requests; source:t; created_at:z now`.

**Constraints and indexes** — IX(source,created_at); closed taxonomy direct|social|search|referral|other; no tracking identifiers.

**Example** — `screening_id=S1, source=referral`.

### `case_communications` · R2

Durable operational interaction history. **Sensitivity and retention** — Personal / CASE. **Access** — Scoped communications.manage record/read; customer receives separately approved excerpts.

**Columns** — `id; case_id:u → housing_cases; direction:t; channel:t; summary:t; actor_id:u → profiles.user_id; happened_at:z`.

**Constraints and indexes** — IX(case_id,happened_at,id); bounded sanitized summary; channel phone|email|portal; direction inbound|outbound.

**Example** — `case_id=K1, direction=outbound, channel=phone, summary=Confirmed preferred city, actor_id=U1, happened_at=2026-12-08T12:00Z`.

### `refunds` · R2

Verified refund ledger tied to individual payment. **Sensitivity and retention** — Personal / FIN. **Access** — Finance refunds.manage or signed provider worker; own portal aggregate only.

**Columns** — `id; payment_id:u → payments; source:t; reference:t; amount_cents:i8; currency:t =USD; status:t =pending; processed_at:z?; created_at:z now`.

**Constraints and indexes** — UK(source,reference); IX(payment_id,status); positive cents and cumulative verified refunds ≤ verified payment inside locked transaction; pending|verified|failed.

**Example** — `payment_id=Y1, source=demo, reference=refund-demo-1, amount_cents=7500`.

### `rental_applications` · R2

Approved post-payment application anchored to issued invoice. **Sensitivity and retention** — Personal / APP. **Access** — Own eligible application and assigned app staff; gated state transitions and outcome audit.

**Columns** — `id; invoice_id:u → invoices; status:t =awaiting_information; version:i4 =1; unlocked_at:z now; submitted_at:z?; decision_at:z?; landlord_decision:t?; decision_source_ref:t?; updated_at:z now`.

**Constraints and indexes** — UK(invoice_id); IX(status,updated_at); state per application workflow; decision only with allowed outcome, time and verified source; case/owner/property derived through invoice.

**Example** — `id=A1, invoice_id=I1, status=awaiting_information`.

The first migration stores the application reviewer, immutable landlord outcome evidence with the landlord ID, and a per-invoice unique row. The minimum `applicant_details` record contains legal name and phone. The read API obtains verified email from Auth without copying it to the application row. Birth date and residential address remain deferred pending approval. The separate `application_acknowledgements` table stores the version, customer actor and timestamp of the presented policy. `ops.application_policies` stores versioned application acknowledgement text and a separately controlled verified-landlord workflow toggle. No policy is seeded.

### `applicant_details` · R2

Restricted minimum application profile. **Sensitivity and retention** — Restricted / APP. **Access** — Own edits after eligibility and permission; restricted staff application.details with assignment; audited reads.

**Columns** — `application_id:u PK → rental_applications; legal_name:t; birth_date:d; address_line:t; city:t; state:t; postal_code:t; updated_at:z now`.

**Constraints and indexes** — Bounded required fields when saved; plausible birth date checked at RPC; US address validations as approved; no SSN or financial fields.

**Example** — `application_id=A1, legal_name=Sample Applicant, birth_date=1990-01-01, address_line=20 Example Way, city=Sample City, state=DC, postal_code=20001`.

### `application_requirements` · R2

Configured per-application completion requirements. **Sensitivity and retention** — Personal / APP. **Access** — Own list and appr. application staff updates via controlled actions.

**Columns** — `id; application_id:u → rental_applications; code:t; required:b =true; state:t =pending; completed_at:z?`.

**Constraints and indexes** — UK(application_id,code); IX(application_id,state); closed codes including identity, income, approved_document; pending|complete|waived; reason for waiver in history/audit.

**Example** — `id=G1, application_id=A1, code=identity, state=pending`.

### `verification_records` · R2

Provider outcome and non-secret link reference. **Sensitivity and retention** — Restricted / APP. **Access** — Own status projection; verification staff with assignment; authenticated worker updates.

**Columns** — `id; requirement_id:u → application_requirements; provider:t; external_reference:t; status:t =pending; verified_at:z?; expires_at:z?; created_at:z now`.

**Constraints and indexes** — UK(provider,external_reference); IX(requirement_id,created_at); pending|verified|failed|expired; never persist provider link token.

**Example** — `requirement_id=G1, provider=fixture-provider, external_reference=demo-check-1, status=pending`.

The initial verification lane records a verified landlord's outcome, staff reviewer, timestamp and non-secret reference under an approved policy. The customer receives the result and date. External provider adapters, document capture and additional approval-dependent fields remain separate work.

### `application_status_history` · R2

Append-only lifecycle events and audited reasons. **Sensitivity and retention** — Internal / APP. **Access** — Assigned staff read; own only safe event projection; transitions append.

**Columns** — `id; application_id:u → rental_applications; from_state:t?; to_state:t; actor_id:u? → profiles.user_id; reason_code:t; version:i4; created_at:z now`.

**Constraints and indexes** — UK(application_id,version); IX(application_id,created_at); known state and reason codes.

**Example** — `application_id=A1, from_state=null, to_state=awaiting_information, reason_code=payment_verified, version=1`.

### `documents` · R2

Approved short-lived private object metadata. **Sensitivity and retention** — Restricted / DOC. **Access** — Own status and scoped authorized upload; permitted reviewer download only after scan; deletion worker.

**Columns** — `id; requirement_id:u → application_requirements; object_key:t; mime:t; bytes:i8; state:t =pending_upload; upload_expires_at:z; checksum:t?; expires_at:z; created_at:z now; deleted_at:z?`.

**Constraints and indexes** — UK(object_key); IX(requirement_id,state); IX(expires_at) pending deletion; enforce reviewed MIME/cap/state, upload expiry before retention expiry, and checksum for inspected files; opaque path without names.

**Example** — `id=D1, requirement_id=G1, object_key=q/fixture-object-1, mime=application/pdf, bytes=1200, upload_expires_at=2026-12-09T10:05Z, expires_at=2026-12-20T00:00Z`.

### `document_reviews` · R2

Staff review outcome without material copies. **Sensitivity and retention** — Restricted / DOC. **Access** — Assigned documents.review read and append after scan.

**Columns** — `id; document_id:u → documents; reviewer_id:u → profiles.user_id; outcome:t; reason_code:t; created_at:z now`.

**Constraints and indexes** — IX(document_id,created_at); outcome accepted|replace|rejected; closed sanitized reason code.

**Example** — `document_id=D1, reviewer_id=U1, outcome=accepted, reason_code=meets_request`.

### `ops.provider_events` · R2

Signed provider event receipts for replay-safe processing. **Sensitivity and retention** — Internal / OPS. **Access** — Provider-specific executor insert/read; audit team correlation; expiry job.

**Columns** — `provider:t; event_id:t; event_type:t; state:t; received_at:z now; processed_at:z?; entity_id:u?`.

**Constraints and indexes** — PK(provider,event_id); IX(state,received_at); closed event states; payload absent, keep replay horizon consistent with provider.

**Example** — `provider=fixture-provider, event_id=evt_demo1, event_type=verification.completed, state=processed`.

### `ops.notification_deliveries` · R2

Retryable email outbox and delivery receipt. **Sensitivity and retention** — Personal / OPS. **Access** — Notification worker claims/updates and authorized communication staff sees result.

**Columns** — `id; notification_id:u → notifications; template_code:t; status:t =pending; attempt_count:i2 =0; next_attempt_at:z now; external_reference:t?; sent_at:z?`.

**Constraints and indexes** — UK(notification_id,template_code); IX(status,next_attempt_at); nonnegative bounded attempts; no content, token, or raw delivery payload.

**Example** — `notification_id=N1, template_code=case_update, status=pending`.

### `privacy_requests` · R2

Controlled access, correction and deletion work queue. **Sensitivity and retention** — Restricted / AUD. **Access** — Own status projection, privacy staff with approved scope process and audit.

**Columns** — `id; customer_id:u → customers; kind:t; state:t =received; requested_at:z now; closed_at:z?; resolved_by:u? → profiles.user_id`.

**Constraints and indexes** — IX(customer_id,requested_at); IX(state,requested_at); kind access|correct|delete; verified request before resolution; no evidence attachment.

**Example** — `customer_id=C1, kind=access, state=received`.

### `ops.retention_holds` · R2

Authorized hold for restricted retention processing. **Sensitivity and retention** — Restricted / AUD. **Access** — Privacy supervisor role creates/releases; retention executor checks; audit read.

**Columns** — `id; customer_id:u → customers; reason_code:t; approved_by:u → profiles.user_id; created_at:z now; released_at:z?`.

**Constraints and indexes** — Partial UK(customer_id) for unreleased entry; IX(customer_id,created_at); controlled reason code; protect hold decisions from ordinary updates.

**Example** — `customer_id=C1, reason_code=approved_dispute, approved_by=U2`.

## Dependency order

| Batch | Release / milestone | Ordered contents and verification |
| --- | --- | --- |
| B01 | R1 M02 | Private schemas, default privilege revokes, executor roles, audit/idempotency/rate utilities, references, identity and permission catalog. Assert exposed grants. |
| B02 | R1 M02 | Customers, invitations, screening, consent, reviews, cases, case notes/history, active catalog, notifications and settings. Apply RLS, indexes and five price seeds in the same checked series. |
| B03 | R1 M03–M06 | Bootstrap/role and Auth binding functions, public ingress and contact records, review, case and projection RPCs. Test retries and ownership at each boundary. |
| B04 | R1 M07 | Landlords, properties and matches, with scoped lookups and verified opportunity gates. |
| B05 | R1 M08–M09 | Quotes, items, invoices, items, payments, ledger and portal projections. Backward-compatible additions for upcoming R2. |
| B06 | R2 | Applications and requirements, restricted details, provider outcomes, histories, communications, lead capture, refunds, provider receipts, delivery outbox, privacy workflows and approved Storage. Add report projections. |

## Transaction boundaries

- **Intake** — Authenticate guard and validate outside DB. Inside one transaction, lock/reserve idempotency record, allocate database sequence reference, insert a provisional customer and screening plus acknowledgement and staff notice. Any retry with a matching digest returns the existing receipt. Upstream CAPTCHA is not part of the transaction.
- **Review and case** — Lock screening, check role, expected version and eligible review, insert case and status history, append audit and update request. Use unique screening FK as the race backstop. Assignment updates and transitions use the same locked-row/version pattern.
- **Match and quote publication** — Lock case, relevant match and property, validate freshness, build the snapshot from active price records and seal the published version. Staff deactivate superseded offers before issuing replacements. Constraint and transaction verify one base fee, all line totals and an active terms version.
- **Acceptance** — Lock case, match and quote in agreed order; confirm match eligibility, customer claim, status, expiry and terms version; insert acceptance evidence, one invoice, immutable copied lines and audit. A unique quote-to-invoice constraint prevents duplicates.
- **Payment and application** — Lock case and invoice (then affected payment/event rows) in documented order. Apply verified ledger event once, recompute net total from verified rows, reject or quarantine discrepancies/overpayment, update projections and write audit. Gate entry and each later write must re-check eligibility in the same transaction. R2 adds application row/histories and outbox atomically; after reversal below threshold suspend new steps and reconcile prior submissions.
- **External effects** — A database transaction cannot include an Auth, email, Storage or payment-provider write atomically. Persist an intent first, use provider idempotency where available, record outcome separately and reconcile pending or ambiguous state. Queue email after commit. Track Storage deletes so a retry eventually removes the object and advances metadata.

Keep SQL money arithmetic in bounded bigint or numeric intermediates. JSON APIs use safe bounded integer cents. Reports aggregate from historic lines and verified ledger/refunds, using decimal conversion only for display. Review plans with representative synthetic fixture sizes and explicit pagination sorts.

## Deliberately consolidated designs

Customer access derives from explicit Auth binding, cases derive ownership from screening, and applications derive case/match from invoice. Current case owner plus append-only audit replaces a separate assignment table. Property requirements and contact summary stay with the owning row until repeatable records are approved. A payment applies to one invoice, so allocations are postponed. Application requirements cover document requests, while records exist for individual approved objects and reviews. Versioned code templates and one delivery outbox replace duplicate activity and template tables. Case tasks, multi-party memberships, separate property contacts, and public inventory need a future decision. See [relationships](ENTITY-RELATIONSHIPS.md) and [ADR log](ARCHITECTURE-DECISIONS.md).

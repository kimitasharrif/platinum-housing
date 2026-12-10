begin;

create schema app;
create schema ops;
create extension if not exists pgcrypto with schema extensions;

create role phs_authz nologin nobypassrls;
create role phs_staff nologin nobypassrls;
create role phs_ingress nologin nobypassrls;
create role phs_catalog nologin nobypassrls;
grant phs_authz, phs_staff, phs_ingress, phs_catalog to postgres;
revoke all on schema app, ops from public, anon, authenticated, service_role;
grant usage on schema app, ops to phs_authz, phs_staff, phs_ingress, phs_catalog;

-- PostgREST sets these request claims after validating the JWT. Read them without
-- granting application executors access to the managed Auth schema.
create function ops.actor_id() returns uuid language sql stable set search_path = '' as $$
  select (nullif(current_setting('request.jwt.claims', true),'')::jsonb->>'sub')::uuid
$$;
create function ops.actor_aal() returns text language sql stable set search_path = '' as $$
  select nullif(current_setting('request.jwt.claims', true),'')::jsonb->>'aal'
$$;
revoke all on function ops.actor_id(), ops.actor_aal() from public;
grant execute on function ops.actor_id(), ops.actor_aal() to phs_authz, phs_staff;

create sequence ops.screening_reference_seq as bigint;
create sequence ops.case_reference_seq as bigint;
grant usage on sequence ops.screening_reference_seq to phs_ingress;
grant usage on sequence ops.case_reference_seq to phs_staff;

create table app.profiles (
  user_id uuid primary key references auth.users(id),
  display_name text not null check (char_length(btrim(display_name)) between 1 and 120),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table app.roles (
  code text primary key check (code ~ '^[a-z_]{2,40}$'),
  label text not null check (char_length(btrim(label)) between 1 and 100)
);
create table app.permissions (
  code text primary key check (code ~ '^[a-z_]+\.[a-z_]+$'),
  description text not null check (char_length(btrim(description)) between 1 and 200)
);
create table app.role_permissions (
  role_code text references app.roles(code),
  permission_code text references app.permissions(code),
  primary key (role_code, permission_code)
);
create table app.user_roles (
  user_id uuid references app.profiles(user_id),
  role_code text references app.roles(code),
  granted_by uuid references app.profiles(user_id),
  granted_at timestamptz not null default now(),
  primary key (user_id, role_code)
);

create table app.customers (
  id uuid primary key default gen_random_uuid(),
  auth_user_id uuid unique references auth.users(id),
  first_name text not null check (char_length(btrim(first_name)) between 1 and 80),
  last_name text not null check (char_length(btrim(last_name)) between 1 and 80),
  email text check (char_length(email) <= 254 and email = lower(btrim(email)) and email ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'),
  phone text check (phone ~ '^\+[1-9][0-9]{9,14}$'),
  preference text not null check (preference in ('email', 'phone', 'sms')),
  status text not null default 'provisional' check (status in ('provisional', 'active', 'inactive')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((preference = 'email' and email is not null) or (preference <> 'email' and phone is not null))
);
create table app.screening_requests (
  id uuid primary key default gen_random_uuid(),
  reference text not null unique default ('PHS-SCR-' || extract(year from timezone('UTC', now()))::text || '-' || nextval('ops.screening_reference_seq')::text),
  customer_id uuid not null references app.customers(id),
  prior_evictions boolean not null,
  verifiable_income boolean not null,
  budget_cents bigint not null check (budget_cents between 1 and 100000000),
  bedrooms smallint not null check (bedrooms between 0 and 20),
  city_or_area text not null check (char_length(btrim(city_or_area)) between 1 and 100),
  state text check (state in ('AL','AK','AZ','AR','CA','CO','CT','DE','DC','FL','GA','HI','ID','IL','IN','IA','KS','KY','LA','ME','MD','MA','MI','MN','MS','MO','MT','NE','NV','NH','NJ','NM','NY','NC','ND','OH','OK','OR','PA','RI','SC','SD','TN','TX','UT','VT','VA','WA','WV','WI','WY')),
  housing_type text check (housing_type in ('studio', 'larger', 'house', 'other')),
  move_timeframe text not null check (move_timeframe in ('asap', '30_days', '60_days', '90_plus', 'flexible')),
  desired_move_on date,
  funds_status text not null check (funds_status in ('yes', 'no', 'partial')),
  notes text check (char_length(notes) <= 800),
  status text not null default 'submitted' check (status in ('submitted','in_review','needs_clarification','reviewed','closed','withdrawn')),
  assigned_to uuid references app.profiles(user_id),
  version integer not null default 1 check (version > 0),
  submitted_at timestamptz not null default now(),
  unique (id, customer_id)
);
create table app.screening_reviews (
  id uuid primary key default gen_random_uuid(),
  screening_id uuid not null references app.screening_requests(id),
  reviewer_id uuid not null references app.profiles(user_id),
  outcome text not null check (outcome in ('case_ready','needs_clarification','close','note')),
  internal_note text check (char_length(internal_note) <= 1500),
  follow_up_at timestamptz,
  created_at timestamptz not null default now(),
  check (outcome <> 'note' or nullif(btrim(internal_note), '') is not null)
);
create table app.housing_cases (
  id uuid primary key default gen_random_uuid(),
  reference text not null unique default ('PHS-CAS-' || extract(year from timezone('UTC', now()))::text || '-' || nextval('ops.case_reference_seq')::text),
  screening_id uuid not null unique references app.screening_requests(id),
  assigned_to uuid not null references app.profiles(user_id),
  status text not null default 'open' check (status in ('open','searching','matched','assisting','completed','closed')),
  next_step text check (char_length(next_step) <= 400),
  version integer not null default 1 check (version > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table app.case_notes (
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references app.housing_cases(id),
  author_id uuid not null references app.profiles(user_id),
  body text not null check (char_length(btrim(body)) between 1 and 1500),
  created_at timestamptz not null default now()
);
create table app.customer_notes (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references app.customers(id),
  author_id uuid not null references app.profiles(user_id),
  body text not null check (char_length(btrim(body)) between 1 and 1500),
  created_at timestamptz not null default now()
);
create table app.case_status_history (
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references app.housing_cases(id),
  from_state text check (from_state in ('open','searching','matched','assisting','completed','closed')),
  to_state text not null check (to_state in ('open','searching','matched','assisting','completed','closed')),
  actor_id uuid not null references app.profiles(user_id),
  reason text not null check (char_length(btrim(reason)) between 1 and 300),
  version integer not null check (version > 0),
  created_at timestamptz not null default now(),
  unique (case_id, version),
  check ((from_state is null) = (version = 1)),
  check (from_state is distinct from to_state)
);
create table app.service_catalog (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[A-Z0-9_]{2,60}$'),
  label text not null check (char_length(btrim(label)) between 1 and 120),
  kind text not null check (kind in ('base','addon')),
  unit_cents bigint not null check (unit_cents between 1 and 100000000),
  currency text not null default 'USD' check (currency = 'USD'),
  active boolean not null default true,
  updated_at timestamptz not null default now()
);
create table app.notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references app.profiles(user_id),
  kind text not null check (kind in ('screening_received', 'screening_assigned')),
  entity_id uuid,
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create table app.consent_records (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references app.customers(id),
  screening_id uuid,
  kind text not null check (kind = 'privacy_acknowledgement'),
  policy_version text not null check (policy_version ~ '^[A-Za-z0-9._-]{1,64}$'),
  actor_id uuid references app.profiles(user_id),
  recorded_at timestamptz not null default now(),
  foreign key (screening_id, customer_id) references app.screening_requests(id, customer_id)
);
create table app.business_settings (
  code text primary key,
  value jsonb not null,
  version integer not null default 1 check (version > 0),
  edited_by uuid references app.profiles(user_id),
  updated_at timestamptz not null default now(),
  check (case when jsonb_typeof(value) = 'number' and value::text ~ '^[0-9]{1,2}$'
    then (code = 'quote_valid_days' and (value::text)::integer between 1 and 30)
      or (code = 'screening_follow_up_days' and (value::text)::integer between 1 and 14)
    else false end)
);
create table ops.audit_logs (
  id uuid primary key default gen_random_uuid(),
  actor_id uuid,
  actor_kind text not null check (actor_kind in ('staff','intake','operator')),
  action text not null check (action ~ '^[a-z_]+\.[a-z_]+$'),
  entity_type text not null check (entity_type in ('screening','customer','case','settings','catalog','staff')),
  entity_id uuid,
  correlation_id uuid not null,
  outcome text not null check (outcome in ('success','denied')),
  details jsonb not null default '{}'::jsonb check (jsonb_typeof(details) = 'object'),
  created_at timestamptz not null default now()
);
create table ops.idempotency_keys (
  scope text not null,
  key_hash text not null check (char_length(key_hash) between 32 and 128),
  request_digest text not null check (request_digest ~ '^[0-9a-f]{64}$'),
  outcome_ref uuid,
  response jsonb check (response is null or jsonb_typeof(response) = 'object'),
  expires_at timestamptz not null,
  created_at timestamptz not null default now(),
  primary key (scope, key_hash)
);
create table ops.rate_buckets (
  scope text not null,
  subject_hash text not null check (subject_hash ~ '^[0-9a-f]{64}$'),
  window_start timestamptz not null,
  hits integer not null default 0 check (hits >= 0),
  expires_at timestamptz not null,
  primary key (scope, subject_hash, window_start)
);

create index role_permissions_permission_idx on app.role_permissions(permission_code);
create index user_roles_role_idx on app.user_roles(role_code, user_id);
create index user_roles_grantor_idx on app.user_roles(granted_by);
create index customers_email_idx on app.customers(lower(email));
create index customers_phone_idx on app.customers(phone);
create index screening_customer_idx on app.screening_requests(customer_id, submitted_at desc);
create index screening_status_idx on app.screening_requests(status, submitted_at desc, id desc);
create index screening_submission_idx on app.screening_requests(submitted_at desc, id desc);
create index screening_assigned_idx on app.screening_requests(assigned_to, status);
create index reviews_screening_idx on app.screening_reviews(screening_id, created_at desc, id desc);
create index reviews_reviewer_idx on app.screening_reviews(reviewer_id);
create index cases_assigned_idx on app.housing_cases(assigned_to, status, updated_at desc);
create index cases_status_idx on app.housing_cases(status, updated_at desc, id desc);
create index case_notes_case_idx on app.case_notes(case_id, created_at desc);
create index case_notes_author_idx on app.case_notes(author_id);
create index customer_notes_customer_idx on app.customer_notes(customer_id, created_at desc);
create index customer_notes_author_idx on app.customer_notes(author_id);
create index case_history_date_idx on app.case_status_history(case_id, created_at desc);
create index case_history_actor_idx on app.case_status_history(actor_id);
create index catalog_active_idx on app.service_catalog(active, kind);
create index notifications_recipient_idx on app.notifications(recipient_id, read_at, created_at desc, id desc);
create index consent_customer_idx on app.consent_records(customer_id, kind, recorded_at desc);
create index consent_actor_idx on app.consent_records(actor_id);
create unique index consent_per_screening_idx on app.consent_records(screening_id, kind, policy_version) where screening_id is not null;
create index business_settings_editor_idx on app.business_settings(edited_by);
create index audit_time_idx on ops.audit_logs(created_at desc, id desc);
create index audit_entity_idx on ops.audit_logs(entity_type, entity_id, created_at desc);
create index idempotency_expiry_idx on ops.idempotency_keys(expires_at);
create index rate_expiry_idx on ops.rate_buckets(expires_at);

do $$
declare t record;
begin
  for t in select schemaname, tablename from pg_catalog.pg_tables where schemaname in ('app','ops') loop
    execute format('alter table %I.%I enable row level security', t.schemaname, t.tablename);
    execute format('alter table %I.%I force row level security', t.schemaname, t.tablename);
    execute format('revoke all on table %I.%I from public, anon, authenticated, service_role', t.schemaname, t.tablename);
  end loop;
end;
$$;

insert into app.roles(code, label) values ('super_admin','Super administrator'), ('admin','Operations administrator'), ('finance_officer','Finance officer');
insert into app.permissions(code, description) values
  ('dashboard.read','Read operations metrics'), ('scope.all','Read and act across assignments'),
  ('screening.read','Read scoped screening requests'), ('screening.review','Assign and review scoped requests'),
  ('customers.manage','Read and maintain scoped customers'), ('cases.manage','Manage scoped cases'), ('cases.assign','Assign scoped cases'),
  ('audit.read','Read operational audit'), ('settings.manage','Manage non-secret application settings'), ('catalog.manage','Manage service pricing'),
  ('users.manage','Manage staff roles');
insert into app.role_permissions(role_code, permission_code) select 'super_admin', code from app.permissions;
insert into app.role_permissions(role_code, permission_code) values
  ('admin','dashboard.read'),('admin','screening.read'),('admin','screening.review'),('admin','customers.manage'),
  ('admin','cases.manage'),('admin','cases.assign');

insert into app.service_catalog(code, label, kind, unit_cents) values
  ('STUDIO_1BR','Studio / one-bedroom','base',22500),
  ('TWO_PLUS_BR','Two-bedroom or larger','base',30000),
  ('SINGLE_FAMILY','Single-family home','base',45000),
  ('EVICTION_ASSISTANCE','Previous eviction assistance','addon',7500),
  ('INCOME_ASSISTANCE','Income verification assistance','addon',7500)
on conflict (code) do nothing;

insert into app.business_settings(code, value) values ('quote_valid_days','7'), ('screening_follow_up_days','5') on conflict (code) do nothing;
commit;

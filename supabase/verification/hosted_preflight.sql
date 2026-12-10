-- Run with Supabase CLI db query --read-only.
-- Only PostgreSQL catalogs and migration-table existence are inspected.
with expected_relations(schema_name, relation_name) as (
  values ('app','profiles'), ('app','roles'), ('app','permissions'),
    ('app','role_permissions'), ('app','user_roles'), ('app','customers'),
    ('app','screening_requests'), ('app','screening_reviews'), ('app','housing_cases'),
    ('app','case_notes'), ('app','customer_notes'), ('app','case_status_history'),
    ('app','service_catalog'), ('app','notifications'), ('app','consent_records'),
    ('app','business_settings'), ('ops','audit_logs'), ('ops','idempotency_keys'),
    ('ops','rate_buckets'), ('ops','screening_reference_seq'), ('ops','case_reference_seq')
), expected_public_rpcs(function_name) as (
  values ('admin_access'), ('publish_catalog'), ('screening_rate_limit'),
    ('submit_screening'), ('list_screenings'), ('get_screening'),
    ('list_customers'), ('get_customer'), ('list_cases'), ('get_case'),
    ('admin_dashboard'), ('staff_directory'), ('read_notifications'),
    ('read_admin_settings'), ('admin_command')
)
select jsonb_build_object(
  'database', current_database(),
  'version', current_setting('server_version'),
  'connection_role', current_user,
  'can_create_roles', coalesce((select rolcreaterole or rolsuper from pg_roles where rolname=current_user),false),
  'application_schemas', coalesce((
    select jsonb_agg(nspname order by nspname) from pg_namespace where nspname in ('app','ops')
  ),'[]'::jsonb),
  'existing_expected_relations', coalesce((
    select jsonb_agg(jsonb_build_object('schema', n.nspname, 'name', c.relname,
      'kind', c.relkind, 'rls', c.relrowsecurity, 'force_rls', c.relforcerowsecurity)
      order by n.nspname,c.relname)
    from expected_relations e
    join pg_namespace n on n.nspname=e.schema_name
    join pg_class c on c.relnamespace=n.oid and c.relname=e.relation_name
  ),'[]'::jsonb),
  'expected_tables_with_browser_grants', coalesce((
    select jsonb_agg(jsonb_build_object('schema', n.nspname, 'name', c.relname,
      'role', r.rolname) order by n.nspname, c.relname, r.rolname)
    from expected_relations e
    join pg_namespace n on n.nspname=e.schema_name
    join pg_class c on c.relnamespace=n.oid and c.relname=e.relation_name
    cross join pg_roles r
    where c.relkind in ('r','p') and r.rolname in ('anon','authenticated')
      and has_table_privilege(r.oid, c.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
  ),'[]'::jsonb),
  'existing_application_policies', coalesce((
    select jsonb_agg(jsonb_build_object('schema', schemaname, 'table', tablename,
      'name', policyname, 'command', cmd, 'roles', roles) order by schemaname, tablename, policyname)
    from pg_policies
    where schemaname in ('app','ops')
  ),'[]'::jsonb),
  'same_named_public_tables', coalesce((
    select jsonb_agg(c.relname order by c.relname)
    from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relkind in ('r','p','v','m','f')
      and c.relname in (select relation_name from expected_relations)
  ),'[]'::jsonb),
  'existing_application_roles', coalesce((
    select jsonb_agg(jsonb_build_object('name',rolname,'login',rolcanlogin,'bypass_rls',rolbypassrls) order by rolname)
    from pg_roles where rolname in ('phs_authz','phs_staff','phs_ingress','phs_catalog')
  ),'[]'::jsonb),
  'existing_public_rpc_signatures', coalesce((
    select jsonb_agg(jsonb_build_object(
      'signature', p.proname::text || '(' || oidvectortypes(p.proargtypes) || ')',
      'browser_roles', array(select r.rolname from pg_roles r
        where r.rolname in ('anon','authenticated') and has_function_privilege(r.oid, p.oid, 'EXECUTE')
        order by r.rolname))
      order by p.proname::text,oidvectortypes(p.proargtypes))
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname in (select function_name from expected_public_rpcs)
  ),'[]'::jsonb),
  'required_auth_users_columns', coalesce((
    select jsonb_agg(a.attname order by a.attname)
    from pg_attribute a
    where a.attrelid=to_regclass('auth.users') and not a.attisdropped
      and a.attname in ('id','email_confirmed_at','deleted_at')
  ),'[]'::jsonb),
  'pgcrypto_schema', (
    select n.nspname from pg_extension e join pg_namespace n on n.oid=e.extnamespace
    where e.extname='pgcrypto'
  ),
  'extensions_digest_exists', to_regprocedure('extensions.digest(text,text)') is not null,
  'migration_history_exists', to_regclass('supabase_migrations.schema_migrations') is not null
) as hosted_preflight;

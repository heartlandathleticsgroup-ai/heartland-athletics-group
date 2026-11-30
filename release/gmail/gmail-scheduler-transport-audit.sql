-- Read-only catalog audit. Safe before installation; never invokes an extension,
-- reads request rows/headers, schedules jobs, reads Vault, or changes privileges.
-- The restricted HAG scheduler may invoke only its private fixed entrypoint.
with roles as (
 select oid,rolname,rolcanlogin from pg_roles where left(rolname,4)='hag_'
), schemas as (
 select oid,nspname from pg_namespace where nspname in ('net','cron')
), access as (
 select r.rolname,r.rolcanlogin,s.nspname,
 has_schema_privilege(r.oid,s.oid,'USAGE') as schema_usage,
 exists(select 1 from pg_class c where c.relnamespace=s.oid and c.relkind in ('r','p','v','m','f')
  and case when c.relkind in ('r','p','v','m','f') then has_table_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') else false end) as table_access,
 exists(select 1 from pg_class c where c.relnamespace=s.oid and c.relkind='S'
  and case when c.relkind='S' then has_sequence_privilege(r.oid,c.oid,'USAGE,SELECT,UPDATE') else false end) as sequence_access,
 exists(select 1 from pg_proc p where p.pronamespace=s.oid and has_function_privilege(r.oid,p.oid,'EXECUTE')) as function_access
 from roles r cross join schemas s
), reachable as (
 select * from access where schema_usage and (table_access or sequence_access or function_access)
), inventory as (
 select
  (select extversion from pg_extension where extname='pg_cron') as cron_version,
  (select extversion from pg_extension where extname='pg_net') as net_version,
  to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') is not null as post_signature,
  to_regprocedure('cron.schedule(text,text,text)') is not null as cron_signature,
  (select count(*) from reachable) as unexpected_role_schema_pairs,
  (select count(*) from roles where rolcanlogin) as existing_hag_logins,
  coalesce((select jsonb_agg(jsonb_build_object('role',rolname,'login',rolcanlogin,'schema',nspname,'table',table_access,'sequence',sequence_access,'function',function_access) order by rolname,nspname) from reachable),'[]'::jsonb) as unexpected_access
)
select jsonb_build_object(
 'cronVersion',cron_version,'netVersion',net_version,'postSignature',post_signature,'cronSignature',cron_signature,
 'existingHagLogins',existing_hag_logins,'unexpectedRoleSchemaPairs',unexpected_role_schema_pairs,'unexpectedAccess',unexpected_access,
 'decision',case when unexpected_role_schema_pairs>0 then 'blocked-transport-access'
  when cron_version is null or net_version is null then 'blocked-extensions-uninstalled'
  when not post_signature or not cron_signature then 'blocked-signature-mismatch'
  else 'catalog-only-pass-runtime-acceptance-required' end) as result
from inventory;

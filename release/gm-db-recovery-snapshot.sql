-- Run ONLY by authorized owner in read-only session against approved source or isolated recovery.
-- Selected application data hashes, counts and security fingerprints; keep output private.
begin isolation level repeatable read read only;
set local timezone='UTC';
set local search_path='';
with names(n) as (values ('gm_events'),('gm_sponsors'),('gm_invoices'),('gm_payments'),('gm_budget_lines'),('gm_audit'),('gm_documents'),('gm_document_audit'),('gm_tax_custody_audit')),
 rows(n,v) as (
 select 'gm_events',to_jsonb(t) from hag_private.gm_events t union all
 select 'gm_sponsors',to_jsonb(t) from hag_private.gm_sponsors t union all
 select 'gm_invoices',to_jsonb(t) from hag_private.gm_invoices t union all
 select 'gm_payments',to_jsonb(t) from hag_private.gm_payments t union all
 select 'gm_budget_lines',to_jsonb(t) from hag_private.gm_budget_lines t union all
 select 'gm_audit',to_jsonb(t) from hag_private.gm_audit t union all
 select 'gm_documents',to_jsonb(t) from hag_private.gm_documents t union all
 select 'gm_document_audit',to_jsonb(t) from hag_private.gm_document_audit t union all
 select 'gm_tax_custody_audit',to_jsonb(t) from hag_private.gm_tax_custody_audit t
 ), table_summary as (
 select names.n,jsonb_build_object('rows',count(rows.v),'sha256',encode(sha256(convert_to(coalesce(string_agg(encode(sha256(convert_to(rows.v::text,'UTF8')),'hex'),'' order by rows.v->>'id',rows.v::text),''),'UTF8')),'hex')) summary from names left join rows using(n) group by names.n
 ), security_rows(v) as (
 select jsonb_build_object('kind','function','name',n.nspname||'.'||p.proname,'args',pg_get_function_identity_arguments(p.oid),'body',pg_get_functiondef(p.oid),'acl',p.proacl::text,'owner',pg_get_userbyid(p.proowner)) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where p.prokind='f' and (n.nspname='hag_private' or n.nspname='public' and p.proname like 'hag_%')
 union all select jsonb_build_object('kind','policy','schema',schemaname,'table',tablename,'name',policyname,'roles',roles,'cmd',cmd,'permissive',permissive,'qual',qual,'check',with_check) from pg_policies where schemaname='hag_private' or schemaname='storage' and policyname like 'gm_docs_%'
 union all select jsonb_build_object('kind','table','name',n.nspname||'.'||c.relname,'rls',c.relrowsecurity,'force',c.relforcerowsecurity,'acl',c.relacl::text,'owner',pg_get_userbyid(c.relowner)) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='hag_private' and c.relkind in ('r','p')
 )
select jsonb_build_object('format','hag-db-snapshot-v1','postgresMajor',current_setting('server_version_num')::integer/10000,'capturedAt',statement_timestamp(),
 'tables',(select jsonb_object_agg(n,summary) from table_summary),
 'security',(select jsonb_build_object('objects',count(*),'sha256',encode(sha256(convert_to(coalesce(string_agg(v::text,E'\n' order by v::text),''),'UTF8')),'hex')) from security_rows),
 'locks',jsonb_build_object(
 'documentLibrariesClosed',(select count(*)=1 from hag_private.gm_document_gate where singleton and not general_enabled and not tax_enabled),
 'noPermits',not exists(select 1 from hag_private.gm_document_reads),
 'noCustodians',not exists(select 1 from hag_private.gm_tax_custodians where enabled),
 'custodyAssignmentClosed',(select count(*)=1 from hag_private.gm_tax_custody_control where singleton and not assignment_enabled),
 'staffLocked',(select count(*)=1 from hag_private.staff_control where not released and not enrollment and lockdown),
 'volunteerMachineDisabled',not exists(select 1 from hag_private.gm_volunteer_ingress_identity where enabled),
 'volunteerCampaignClosed',not exists(select 1 from hag_private.gm_volunteer_campaigns where enabled),
 'importClosed',not exists(select 1 from hag_private.gm_import_gate where enabled)
 ))::text;
commit;

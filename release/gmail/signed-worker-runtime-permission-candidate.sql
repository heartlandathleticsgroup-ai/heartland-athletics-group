-- DRAFT: permission for the existing signed welcome-email worker only.
-- Requires a separate approved deployment after signed-worker-candidate.sql.
-- No LOGIN, password, provider credential, extension, schedule or send gate change.
begin;
set local lock_timeout='3s';
do $pre$
begin
 if to_regclass('hag_private.gmail_worker_nonces') is null
 or to_regprocedure('hag_private.gmail_worker_consume(uuid,bigint)') is null
 or to_regprocedure('hag_private.gmail_worker_sign(text,bigint,uuid)') is null
 then raise exception 'Signed worker baseline missing';end if;
 if (select count(*) from hag_private.gmail_connection where singleton and not enabled)<>1
 or exists(select 1 from hag_private.gmail_worker_nonces)
 then raise exception 'Expected disabled welcome worker and empty nonce ledger';end if;
 if (select count(*) from pg_roles where rolname in ('hag_gmail_dispatch','hag_gmail_dispatch_login')
 and not (rolcanlogin or rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolinherit or rolreplication))<>2
 or not pg_has_role('hag_gmail_dispatch_login','hag_gmail_dispatch','member')
 then raise exception 'Unsafe dispatch identities';end if;
 if exists(select 1 from pg_stat_activity where usename in ('hag_gmail_dispatch','hag_gmail_dispatch_login'))
 then raise exception 'Active dispatch session';end if;
 if has_function_privilege('hag_gmail_dispatch','hag_private.gmail_worker_consume(uuid,bigint)','execute')
 then raise exception 'Worker permission already present; do not reapply';end if;
 if not exists(select 1 from pg_class c where c.oid='hag_private.gmail_worker_nonces'::regclass and c.relrowsecurity and c.relforcerowsecurity)
 then raise exception 'Nonce ledger RLS missing';end if;
end $pre$;
grant execute on function hag_private.gmail_worker_consume(uuid,bigint) to hag_gmail_dispatch;
do $post$
begin
 if not has_function_privilege('hag_gmail_dispatch','hag_private.gmail_worker_consume(uuid,bigint)','execute')
 or has_function_privilege('hag_gmail_dispatch_login','hag_private.gmail_worker_consume(uuid,bigint)','execute')
 or has_function_privilege('hag_gmail_dispatch','hag_private.gmail_worker_sign(text,bigint,uuid)','execute')
 or has_function_privilege('hag_gmail_dispatch','hag_private.gmail_enable_reviewed(bigint)','execute')
 or has_table_privilege('hag_gmail_dispatch','hag_private.gmail_worker_nonces','select,insert,update,delete,truncate,references,trigger')
 or exists(select 1 from pg_roles where rolname in ('anon','authenticated','service_role','hag_gmail_control','hag_subscription_runtime','hag_gmail_release_operator','hag_email_worker','hag_subscription_maintenance')
 and has_function_privilege(oid,'hag_private.gmail_worker_consume(uuid,bigint)','execute'))
 or exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid='hag_private.gmail_worker_consume(uuid,bigint)'::regprocedure and a.grantee=0 and a.privilege_type='EXECUTE')
 or exists(select 1 from hag_private.gmail_connection where enabled)
 or exists(select 1 from pg_roles where rolname in ('hag_gmail_dispatch','hag_gmail_dispatch_login') and rolcanlogin)
 then raise exception 'Unsafe worker permission boundary';end if;
end $post$;
commit;

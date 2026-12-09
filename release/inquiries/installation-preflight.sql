-- Read-only production preflight. No actual installation.
begin read only;
do $$begin
 if current_user<>'postgres' or not exists(select 1 from pg_roles where rolname=current_user and (rolsuper or rolbypassrls)) then raise exception 'Unexpected installation owner';end if;
 if exists(select 1 from pg_roles where rolname like 'hag_inquiry_%')
 or exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='hag_private' and c.relname like 'native_inquiry_%')
 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where (n.nspname='hag_private' and (p.proname like 'native_inquiry_%' or p.proname like 'inquiry_runtime_%')) or (n.nspname='public' and p.proname='hag_native_inquiry_lookup'))
 or exists(select 1 from cron.job where jobname like 'hag-inquiry-%') then raise exception 'Inquiry object collision';end if;
 if (select count(*) from pg_extension where extname in ('pg_net','pg_cron'))<>2
 or not exists(select 1 from hag_private.gmail_connection where singleton and enabled)
 or not exists(select 1 from hag_private.admin_workspace_admission where singleton and enabled)
 or not exists(select 1 from hag_private.sms_release_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_fixed_rpc_gate where singleton and not intake_enabled)
 or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)
 then raise exception 'Existing service preconditions changed';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('hag_private','public') and p.prosecdef and exists(select 1 from aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where a.grantee=0 and a.privilege_type='EXECUTE')) then raise exception 'Unexpected PUBLIC definer access';end if;
end$$;
select true as inquiry_install_preflight_passed,(select count(*) from cron.job) as existing_jobs;
rollback;

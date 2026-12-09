-- Read-only after dormant installation, before any LOGIN/credential activation.
begin read only;
do $$declare k text; r text; begin
 if not exists(select 1 from hag_private.native_inquiry_gate where singleton and not enabled and not public_enabled and pilot_request is null and pilot_expires_at is null)
 or not exists(select 1 from hag_private.native_inquiry_dispatch_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.native_inquiry_scheduler_gate where singleton and not enabled)
 or exists(select 1 from hag_private.native_inquiry_notification)
 or exists(select 1 from hag_private.native_inquiry_wake_slot)
 or exists(select 1 from cron.job where jobname like 'hag-inquiry-%')
 then raise exception 'Dormancy check failed';end if;
 if (select count(*) from pg_roles where rolname in ('hag_inquiry_ingress','hag_inquiry_ingress_login','hag_inquiry_worker','hag_inquiry_worker_login','hag_inquiry_broker','hag_inquiry_broker_login') and not (rolcanlogin or rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolinherit or rolreplication))<>6 then raise exception 'Role metadata mismatch';end if;
 foreach k in array array['ingress','worker','broker'] loop
  r:='hag_inquiry_'||k;
  if not pg_has_role(r||'_login',r,'MEMBER') or (select count(*) from pg_auth_members m where m.member=(select oid from pg_roles where rolname=r||'_login'))<>1 or exists(select 1 from pg_auth_members m where m.member=(select oid from pg_roles where rolname=r))
  then raise exception 'Unexpected runtime role membership';end if;
  if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='hag_private' and c.relkind in ('r','p','v','m','f') and (has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_table_privilege(r||'_login',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')))
  then raise exception 'Unexpected private table access';end if;
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('hag_private','public') and p.prosecdef and has_function_privilege(r,p.oid,'EXECUTE') and not (n.nspname='hag_private' and ((k='ingress' and p.proname='inquiry_runtime_admit') or (k='worker' and p.proname in ('inquiry_runtime_claim','inquiry_runtime_authorize','inquiry_runtime_finish')) or (k='broker' and p.proname='inquiry_runtime_broker'))))
  then raise exception 'Unexpected definer capability';end if;
 end loop;
 if not has_function_privilege('hag_inquiry_ingress','hag_private.inquiry_runtime_admit(uuid,text,text,text,text,text,text)','execute')
 or not has_function_privilege('hag_inquiry_worker','hag_private.inquiry_runtime_claim()','execute')
 or not has_function_privilege('hag_inquiry_worker','hag_private.inquiry_runtime_authorize(uuid,bigint)','execute')
 or not has_function_privilege('hag_inquiry_worker','hag_private.inquiry_runtime_finish(uuid,text)','execute')
 or not has_function_privilege('hag_inquiry_broker','hag_private.inquiry_runtime_broker(uuid,bigint)','execute')
 then raise exception 'Required runtime capability absent';end if;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='hag_private' and c.relkind='r' and c.relname like 'native_inquiry_%' and (not c.relrowsecurity or not c.relforcerowsecurity or has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE') or has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE') or has_table_privilege('service_role',c.oid,'SELECT,INSERT,UPDATE,DELETE')))
 then raise exception 'Inquiry table exposure';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hag_private' and (p.proname like 'native_inquiry_%' or p.proname like 'inquiry_runtime_%') and (has_function_privilege('anon',p.oid,'EXECUTE') or has_function_privilege('service_role',p.oid,'EXECUTE') or (p.proname<>'native_inquiry_admin_lookup' and has_function_privilege('authenticated',p.oid,'EXECUTE'))))
 or has_function_privilege('anon','public.hag_native_inquiry_lookup(uuid)','EXECUTE') or has_function_privilege('service_role','public.hag_native_inquiry_lookup(uuid)','EXECUTE') or not has_function_privilege('authenticated','public.hag_native_inquiry_lookup(uuid)','EXECUTE')
 then raise exception 'Inquiry RPC exposure';end if;
 if not exists(select 1 from hag_private.gmail_connection where singleton and enabled)
 or not exists(select 1 from hag_private.admin_workspace_admission where singleton and enabled)
 or not exists(select 1 from hag_private.sms_release_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)
 then raise exception 'Existing service boundary changed';end if;
end$$;
select true as inquiry_install_postflight_passed;
rollback;

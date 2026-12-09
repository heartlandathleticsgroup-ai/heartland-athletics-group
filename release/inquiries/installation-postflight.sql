-- Read-only after dormant native Auth installation; no account or lane activation.
begin read only;
do $$begin
 if not exists(select 1 from hag_private.native_inquiry_gate where singleton and not enabled and not public_enabled and pilot_request is null and pilot_expires_at is null)
 or not exists(select 1 from hag_private.native_inquiry_dispatch_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.native_inquiry_scheduler_gate where singleton and not enabled)
 or exists(select 1 from hag_private.native_inquiry_notification)
 or exists(select 1 from hag_private.native_inquiry_wake_slot)
 or exists(select 1 from hag_private.native_inquiry_machine_lanes)
 or exists(select 1 from hag_private.native_inquiry_machine_nonces)
 or exists(select 1 from pg_roles where rolname like 'hag_inquiry_%')
 or exists(select 1 from cron.job where jobname like 'hag-inquiry-%') then raise exception 'Dormancy check failed';end if;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='hag_private' and c.relkind='r' and c.relname like 'native_inquiry_%' and (not c.relrowsecurity or not c.relforcerowsecurity or has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE') or has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE') or has_table_privilege('service_role',c.oid,'SELECT,INSERT,UPDATE,DELETE'))) then raise exception 'Inquiry table exposure';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hag_private' and p.proname like 'native_inquiry_%' and (has_function_privilege('anon',p.oid,'EXECUTE') or has_function_privilege('service_role',p.oid,'EXECUTE') or (p.proname not in ('native_inquiry_admin_lookup','native_inquiry_machine_call') and has_function_privilege('authenticated',p.oid,'EXECUTE')))) then raise exception 'Inquiry RPC exposure';end if;
 if not has_function_privilege('authenticated','public.hag_native_inquiry_machine(text,text,uuid,bigint,jsonb)','EXECUTE') or has_function_privilege('anon','public.hag_native_inquiry_machine(text,text,uuid,bigint,jsonb)','EXECUTE') or has_function_privilege('service_role','public.hag_native_inquiry_machine(text,text,uuid,bigint,jsonb)','EXECUTE') then raise exception 'Unexpected machine ACL';end if;
 if not exists(select 1 from hag_private.gmail_connection where singleton and enabled) or not exists(select 1 from hag_private.admin_workspace_admission where singleton and enabled) or not exists(select 1 from hag_private.sms_release_gate where singleton and not enabled) or not exists(select 1 from hag_private.sms_enrollment_gate where singleton and not enabled) or not exists(select 1 from hag_private.sms_fixed_rpc_gate where singleton and not intake_enabled) or not exists(select 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled) or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0) then raise exception 'Existing service boundary changed';end if;
end$$;
select true as inquiry_install_postflight_passed;
rollback;

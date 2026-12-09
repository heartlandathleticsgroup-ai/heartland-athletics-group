-- Execute ONLY after dormant installation, hosted identity verification and
-- explicit live owner pilot authorization. No mail sent, no scheduler opened.
begin;
do $$begin
 if not exists(select 1 from hag_private.native_inquiry_gate where singleton and not enabled and not public_enabled and pilot_request is null)
 or not exists(select 1 from hag_private.native_inquiry_dispatch_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.native_inquiry_scheduler_gate where singleton and not enabled)
 or exists(select 1 from hag_private.native_inquiry_notification)
 or exists(select 1 from hag_private.native_inquiry_wake_slot)
 or exists(select 1 from cron.job where jobname like 'hag-inquiry-%')
 or (select count(*) from pg_roles where rolname in ('hag_inquiry_ingress_login','hag_inquiry_worker_login','hag_inquiry_broker_login') and rolcanlogin and not (rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolinherit))<>3
 then raise exception 'Pilot arm preconditions failed';end if;
end$$;
-- Return the private random reference ONLY to the authorized owner.
update hag_private.native_inquiry_gate set enabled=true,pilot_request=gen_random_uuid(),pilot_expires_at=clock_timestamp()+interval '15 minutes' where singleton
returning pilot_request,pilot_expires_at;
commit;

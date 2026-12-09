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
 or exists(select 1 from pg_roles where rolname like 'hag_inquiry_%')
 or (select count(*) from hag_private.native_inquiry_machine_lanes l join auth.users u on u.id=l.user_id where l.enabled and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false) and (u.banned_until is null or u.banned_until<=now()) and not exists(select 1 from hag_private.hag_staff s where s.user_id=l.user_id))<>3
 then raise exception 'Pilot arm preconditions failed';end if;
end$$;
-- Return the private random reference ONLY to the authorized owner.
update hag_private.native_inquiry_gate set enabled=true,pilot_request=gen_random_uuid(),pilot_expires_at=clock_timestamp()+interval '15 minutes' where singleton
returning pilot_request,pilot_expires_at;
commit;

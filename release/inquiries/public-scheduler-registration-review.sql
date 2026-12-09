-- REVIEW ONLY. Register only after separate approval; no live execution in CI.
-- Existing scheduler tick must first receive the reviewed public-only scope guard.
-- No operational gate is opened here; the new job is inactive in the same transaction.
begin;
set local lock_timeout='2s';
do $registration$
declare j bigint;
begin
 if exists(select 1 from cron.job where jobname='hag-inquiry-public-notify')
 or not exists(select 1 from hag_private.native_inquiry_gate where singleton and not enabled and not public_enabled and pilot_request is null)
 or not exists(select 1 from hag_private.native_inquiry_dispatch_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.native_inquiry_scheduler_gate where singleton and not enabled)
 or exists(select 1 from hag_private.native_inquiry_machine_lanes where enabled)
 or exists(select 1 from hag_private.native_inquiry_notification where state in ('queued','held'))
 or exists(select 1 from hag_private.native_inquiry_wake_slot)
 then raise exception 'Scheduler registration preconditions failed';end if;
 if position('public_enabled and pilot_request is null' in pg_get_functiondef('hag_private.native_inquiry_scheduler_tick()'::regprocedure))=0 then raise exception 'Public scope guard missing';end if;
 select cron.schedule('hag-inquiry-public-notify','* * * * *','select hag_private.native_inquiry_scheduler_tick();') into j;
 perform cron.alter_job(j,active:=false);
 if not exists(select 1 from cron.job where jobid=j and not active and jobname='hag-inquiry-public-notify' and command='select hag_private.native_inquiry_scheduler_tick();') then raise exception 'Inactive registration failed';end if;
end $registration$;
commit;

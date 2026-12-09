-- REVIEW ONLY. Run after database containment; exact inquiry job only.
begin;
set local lock_timeout='2s';
do $rollback$
declare j bigint;
begin
 if not exists(select 1 from hag_private.native_inquiry_scheduler_gate where singleton and not enabled) or not exists(select 1 from hag_private.native_inquiry_dispatch_gate where singleton and not enabled) then raise exception 'Contain first';end if;
 select jobid into j from cron.job where jobname='hag-inquiry-public-notify' and command='select hag_private.native_inquiry_scheduler_tick();';
 if j is not null then perform cron.unschedule(j);end if;
 if exists(select 1 from cron.job where jobname='hag-inquiry-public-notify') then raise exception 'Unexpected job; inspect without removing unrelated work';end if;
end $rollback$;
commit;

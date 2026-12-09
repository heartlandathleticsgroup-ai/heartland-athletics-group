-- Release operator only, AFTER pilot acceptance. Not included in migration/CI.
-- Registration is dormant; scheduler and dispatch gates must both remain closed.
begin;
do $$begin
 if not exists(select 1 from hag_private.native_inquiry_scheduler_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.native_inquiry_dispatch_gate where singleton and not enabled)
 or exists(select 1 from cron.job where jobname='hag-inquiry-notification')
 then raise exception 'Scheduler registration preconditions failed';end if;
end$$;
select cron.schedule('hag-inquiry-notification','*/2 * * * *','select hag_private.native_inquiry_scheduler_tick()');
commit;

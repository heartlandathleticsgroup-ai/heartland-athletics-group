-- Review-only. Existing pg_cron/pg_net are installed. No schedule is created.
begin;
create function hag_private.sms_practical_scheduler_tick()
returns bigint language plpgsql set search_path='' as $tick$
declare w jsonb;
begin
 w:=hag_private.sms_practical_issue_wake();
 if w is null then return null;end if;
 return net.http_post(url:='https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-sms-ack-worker',body:='{}'::jsonb,
 headers:=jsonb_build_object('Content-Type','application/json','x-hag-sms-wake',w->>'nonce','x-hag-sms-proof',w->>'proof'),timeout_milliseconds:=15000);
end$tick$;
revoke all on function hag_private.sms_practical_scheduler_tick() from public,anon,authenticated,service_role,hag_sms_dispatch,hag_sms_inbound,hag_sms_intake,hag_sms_receipts;
commit;
-- Future separately authorized owner schedule: one dedicated job only.
-- SELECT cron.schedule('hag-sms-ack-practical','* * * * *','select hag_private.sms_practical_scheduler_tick()');
-- Rollback: close practical + release gates, unschedule only that job,
-- revoke exact new EXECUTE grants, restore login locks, retain attempt history.

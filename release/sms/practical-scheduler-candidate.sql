-- Review-only. Existing pg_cron/pg_net are installed. No schedule is created.
begin;
-- Do not queue bearer proofs if provider-managed PUBLIC ACLs expose the queue.
-- No attempts to revoke extension-owned privileges or change email scheduling.
create function hag_private.sms_practical_scheduler_transport_safe()
returns boolean language sql stable set search_path='' as $safe$
 select coalesce(
 to_regclass('net.http_request_queue') is not null
 and to_regclass('net._http_response') is not null
 and not exists(select 1 from pg_catalog.pg_class c cross join lateral pg_catalog.aclexplode(c.relacl) a
  where c.oid in (to_regclass('net.http_request_queue'),to_regclass('net._http_response')) and a.grantee=0)
 and not exists(select 1 from pg_catalog.pg_roles r where r.rolname in ('anon','authenticated','hag_sms_inbound','hag_sms_inbound_login','hag_sms_receipts','hag_sms_receipts_login','hag_sms_intake','hag_sms_intake_login','hag_sms_dispatch','hag_sms_dispatch_login','hag_campaign_sms','hag_campaign_sms_login')
  and pg_catalog.has_schema_privilege(r.oid,'net','USAGE') and
  (pg_catalog.has_table_privilege(r.oid,to_regclass('net.http_request_queue'),'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
   or pg_catalog.has_any_column_privilege(r.oid,to_regclass('net.http_request_queue'),'SELECT,INSERT,UPDATE,REFERENCES')
   or pg_catalog.has_table_privilege(r.oid,to_regclass('net._http_response'),'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
   or pg_catalog.has_any_column_privilege(r.oid,to_regclass('net._http_response'),'SELECT,INSERT,UPDATE,REFERENCES'))),false)
$safe$;
revoke all on function hag_private.sms_practical_scheduler_transport_safe() from public,anon,authenticated,service_role,hag_sms_dispatch,hag_sms_inbound,hag_sms_intake,hag_sms_receipts;
create function hag_private.sms_practical_scheduler_tick()
returns bigint language plpgsql set search_path='' as $tick$
declare w jsonb;
begin
 if not hag_private.sms_practical_scheduler_transport_safe() then return null;end if;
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

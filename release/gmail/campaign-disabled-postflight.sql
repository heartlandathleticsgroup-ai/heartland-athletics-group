begin read only;
do $post$
declare role_name text;
begin
 if (select count(*) from hag_private.campaign_channel_gate where not enabled and not provider_reviewed and daily_units=0 and monthly_units=0)<>2
 or exists(select 1 from hag_private.campaign_send_authorization)
 or exists(select 1 from hag_private.campaign_delivery_queue)
 or exists(select 1 from hag_private.campaign_unit_reservations)
 or exists(select 1 from hag_private.campaign_email_sender_review)
 or exists(select 1 from hag_private.campaign_email_link_evidence)
 or exists(select 1 from hag_private.campaign_worker_nonces)
 or exists(select 1 from hag_private.campaign_early_receipts)
 or exists(select 1 from hag_private.campaign_sms_receipts) then raise exception 'Campaign disabled baseline invariant';end if;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='hag_private' and c.relname like 'campaign_%' and c.relkind='r' and (not c.relrowsecurity or not c.relforcerowsecurity)) then raise exception 'Campaign RLS';end if;
 foreach role_name in array array['anon','authenticated','service_role','hag_subscription_runtime','hag_gmail_control','hag_gmail_dispatch','hag_email_worker','hag_sms_intake','hag_sms_inbound','hag_sms_receipts','hag_sms_dispatch','hag_sms_intake_login','hag_sms_inbound_login','hag_sms_receipts_login','hag_sms_dispatch_login'] loop
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hag_private' and p.proname like 'campaign_%' and has_function_privilege(role_name,p.oid,'EXECUTE')) or exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='hag_private' and c.relname like 'campaign_%' and c.relkind='r' and has_table_privilege(role_name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) then raise exception 'Campaign privilege leak: %',role_name;end if;
 end loop;
end $post$;
select 'PASS: campaign gates disabled, zero limits, empty queues and sender review, forced RLS, no runtime access' as result;
rollback;

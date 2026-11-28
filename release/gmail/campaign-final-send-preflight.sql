begin read only;
do $pre$
begin
 if exists(select 1 from pg_roles where rolname in ('hag_campaign_broker','hag_campaign_broker_login')) or to_regclass('hag_private.campaign_final_send_fence') is not null or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hag_private' and p.proname in ('campaign_final_eligible','campaign_final_authorize','campaign_runtime_broker_read','campaign_runtime_email_authorize','campaign_runtime_sms_authorize')) or exists(select 1 from information_schema.columns where table_schema='hag_private' and table_name='campaign_email_sender_review' and column_name='reviewed_scope') then raise exception 'Final-send migration collision';end if;
 if exists(select 1 from hag_private.campaign_email_sender_review) or exists(select 1 from hag_private.campaign_delivery_queue) or exists(select 1 from hag_private.campaign_channel_gate where enabled or provider_reviewed or daily_units<>0 or monthly_units<>0) then raise exception 'Final-send migration requires disabled empty baseline';end if;
end $pre$;
select 'PASS: final-send increment baseline, no broker or ledger collision' as result;
rollback;

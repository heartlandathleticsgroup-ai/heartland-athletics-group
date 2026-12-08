-- REVIEW ONLY: not applied to production. Narrow entrypoint for the existing receipt router.
-- No table privileges, role LOGIN, gate changes, grants to public API roles, or sender activation.
begin;
create or replace function hag_private.sms_webhook_receipt(p_sid text,p_dest text,p_status text,p_error text)
returns boolean language sql security definer set search_path='' as $$
 select hag_private.campaign_receive_receipt(p_sid,p_dest,p_status,p_error)
$$;
revoke all on function hag_private.sms_webhook_receipt(text,text,text,text) from public,anon,authenticated,service_role;
grant execute on function hag_private.sms_webhook_receipt(text,text,text,text) to hag_sms_receipts;
commit;

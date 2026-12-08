-- Review-only machine-role entrypoints; NO runtime grants in this file.
begin;
create function hag_private.sms_cycle_inbound_event(p_sid text,p_dest text,p_kind text,p_code text,p_review text)
returns boolean language plpgsql security definer set search_path='' as $runtime$
begin
 if session_user<>'hag_sms_inbound_login' or current_setting('role',true) is distinct from 'hag_sms_inbound' then return false;end if;
 return hag_private.sms_cycle_inbound(p_sid,p_dest,p_kind,p_code,p_review);
end$runtime$;
create function hag_private.sms_cycle_webhook_receipt(p_sid text,p_dest text,p_status text,p_error text)
returns boolean language plpgsql security definer set search_path='' as $runtime$
begin
 if session_user<>'hag_sms_receipts_login' or current_setting('role',true) is distinct from 'hag_sms_receipts' then return false;end if;
 return hag_private.sms_cycle_receipt_route(p_sid,p_dest,p_status,p_error);
end$runtime$;
revoke all on function hag_private.sms_cycle_inbound_event(text,text,text,text,text),hag_private.sms_cycle_webhook_receipt(text,text,text,text) from public,anon,authenticated,service_role,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
commit;

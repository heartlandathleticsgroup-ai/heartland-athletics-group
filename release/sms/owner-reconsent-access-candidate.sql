-- Deployment candidate: exact existing owner consent RPC only. Not a gate activation.
begin;
do $guard$ begin
 if not exists(select 1 from hag_private.sms_cycle_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_enrollment_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_fixed_rpc_gate where singleton and not intake_enabled and machine_enabled)
 or not exists(select 1 from hag_private.sms_release_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_practical_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)
 or not exists(select 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled)
 or exists(select 1 from hag_private.sms_native_machine_lanes where lane in ('ack','campaign') and enabled)
 then raise exception 'Closed-state precondition failed';end if;
end $guard$;
-- Existing function itself requires recent MFA and exact prior review actor, and stage requires both closed gates.
grant execute on function hag_private.sms_owner_reconsent(text,uuid,bigint,uuid,text,text[],text[],boolean,boolean),public.hag_sms_owner_reconsent(text,uuid,bigint,uuid,text,text[],text[],boolean,boolean) to authenticated;
commit;

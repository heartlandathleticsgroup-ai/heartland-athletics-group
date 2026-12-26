-- This verifier records the inbound machine identity, never a human reviewer.
-- Only newly inserted initial JOIN evidence can cause a location insert.
create function hag_private.sms_accept_join_location() returns trigger
language plpgsql security invoker set search_path='' as $$
declare verifier uuid:=auth.uid();
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated'
 or verifier is null or not exists(select from hag_private.sms_native_machine_lanes
   where lane='inbound' and enabled and user_id=verifier)
 or hag_private.sms_state_zone_matches(new.declared_state,new.declared_zone) is not true
 or not exists(select from hag_private.sms_join_pending p
   join hag_private.sms_provider_events e on e.message_sid=new.join_sid
      and e.destination=p.destination and e.kind='join'
   where p.request_id=new.request_id and p.declared_state=new.declared_state
   and p.declared_zone=new.declared_zone and p.expires_at>clock_timestamp())
 then raise exception 'Missing inbound location evidence';end if;
 insert into hag_private.sms_recipient_timezone(method_id,zone,verified_at,jurisdiction,verified_by)
 values(new.method_id,new.declared_zone,clock_timestamp(),new.declared_state,verifier);
 if hag_private.sms_initial_join_current(new.method_id) is not true then
   raise exception 'Initial confirmation does not match consent';
 end if;
 return new;
end $$;
revoke all on function hag_private.sms_accept_join_location() from public,anon,authenticated,service_role;
create trigger sms_record_join_location after insert on hag_private.sms_initial_ack_evidence
 for each row execute function hag_private.sms_accept_join_location();

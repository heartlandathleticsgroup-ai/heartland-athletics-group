-- Review only. No verifier rows, grants, secrets, or hosted changes.
-- Derived authentication material is NOT provisioned in this task.
begin;
create table hag_private.sms_fixed_rpc_verifiers(
 lane text primary key check(lane in ('inbound','receipts','ack','campaign')),
 key_bytes bytea not null check(octet_length(key_bytes)=32));
create table hag_private.sms_fixed_rpc_nonces(
 lane text not null references hag_private.sms_fixed_rpc_verifiers(lane),nonce uuid not null,expires_at timestamptz not null,primary key(lane,nonce));
alter table hag_private.sms_fixed_rpc_verifiers enable row level security;
alter table hag_private.sms_fixed_rpc_nonces enable row level security;
revoke all on hag_private.sms_fixed_rpc_verifiers,hag_private.sms_fixed_rpc_nonces from public,anon,authenticated,service_role;
-- Fixed proof binds operation, exact UTF8 payload, timestamp and single-use nonce.
-- No long-lived proof traverses pg_net. Only authenticated HTTPS calls reach here.
create function hag_private.sms_fixed_rpc_admit(p_lane text,p_op text,p_nonce uuid,p_epoch bigint,p_payload text,p_mac text)
returns boolean language plpgsql security definer set search_path='' as $auth$
declare k bytea;expected bytea;t timestamptz;
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'anon' or p_nonce is null or p_epoch is null or p_epoch not between 1000000000 and 9999999999 or p_payload is null or octet_length(p_payload)>8192 or p_mac is null or p_mac !~ '^[a-f0-9]{64}$' then return false;end if;
 if not coalesce((p_lane='inbound' and p_op='inbound') or (p_lane='receipts' and p_op='receipt') or (p_lane='ack' and p_op in ('ack-take','ack-finish')) or (p_lane='campaign' and p_op in ('campaign-take','campaign-start','campaign-finish')),false) then return false;end if;
 t:=to_timestamp(p_epoch);if t<clock_timestamp()-interval '30 seconds' or t>clock_timestamp()+interval '5 seconds' then return false;end if;
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton and machine_enabled for share;if not found then return false;end if;
 select key_bytes into k from hag_private.sms_fixed_rpc_verifiers where lane=p_lane for share;if not found then return false;end if;
 expected:=extensions.hmac(convert_to('hag-sms-rpc-v1'||chr(10)||p_lane||chr(10)||p_op||chr(10)||p_nonce::text||chr(10)||p_epoch::text||chr(10)||p_payload,'UTF8'),k,'sha256');
 -- Double-HMAC comparison prevents a caller-controlled prefix comparison oracle.
 if extensions.hmac(expected,k,'sha256')<>extensions.hmac(decode(p_mac,'hex'),k,'sha256') then return false;end if;
 insert into hag_private.sms_fixed_rpc_nonces values(p_lane,p_nonce,t+interval '35 seconds') on conflict do nothing;
 return found;
end$auth$;
revoke all on function hag_private.sms_fixed_rpc_admit(text,text,uuid,bigint,text,text) from public,anon,authenticated,service_role;
-- No public execution until exact ACL, actual Data API scope, verifier provisioning,
-- and signed end-to-end hosted acceptance are separately authorized.
commit;

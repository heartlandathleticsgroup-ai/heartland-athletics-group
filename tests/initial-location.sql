\set ON_ERROR_STOP on
begin;
create schema hag_private;
create schema auth;
do $$declare n text;begin
 foreach n in array array['authenticator','authenticated','anon','service_role'] loop
 if not exists(select from pg_roles where rolname=n) then execute format('create role %I nologin',n);end if;end loop;end$$;
grant authenticated to authenticator;
create table hag_private.sms_native_machine_lanes as select 'inbound'::text lane, true enabled,gen_random_uuid() user_id;
create function auth.uid() returns uuid language sql as 'select user_id from hag_private.sms_native_machine_lanes';
create table hag_private.sms_join_pending as select gen_random_uuid() request_id,'IL'::text declared_state,'America/Chicago'::text declared_zone,now()+interval '10 minutes' expires_at,'synthetic'::text destination;
create table hag_private.sms_provider_events as select 'synthetic'::text destination,'join'::text kind,'fixture'::text message_sid;
create table hag_private.sms_recipient_timezone(method_id uuid primary key,zone text,verified_at timestamptz,jurisdiction text,verified_by uuid);
create table hag_private.sms_initial_ack_evidence(method_id uuid,declared_state text,declared_zone text,join_sid text,request_id uuid);
create function hag_private.sms_state_zone_matches(text,text) returns boolean language sql as $$select $1='IL' and $2='America/Chicago'$$;
create function hag_private.sms_initial_join_current(uuid) returns boolean language sql as $$select exists(select from hag_private.sms_recipient_timezone where method_id=$1)$$;
\ir ../release/sms/initial-location.sql
create function public.run_fixture() returns void language plpgsql security definer as $$
begin
 begin
 insert into hag_private.sms_initial_ack_evidence select gen_random_uuid(),declared_state,declared_zone,'wrong',request_id from hag_private.sms_join_pending;
 exception when raise_exception then null;end;
 if exists(select from hag_private.sms_recipient_timezone) then raise exception 'invalid JOIN';end if;
 insert into hag_private.sms_initial_ack_evidence select gen_random_uuid(),declared_state,declared_zone,'fixture',request_id from hag_private.sms_join_pending;
 if (select count(*) from hag_private.sms_recipient_timezone where verified_by=auth.uid() and jurisdiction='IL')<>1 then raise exception 'binding';end if;
end $$;
set session authorization authenticator;
set role authenticated;
select public.run_fixture();
reset role;
reset session authorization;
rollback;

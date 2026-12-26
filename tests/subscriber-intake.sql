\set ON_ERROR_STOP on
begin;
create schema extensions;
create extension pgcrypto with schema extensions;
create schema hag_private;
create schema cron;
do $$declare n text;begin
 foreach n in array array['anon','authenticated','service_role','hag_subscription_runtime','hag_subscription_gateway_login'] loop
 if not exists(select from pg_roles where rolname=n) then execute format('create role %I nologin',n);end if;end loop;end$$;
grant hag_subscription_runtime to hag_subscription_gateway_login;
grant usage on schema hag_private to hag_subscription_runtime;
create table cron.job(active boolean,jobname text);
insert into cron.job values(true,'HAG SMS ack'),(true,'HAG SMS campaign');
create table hag_private.campaign_channel_gate as select 'sms'::text channel,true enabled,true provider_reviewed;
create table hag_private.sms_native_machine_lanes as select 'campaign'::text lane,true enabled;
create function hag_private.sms_launch_initial_release_ready() returns boolean language sql as 'select true';
create function hag_private.sms_budget_room_at(timestamptz) returns bigint language sql as 'select 2::bigint';
create function hag_private.sms_geography_admitted(text) returns boolean language sql as 'select true';
create function hag_private.sms_state_zone_matches(text,text) returns boolean language sql as $$select $1='IL' and $2='America/Chicago'$$;
create function hag_private.sport_selection_valid(text[],text[]) returns boolean language sql as 'select true';
create table hag_private.staged(digest text);
create function hag_private.sms_us_intake_stage(uuid,text,boolean,text,text[],text[],boolean,text,text,text,text,boolean) returns boolean language plpgsql as $$begin insert into hag_private.staged values($9); return true;end$$;
\ir ../release/sms/subscriber-intake.sql
set session authorization hag_subscription_gateway_login;
set role hag_subscription_runtime;
do $case$
declare rid uuid:=gen_random_uuid(); s text[]:=array['basketball']; u text[]:=array['gus-macker']; d text:='+12175550123'; k text;
begin
 if has_table_privilege(current_user,'hag_private.sms_signup_key','SELECT') then raise exception 'key access';end if;
 if not hag_private.sms_signup_available() then raise exception 'unavailable';end if;
 k:=hag_private.sms_signup_request(rid,'Fixture',true,d,s,u,true,'hag-sports-v1','IL','America/Chicago',true);
 if k is null or k !~ '^[0-9a-f]{24}$' or k is distinct from hag_private.sms_signup_request(rid,'Fixture',true,d,s,u,true,'hag-sports-v1','IL','America/Chicago',true) then raise exception 'replay';end if;
 if hag_private.sms_signup_request(rid,'Fixture',true,d,s,u,false,'hag-sports-v1','IL','America/Chicago',true) is not null or hag_private.sms_signup_request(rid,'Fixture',true,d,s,u,true,'hag-sports-v1','IL','America/Denver',true) is not null then raise exception 'consent/location';end if;
end $case$;
reset role;
reset session authorization;
update cron.job set active=false;
set session authorization hag_subscription_gateway_login;
set role hag_subscription_runtime;
do $$begin if hag_private.sms_signup_available() then raise exception 'scheduler';end if;end$$;
reset role;
reset session authorization;
do $$begin if (select count(*) from hag_private.staged where digest ~ '^[0-9a-f]{64}$')<>2 then raise exception 'hash';end if;end$$;
rollback;

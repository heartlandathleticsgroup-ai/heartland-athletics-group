-- Server-only signup capability. No provider access or sending grants.
create table hag_private.sms_signup_key (
 singleton boolean primary key default true check(singleton),
 secret bytea not null check(octet_length(secret)=32)
);
alter table hag_private.sms_signup_key enable row level security;
revoke all on hag_private.sms_signup_key from public,anon,authenticated,service_role,hag_subscription_runtime;
insert into hag_private.sms_signup_key(secret) values(extensions.gen_random_bytes(32));

create function hag_private.sms_signup_available() returns boolean
language sql volatile security definer set search_path='' as $$
 select coalesce(session_user='hag_subscription_gateway_login'
 and current_setting('role',true)='hag_subscription_runtime'
 and hag_private.sms_launch_initial_release_ready()
 and hag_private.sms_budget_room_at(clock_timestamp()+interval '30 seconds')>=2
 and exists(select from hag_private.campaign_channel_gate where channel='sms' and enabled and provider_reviewed)
 and exists(select from hag_private.sms_native_machine_lanes where lane='campaign' and enabled)
 and (select count(*) from cron.job where active and jobname in ('HAG SMS ack','HAG SMS campaign'))=2,false)
$$;
revoke all on function hag_private.sms_signup_available() from public,anon,authenticated,service_role;

create function hag_private.sms_signup_request(
 rid uuid,full_name text,adult boolean,phone text,sports text[],updates text[],
 consent boolean,ver text,region text,zone_id text,confirmed boolean)
 returns text language plpgsql security definer set search_path='' as $$
declare token text; binding bytea;
begin
 if hag_private.sms_signup_available() is not true or rid is null or adult is not true
 or consent is not true or confirmed is not true or ver is distinct from 'hag-sports-v1'
 or full_name is null or char_length(btrim(full_name)) not between 1 and 120
 or phone is null or phone !~ '^[+]1[2-9][0-9]{9}$'
 or hag_private.sms_geography_admitted(phone) is not true
 or hag_private.sms_state_zone_matches(region,zone_id) is not true
 or hag_private.sport_selection_valid(sports,updates) is not true then return null;end if;
 binding:=convert_to(jsonb_build_array('hag-signup-v1',rid,btrim(full_name),phone,sports,updates,ver,region,zone_id)::text,'UTF8');
 select left(encode(extensions.hmac(binding,secret,'sha256'),'hex'),24)
 into strict token from hag_private.sms_signup_key where singleton;
 -- Always return indistinguishable instructions for duplicates or blocked numbers.
 -- Only the stored hash for an admitted request can be confirmed by signed inbound JOIN.
 perform hag_private.sms_us_intake_stage(rid,btrim(full_name),adult,phone,sports,updates,consent,ver,
 encode(extensions.digest(convert_to(token,'UTF8'),'sha256'),'hex'),region,zone_id,confirmed);
 return token;
end $$;
revoke all on function hag_private.sms_signup_request(uuid,text,boolean,text,text[],text[],boolean,text,text,text,boolean) from public,anon,authenticated,service_role;
grant execute on function hag_private.sms_signup_request(uuid,text,boolean,text,text[],text[],boolean,text,text,text,boolean),hag_private.sms_signup_available() to hag_subscription_runtime;

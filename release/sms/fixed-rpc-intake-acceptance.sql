-- Review only. Fixed HTTPS Data API entrypoints; no direct SQL login, no runtime grants.
begin;
create table hag_private.sms_fixed_rpc_gate(singleton boolean primary key check(singleton),intake_enabled boolean not null default false,machine_enabled boolean not null default false);
insert into hag_private.sms_fixed_rpc_gate(singleton) values(true);
alter table hag_private.sms_fixed_rpc_gate enable row level security;
revoke all on hag_private.sms_fixed_rpc_gate from public,anon,authenticated,service_role;
-- Public wrapper is a narrowly scoped SECURITY DEFINER because anon has no
-- hag_private schema USAGE. No dynamic SQL or generic service-role access.
-- The browser owns the random JOIN code; only SHA256 is submitted to the DB.
create function public.hag_sms_fixed_intake(p_id uuid,p_name text,p_adult boolean,p_dest text,p_sports text[],p_updates text[],p_consent boolean,p_version text,p_hash text)
returns jsonb language plpgsql security definer set search_path='' as $intake$
declare expiry timestamptz;
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'anon' then return null;end if;
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton and intake_enabled for share;
 if not found then return null;end if;
 if p_name is null or octet_length(p_name)>480 or p_sports is null or cardinality(p_sports)>40 or p_updates is null or cardinality(p_updates)>12 or exists(select 1 from unnest(p_sports||p_updates) as x where x is null or octet_length(x)>80) then return null;end if;
 if hag_private.sms_intake_stage(p_id,p_name,p_adult,p_dest,p_sports,p_updates,p_consent,p_version,p_hash) is distinct from true then return null;end if;
 select expires_at into expiry from hag_private.sms_join_pending where request_id=p_id and destination=p_dest and code_hash=decode(p_hash,'hex') and expires_at>clock_timestamp();
 if expiry is null then return null;end if;
 return jsonb_build_object('expiresAt',expiry);
end$intake$;
revoke all on function public.hag_sms_fixed_intake(uuid,text,boolean,text,text[],text[],boolean,text,text) from public,anon,authenticated,service_role;
-- Read-only administrator acceptance; existing active MFA/passkey session gate.
-- No recipient, credential, queue, SQL argument, message or provider request.
create function hag_private.sms_fixed_acceptance()
returns boolean language plpgsql stable security definer set search_path='' as $accept$
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated' or auth.uid() is null or hag_private.admin_session_state() is distinct from 'authorized' then return false;end if;
 return exists(select 1 from hag_private.sms_fixed_rpc_gate where singleton and not intake_enabled and not machine_enabled)
 and exists(select 1 from hag_private.sms_enrollment_gate where singleton and not enabled)
 and exists(select 1 from hag_private.sms_release_gate where singleton and not enabled)
 and exists(select 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled and not provider_reviewed)
 and exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)
 and (select count(*) from pg_catalog.pg_roles where rolname in ('hag_sms_intake_login','hag_sms_inbound_login','hag_sms_receipts_login','hag_sms_dispatch_login','hag_campaign_sms_login') and not rolcanlogin and rolvaliduntil='2000-01-01 UTC'::timestamptz)=5
 and not pg_catalog.has_function_privilege('anon','public.hag_sms_fixed_intake(uuid,text,boolean,text,text[],text[],boolean,text,text)','EXECUTE')
 and not coalesce(pg_catalog.has_function_privilege('anon',to_regprocedure('public.hag_sms_fixed_machine(text,text,uuid,bigint,text,text)'),'EXECUTE'),false)
 and not exists(select 1 from pg_catalog.pg_stat_activity where usename in ('hag_sms_intake_login','hag_sms_inbound_login','hag_sms_receipts_login','hag_sms_dispatch_login','hag_campaign_sms_login'));
end$accept$;
revoke all on function hag_private.sms_fixed_acceptance() from public,anon,authenticated,service_role;
create function public.hag_sms_fixed_acceptance()
returns boolean language sql stable security invoker set search_path='' as $rpc$
 select hag_private.sms_fixed_acceptance()
$rpc$;
revoke all on function public.hag_sms_fixed_acceptance() from public,anon,authenticated,service_role;
-- Future separate approval: grant EXECUTE on both acceptance functions to authenticated only.
-- Intake stays ungranted and both gates false during non-sending acceptance.
commit;

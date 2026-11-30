-- Dormant Gmail welcome scheduler ONLY. Requires installed signed-welcome release.
-- No extension installation, jobs, credentials, provider calls or activation.
begin;
set local lock_timeout='3s';
set local statement_timeout='60s';
do $guard$
begin
 if to_regclass('hag_private.gmail_worker_nonces') is null
 or to_regprocedure('hag_private.gmail_worker_consume(uuid,bigint)') is null
 or to_regprocedure('hag_private.gmail_worker_sign(text,bigint,uuid)') is null
 or not has_function_privilege('hag_gmail_dispatch','hag_private.gmail_worker_consume(uuid,bigint)','execute')
 or to_regclass('hag_private.gmail_scheduler_state') is not null
 or to_regclass('hag_private.delivery_scheduler_state') is not null
 or exists(select 1 from pg_roles where rolname='hag_gmail_scheduler_job')
 or exists(select 1 from pg_extension where extname in ('pg_cron','pg_net'))
 then raise exception 'Unexpected scheduler baseline';end if;
 if (select count(*) from hag_private.gmail_connection where singleton and not enabled)<>1
 or exists(select 1 from hag_private.gmail_worker_nonces)
 or exists(select 1 from hag_private.subscription_email_outbox)
 or exists(select 1 from hag_private.sms_confirmation_outbox)
 or exists(select 1 from hag_private.campaign_delivery_queue)
 or exists(select 1 from hag_private.sms_enrollment_gate where enabled)
 or exists(select 1 from hag_private.sms_release_gate where enabled)
 or exists(select 1 from hag_private.campaign_channel_gate where enabled or provider_reviewed or daily_units<>0 or monthly_units<>0)
 or exists(select 1 from hag_private.sms_budget_limits where daily_segments<>0 or monthly_segments<>0)
 or exists(select 1 from pg_roles where (rolname like 'hag_campaign_%' or rolname like 'hag_sms_%' or rolname in ('hag_gmail_dispatch_login','hag_subscription_gateway_login')) and rolcanlogin)
 or exists(select 1 from pg_stat_activity where usename like 'hag_%')
 then raise exception 'Expected dormant communications baseline';end if;
end $guard$;
create table hag_private.gmail_scheduler_state(
 singleton boolean primary key default true check(singleton),
 enabled boolean not null default false,
 last_attempt_at timestamptz,
 last_enqueued_at timestamptz,
 last_request_id bigint,
 last_result text check(last_result in ('configuration-unavailable','enqueue-unavailable','enqueued'))
);
insert into hag_private.gmail_scheduler_state(singleton) values(true);
alter table hag_private.gmail_scheduler_state enable row level security;
alter table hag_private.gmail_scheduler_state force row level security;
revoke all on hag_private.gmail_scheduler_state from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_gmail_control,hag_subscription_runtime;
create function hag_private.gmail_scheduler_capacity()
returns boolean language sql stable security invoker set search_path='' as $capacity$
 select exists(select 1 from hag_private.subscription_email_limits l where singleton
 and coalesce((select reserved from hag_private.subscription_email_quota where period='day' and bucket=(statement_timestamp() at time zone 'UTC')::date),0)<l.daily
 and coalesce((select reserved from hag_private.subscription_email_quota where period='month' and bucket=date_trunc('month',statement_timestamp() at time zone 'UTC')::date),0)<l.monthly);
$capacity$;
revoke all on function hag_private.gmail_scheduler_capacity() from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_gmail_control,hag_subscription_runtime;
create function hag_private.gmail_scheduler_tick()
returns text language plpgsql volatile security invoker set search_path='' as $tick$
declare s hag_private.gmail_scheduler_state; at_time timestamptz; k text; n bigint; nonce uuid; epoch bigint; sig text; req_id bigint;
begin
 select * into s from hag_private.gmail_scheduler_state where singleton for update skip locked;
 if not found then return 'busy';end if;
 if not s.enabled then return 'disabled';end if;
 at_time:=clock_timestamp();
 if s.last_attempt_at is not null and s.last_attempt_at>at_time-interval '60 seconds' then return 'throttled';end if;
 if not hag_private.gmail_scheduler_capacity()
 or not exists(select 1 from hag_private.gmail_connection where singleton and enabled and credential is not null)
 or not exists(select 1 from hag_private.subscription_email_outbox where state in ('queued','retry','leased') and (state<>'leased' or lease_until<=at_time) and next_at<=at_time)
 then return 'no-work';end if;
 update hag_private.gmail_scheduler_state set last_attempt_at=at_time where singleton;
 begin
  execute 'select count(*),min(decrypted_secret) from vault.decrypted_secrets where name=$1' into n,k using 'hag_scheduler_welcome_hmac';
  if n=1 and k ~ '^[a-f0-9]{64}$' and (select count(distinct x) from regexp_split_to_table(k,'') as t(x))>=8 then
   nonce:=gen_random_uuid();epoch:=floor(extract(epoch from clock_timestamp()))::bigint;
   sig:=hag_private.gmail_worker_sign(k,epoch,nonce);
  end if;
 exception when others then sig:=null;
 end;
 k:=null;
 if sig is null then
  update hag_private.gmail_scheduler_state set last_result='configuration-unavailable' where singleton;
  return 'configuration-unavailable';
 end if;
 begin
  execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 5000)' into req_id using
   'https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-gmail-worker','{}'::jsonb,
   jsonb_build_object('Content-Type','application/json','x-hag-timestamp',epoch::text,'x-hag-nonce',nonce::text,'x-hag-signature',sig);
  if req_id is null or req_id<=0 then raise exception 'No request identifier';end if;
 exception when others then
  update hag_private.gmail_scheduler_state set last_result='enqueue-unavailable' where singleton;
  return 'enqueue-unavailable';
 end;
 update hag_private.gmail_scheduler_state set last_enqueued_at=clock_timestamp(),last_request_id=req_id,last_result='enqueued' where singleton;
 return 'enqueued';
end $tick$;
revoke all on function hag_private.gmail_scheduler_tick() from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_gmail_control,hag_subscription_runtime;
create function hag_private.gmail_scheduler_nonce_cleanup()
returns integer language plpgsql volatile security invoker set search_path='' as $cleanup$
declare cutoff timestamptz:=clock_timestamp()-interval '24 hours'; n int;
begin
 delete from hag_private.gmail_worker_nonces where nonce in
 (select nonce from hag_private.gmail_worker_nonces where issued_at<cutoff and consumed_at<cutoff order by consumed_at,nonce limit 200 for update skip locked);
 get diagnostics n=row_count;return n;
end $cleanup$;
revoke all on function hag_private.gmail_scheduler_nonce_cleanup() from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_gmail_control,hag_subscription_runtime;
create role hag_gmail_scheduler_job nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls noreplication;
grant usage on schema hag_private to hag_gmail_scheduler_job;
create function hag_private.gmail_scheduler_run()
returns text language plpgsql volatile security definer set search_path='' as $run$
begin
 if session_user<>'hag_gmail_scheduler_job' then return null;end if;
 return hag_private.gmail_scheduler_tick();
end $run$;
revoke all on function hag_private.gmail_scheduler_run() from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_gmail_control,hag_subscription_runtime;
grant execute on function hag_private.gmail_scheduler_run() to hag_gmail_scheduler_job;
-- Owner-only pause; preserve Gmail connection and existing consent.
create function hag_private.gmail_scheduler_pause()
returns boolean language plpgsql volatile security invoker set search_path='' as $pause$
begin
 update hag_private.gmail_scheduler_state set enabled=false where singleton;
 if exists(select 1 from hag_private.gmail_connection where singleton and enabled) then perform hag_private.gmail_disable(false);end if;
 return true;
end $pause$;
revoke all on function hag_private.gmail_scheduler_pause() from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_gmail_control,hag_subscription_runtime,hag_gmail_scheduler_job;
do $post$
begin
 if (select count(*) from hag_private.gmail_scheduler_state where singleton and not enabled and last_attempt_at is null and last_request_id is null)<>1
 or not exists(select 1 from pg_class where oid='hag_private.gmail_scheduler_state'::regclass and relrowsecurity and relforcerowsecurity)
 or not exists(select 1 from pg_roles where rolname='hag_gmail_scheduler_job' and not (rolcanlogin or rolsuper or rolcreaterole or rolcreatedb or rolinherit or rolbypassrls or rolreplication))
 -- PostgreSQL 16+ gives the non-superuser CREATEROLE creator an
 -- administrative membership. Permit only that existing owner boundary;
 -- the session_user proof still rejects SET ROLE impersonation.
 or exists(select 1 from pg_auth_members a where a.member='hag_gmail_scheduler_job'::regrole
 or (a.roleid='hag_gmail_scheduler_job'::regrole and not (a.member=current_user::regrole and a.admin_option)))
 or not has_function_privilege('hag_gmail_scheduler_job','hag_private.gmail_scheduler_run()','execute')
 or exists(select 1 from pg_proc where pronamespace='hag_private'::regnamespace and oid<>'hag_private.gmail_scheduler_run()'::regprocedure and has_function_privilege('hag_gmail_scheduler_job',oid,'execute'))
 or has_table_privilege('hag_gmail_scheduler_job','hag_private.gmail_scheduler_state','select,insert,update,delete')
 or has_table_privilege('hag_gmail_scheduler_job','hag_private.gmail_connection','select,insert,update,delete')
 or exists(select 1 from pg_roles r cross join pg_proc p where r.rolname in ('anon','authenticated','service_role','hag_gmail_control','hag_gmail_dispatch','hag_subscription_runtime') and p.pronamespace='hag_private'::regnamespace and p.proname like 'gmail_scheduler_%' and has_function_privilege(r.oid,p.oid,'execute'))
 or exists(select 1 from hag_private.gmail_connection where enabled)
 then raise exception 'Unsafe dormant scheduler boundary';end if;
end $post$;
commit;

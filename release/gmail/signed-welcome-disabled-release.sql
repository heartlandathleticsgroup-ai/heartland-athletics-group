-- Gmail-only release boundary. No campaign/SMS scheduler, Vault, cron,
-- credentials, connection mutation, public grants or existing function changes.
begin;
set local lock_timeout='3s';
set local statement_timeout='60s';
do $guard$
begin
 if to_regclass('hag_private.gmail_worker_nonces') is not null
 or to_regprocedure('hag_private.gmail_worker_consume(uuid,bigint)') is not null
 or to_regprocedure('hag_private.gmail_worker_sign(text,bigint,uuid)') is not null
 or to_regclass('hag_private.delivery_scheduler_state') is not null
 or exists(select 1 from pg_extension where extname in ('pg_cron','pg_net'))
 then raise exception 'Unexpected signed worker or scheduler baseline';end if;
 if (select count(*) from hag_private.gmail_connection where singleton and not enabled)<>1
 or exists(select 1 from hag_private.subscription_email_outbox)
 or exists(select 1 from hag_private.sms_confirmation_outbox)
 or exists(select 1 from hag_private.campaign_delivery_queue)
 or exists(select 1 from hag_private.sms_enrollment_gate where enabled)
 or exists(select 1 from hag_private.sms_release_gate where enabled)
 or exists(select 1 from hag_private.sms_budget_limits where daily_segments<>0 or monthly_segments<>0)
 or exists(select 1 from hag_private.campaign_channel_gate where enabled or provider_reviewed or daily_units<>0 or monthly_units<>0)
 then raise exception 'Expected dormant delivery baseline';end if;
 if exists(select 1 from pg_roles where (rolname like 'hag_campaign_%' or rolname like 'hag_sms_%' or rolname in ('hag_gmail_dispatch_login','hag_subscription_gateway_login')) and rolcanlogin)
 or exists(select 1 from pg_stat_activity where usename like 'hag_%')
 or (select count(*) from pg_roles where rolname in ('hag_gmail_dispatch','hag_gmail_dispatch_login') and not (rolcanlogin or rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolinherit or rolreplication))<>2
 or not pg_has_role('hag_gmail_dispatch_login','hag_gmail_dispatch','member')
 or pg_has_role('hag_gmail_control_login','hag_gmail_dispatch','member')
 or pg_has_role('hag_gmail_control_login','hag_subscription_runtime','member')
 or has_function_privilege('hag_gmail_control','hag_private.gmail_enable_reviewed(bigint)','execute')
 or has_function_privilege('hag_gmail_dispatch','hag_private.gmail_enable_reviewed(bigint)','execute')
 then raise exception 'Unexpected delivery identity or activation access';end if;
end $guard$;
create table hag_private.gmail_worker_nonces(
 nonce uuid primary key, issued_at timestamptz not null, consumed_at timestamptz not null default clock_timestamp()
);
alter table hag_private.gmail_worker_nonces enable row level security;
alter table hag_private.gmail_worker_nonces force row level security;
revoke all on hag_private.gmail_worker_nonces from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_gmail_control,hag_subscription_runtime;
create function hag_private.gmail_worker_consume(p_nonce uuid,p_epoch bigint)
returns boolean language plpgsql security definer set search_path='' as $$
declare issued timestamptz;
begin
 if p_nonce is null or p_epoch is null or p_epoch not between 1000000000 and 9999999999 then return false;end if;
 issued:=to_timestamp(p_epoch);
 if issued>clock_timestamp()+interval '5 seconds' or issued<clock_timestamp()-interval '60 seconds' or not exists(select 1 from hag_private.gmail_connection where enabled and credential is not null) then return false;end if;
 insert into hag_private.gmail_worker_nonces(nonce,issued_at) values(p_nonce,issued) on conflict do nothing;
 return found;
end$$;
revoke all on function hag_private.gmail_worker_consume(uuid,bigint) from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_gmail_control,hag_subscription_runtime;
-- Pure signer for a future narrowly authorized Vault-backed cron wrapper.
-- No schedule, network or runtime grant.
create function hag_private.gmail_worker_sign(p_key text,p_epoch bigint,p_nonce uuid)
returns text language plpgsql immutable security invoker set search_path='' as $sign$
begin
 if p_key is null or p_key !~ '^[a-f0-9]{64}$' or p_epoch is null or p_epoch not between 1000000000 and 9999999999 or p_nonce is null then return null;end if;
 return encode(extensions.hmac(convert_to('hag-email-worker-v1'||chr(10)||'POST'||chr(10)||'https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-gmail-worker'||chr(10)||p_epoch::text||chr(10)||p_nonce::text,'UTF8'),decode(p_key,'hex'),'sha256'),'hex');
end $sign$;
revoke all on function hag_private.gmail_worker_sign(text,bigint,uuid) from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_gmail_control,hag_subscription_runtime;
do $pre$
begin
 if to_regclass('hag_private.gmail_worker_nonces') is null
 or to_regprocedure('hag_private.gmail_worker_consume(uuid,bigint)') is null
 or to_regprocedure('hag_private.gmail_worker_sign(text,bigint,uuid)') is null
 then raise exception 'Signed worker baseline missing';end if;
 if (select count(*) from hag_private.gmail_connection where singleton and not enabled)<>1
 or exists(select 1 from hag_private.gmail_worker_nonces)
 then raise exception 'Expected disabled welcome worker and empty nonce ledger';end if;
 if (select count(*) from pg_roles where rolname in ('hag_gmail_dispatch','hag_gmail_dispatch_login')
 and not (rolcanlogin or rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolinherit or rolreplication))<>2
 or not pg_has_role('hag_gmail_dispatch_login','hag_gmail_dispatch','member')
 then raise exception 'Unsafe dispatch identities';end if;
 if exists(select 1 from pg_stat_activity where usename in ('hag_gmail_dispatch','hag_gmail_dispatch_login'))
 then raise exception 'Active dispatch session';end if;
 if has_function_privilege('hag_gmail_dispatch','hag_private.gmail_worker_consume(uuid,bigint)','execute')
 then raise exception 'Worker permission already present; do not reapply';end if;
 if not exists(select 1 from pg_class c where c.oid='hag_private.gmail_worker_nonces'::regclass and c.relrowsecurity and c.relforcerowsecurity)
 then raise exception 'Nonce ledger RLS missing';end if;
end $pre$;
grant execute on function hag_private.gmail_worker_consume(uuid,bigint) to hag_gmail_dispatch;
do $post$
begin
 if not has_function_privilege('hag_gmail_dispatch','hag_private.gmail_worker_consume(uuid,bigint)','execute')
 or has_function_privilege('hag_gmail_dispatch_login','hag_private.gmail_worker_consume(uuid,bigint)','execute')
 or has_function_privilege('hag_gmail_dispatch','hag_private.gmail_worker_sign(text,bigint,uuid)','execute')
 or has_function_privilege('hag_gmail_dispatch','hag_private.gmail_enable_reviewed(bigint)','execute')
 or has_table_privilege('hag_gmail_dispatch','hag_private.gmail_worker_nonces','select,insert,update,delete,truncate,references,trigger')
 or exists(select 1 from pg_roles where rolname in ('anon','authenticated','service_role','hag_gmail_control','hag_subscription_runtime','hag_gmail_release_operator','hag_email_worker','hag_subscription_maintenance')
 and has_function_privilege(oid,'hag_private.gmail_worker_consume(uuid,bigint)','execute'))
 or exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid='hag_private.gmail_worker_consume(uuid,bigint)'::regprocedure and a.grantee=0 and a.privilege_type='EXECUTE')
 or exists(select 1 from hag_private.gmail_connection where enabled)
 or exists(select 1 from pg_roles where rolname in ('hag_gmail_dispatch','hag_gmail_dispatch_login') and rolcanlogin)
 then raise exception 'Unsafe worker permission boundary';end if;
end $post$;
commit;

begin;
create extension if not exists pg_cron with schema pg_catalog;
create extension if not exists pg_net with schema extensions;
create table hag_private.gmail_native_schedule (
 singleton boolean primary key default true check(singleton), enabled boolean not null default false,
 proof_hash bytea, nonce uuid, expires_at timestamptz, last_issued_at timestamptz,
 last_verified_at timestamptz, last_completed_at timestamptz,
 last_status integer check(last_status in (200,409,503)), request_id bigint,
 tick_count bigint not null default 0, verification_count bigint not null default 0, completion_count bigint not null default 0
);
alter table hag_private.gmail_native_schedule enable row level security;
revoke all on hag_private.gmail_native_schedule from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_subscription_runtime,hag_gmail_dispatch_login,hag_subscription_gateway_login;
insert into hag_private.gmail_native_schedule(singleton) values(true);
create function hag_private.gmail_native_tick() returns text language plpgsql security definer set search_path='' as $$
declare s hag_private.gmail_native_schedule; n uuid; proof text; t timestamptz:=clock_timestamp(); rid bigint;
begin
 select * into s from hag_private.gmail_native_schedule where singleton for update skip locked;
 if not found or not s.enabled or t>='2026-12-08T17:00:00Z'::timestamptz then return 'disabled';end if;
 if not exists(select 1 from hag_private.gmail_scheduler_state where singleton and enabled)
 or not exists(select 1 from hag_private.gmail_connection where singleton and enabled and credential is not null) then return 'disabled';end if;
 if s.last_issued_at>t-interval '55 seconds' then return 'throttled';end if;
 n:=gen_random_uuid();proof:=encode(extensions.gen_random_bytes(32),'hex');
 update hag_private.gmail_native_schedule set nonce=n,proof_hash=extensions.digest(proof,'sha256'),expires_at=t+interval '45 seconds',last_issued_at=t,tick_count=tick_count+1 where singleton;
 select net.http_post(url:='https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-gmail-worker',body:='{}'::jsonb,
 headers:=jsonb_build_object('Content-Type','application/json','x-hag-native-nonce',n::text,'x-hag-native-proof',proof),timeout_milliseconds:=15000) into rid;
 if rid is null or rid<=0 then raise exception 'Native scheduler request unavailable';end if;
 update hag_private.gmail_native_schedule set request_id=rid where singleton;
 return 'enqueued';
end $$;
create function hag_private.gmail_native_redeem(p_nonce uuid,p_proof text) returns boolean language plpgsql security definer set search_path='' as $$
begin
 if p_nonce is null or p_proof is null or p_proof !~ '^[a-f0-9]{64}$' then return false;end if;
 update hag_private.gmail_native_schedule set proof_hash=null,last_verified_at=clock_timestamp(),verification_count=verification_count+1
 where singleton and enabled and nonce=p_nonce and expires_at>clock_timestamp() and proof_hash=extensions.digest(p_proof,'sha256')
 and clock_timestamp()<'2026-12-08T17:00:00Z'::timestamptz
 and exists(select 1 from hag_private.gmail_scheduler_state where singleton and enabled);
 return found;
end $$;
create function hag_private.gmail_native_complete(p_nonce uuid,p_status integer) returns boolean language plpgsql security definer set search_path='' as $$
begin
 if p_status is null or p_status not in (200,409,503) then return false;end if;
 update hag_private.gmail_native_schedule set last_completed_at=clock_timestamp(),last_status=p_status,completion_count=completion_count+1,nonce=null
 where singleton and enabled and nonce=p_nonce and proof_hash is null and last_verified_at>=last_issued_at and expires_at+interval '30 seconds'>clock_timestamp();
 return found;
end $$;
create function hag_private.gmail_native_ready() returns boolean language sql stable security definer set search_path='' as $$
 select coalesce((select enabled and last_status in (200,409) and last_completed_at>statement_timestamp()-interval '3 minutes' and last_completed_at<=statement_timestamp() from hag_private.gmail_native_schedule where singleton),false)
 and statement_timestamp()<'2026-12-08T17:00:00Z'::timestamptz
 and exists(select 1 from hag_private.gmail_scheduler_state where singleton and enabled)
 and exists(select 1 from hag_private.gmail_connection where singleton and enabled and credential is not null)
$$;
revoke all on function hag_private.gmail_native_tick(),hag_private.gmail_native_redeem(uuid,text),hag_private.gmail_native_complete(uuid,integer),hag_private.gmail_native_ready() from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_subscription_runtime,hag_gmail_dispatch_login,hag_subscription_gateway_login;
grant execute on function hag_private.gmail_native_redeem(uuid,text),hag_private.gmail_native_complete(uuid,integer) to hag_gmail_dispatch;
grant execute on function hag_private.gmail_native_ready() to hag_subscription_runtime;
commit;
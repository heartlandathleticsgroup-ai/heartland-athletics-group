begin;
-- Separate campaign wake lane: no reusable bearer, Gmail token or signing key crosses pg_net.
create table hag_private.email_campaign_native_wake(
 singleton boolean primary key default true check(singleton),
 nonce uuid,proof_hash bytea,expires_at timestamptz,last_issued_at timestamptz,
 last_verified_at timestamptz,last_completed_at timestamptz,last_status integer check(last_status in (204,503)),
 request_id bigint,tick_count bigint not null default 0,verification_count bigint not null default 0,completion_count bigint not null default 0
);
insert into hag_private.email_campaign_native_wake(singleton) values(true);
alter table hag_private.email_campaign_native_wake enable row level security;
revoke all on hag_private.email_campaign_native_wake from public,anon,authenticated,service_role,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts,hag_gmail_dispatch,hag_subscription_runtime;
create function hag_private.email_campaign_native_tick() returns text
language plpgsql set search_path='' as $$
declare s hag_private.email_campaign_native_wake;t timestamptz:=clock_timestamp();n uuid;proof text;rid bigint;staged text;
begin
 if not pg_catalog.pg_try_advisory_xact_lock(pg_catalog.hashtextextended('hag-email-campaign-execution',0)) then return 'busy';end if;
 if not exists(select 1 from hag_private.email_campaign_execution_gate where singleton and enabled) then return 'disabled';end if;
 if hag_private.campaign_channel_ready('email') is distinct from true or hag_private.gmail_native_ready() is distinct from true then return 'provider-not-ready';end if;
 select * into s from hag_private.email_campaign_native_wake where singleton for update skip locked;
 if not found then return 'busy';end if;
 if s.last_issued_at>t-interval '55 seconds' or (s.nonce is not null and s.expires_at+interval '30 seconds'>t) then return 'throttled';end if;
 staged:=hag_private.email_campaign_execution_tick();
 if staged in ('disabled','provider-not-ready','busy') then return staged;end if;
 if not exists(select 1 from hag_private.campaign_delivery_queue q join hag_private.campaign_send_authorization a on a.review_id=q.review_id
 where q.channel='email' and q.state='queued' and q.expires_at>clock_timestamp() and a.channel='email' and a.authorized and a.max_units>0 and a.expires_at>clock_timestamp()) then return 'empty';end if;
 n:=gen_random_uuid();proof:=encode(extensions.gen_random_bytes(32),'hex');t:=clock_timestamp();
 update hag_private.email_campaign_native_wake set nonce=n,proof_hash=extensions.digest(proof,'sha256'),expires_at=t+interval '45 seconds',last_issued_at=t,tick_count=tick_count+1 where singleton;
 select net.http_post(url:='https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-campaign-email',body:='{}'::jsonb,
 headers:=jsonb_build_object('Content-Type','application/json','x-hag-campaign-native-nonce',n::text,'x-hag-campaign-native-proof',proof),timeout_milliseconds:=15000) into rid;
 if rid is null or rid<=0 then raise exception 'Native campaign wake unavailable';end if;
 update hag_private.email_campaign_native_wake set request_id=rid where singleton;
 return 'enqueued';
end $$;
create function hag_private.email_campaign_native_redeem(p_nonce uuid,p_proof text) returns boolean
language plpgsql security definer set search_path='' as $$
begin
 if session_user<>'hag_campaign_email_login' or not pg_catalog.pg_has_role(session_user,'hag_campaign_email','MEMBER') then return false;end if;
 if p_nonce is null or p_proof is null or p_proof !~ '^[a-f0-9]{64}$' then return false;end if;
 update hag_private.email_campaign_native_wake set proof_hash=null,last_verified_at=clock_timestamp(),verification_count=verification_count+1
 where singleton and nonce=p_nonce and expires_at>clock_timestamp() and proof_hash=extensions.digest(p_proof,'sha256')
 and exists(select 1 from hag_private.email_campaign_execution_gate where singleton and enabled)
 and hag_private.campaign_channel_ready('email') and hag_private.gmail_native_ready();
 return found;
end $$;
create function hag_private.email_campaign_native_complete(p_nonce uuid,p_status integer) returns boolean
language plpgsql security definer set search_path='' as $$
begin
 if session_user<>'hag_campaign_email_login' or not pg_catalog.pg_has_role(session_user,'hag_campaign_email','MEMBER') then return false;end if;
 if p_nonce is null or p_status is null or p_status not in (204,503) then return false;end if;
 update hag_private.email_campaign_native_wake set nonce=null,proof_hash=null,last_completed_at=clock_timestamp(),last_status=p_status,completion_count=completion_count+1
 where singleton and nonce=p_nonce and proof_hash is null and last_verified_at>=last_issued_at and expires_at+interval '30 seconds'>clock_timestamp();
 return found;
end $$;
revoke all on function hag_private.email_campaign_native_tick(),hag_private.email_campaign_native_redeem(uuid,text),hag_private.email_campaign_native_complete(uuid,integer) from public,anon,authenticated,service_role,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts,hag_gmail_dispatch,hag_subscription_runtime;
grant execute on function hag_private.email_campaign_native_redeem(uuid,text),hag_private.email_campaign_native_complete(uuid,integer) to hag_campaign_email;
-- No cron job, enabled execution gate, permit, or provider authorization is created.
commit;

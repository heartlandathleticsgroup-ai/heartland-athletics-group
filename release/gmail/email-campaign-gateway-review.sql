begin;
-- Existing public anonymous JWT only. Never insert a service-role/user JWT or private signing key.
alter table hag_private.email_campaign_native_wake add column gateway_anon_jwt text;
create function hag_private.email_campaign_gateway_jwt_valid(p_jwt text) returns boolean
language plpgsql stable set search_path='' as $$
declare part text;claims jsonb;header jsonb;
begin
 if p_jwt is null or length(p_jwt)>2048 or p_jwt !~ '^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$' then return false;end if;
 part:=translate(split_part(p_jwt,'.',1),'-_','+/');header:=convert_from(decode(part||repeat('=',(4-length(part)%4)%4),'base64'),'UTF8')::jsonb;
 part:=translate(split_part(p_jwt,'.',2),'-_','+/');claims:=convert_from(decode(part||repeat('=',(4-length(part)%4)%4),'base64'),'UTF8')::jsonb;
 return coalesce(header->>'alg'='HS256' and claims->>'role'='anon' and claims->>'ref'='unrqbfngcgvqnytxbtgj' and claims->>'iss'='supabase' and (claims->>'exp')::numeric>extract(epoch from statement_timestamp())+60,false);
exception when others then return false;
end $$;
revoke all on function hag_private.email_campaign_gateway_jwt_valid(text) from public,anon,authenticated,service_role,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts,hag_gmail_dispatch,hag_subscription_runtime;
create or replace function hag_private.email_campaign_native_tick() returns text
language plpgsql set search_path='' as $$
declare s hag_private.email_campaign_native_wake;t timestamptz:=clock_timestamp();n uuid;proof text;rid bigint;staged text;
begin
 if not pg_catalog.pg_try_advisory_xact_lock(pg_catalog.hashtextextended('hag-email-campaign-execution',0)) then return 'busy';end if;
 if not exists(select 1 from hag_private.email_campaign_execution_gate where singleton and enabled) then return 'disabled';end if;
 if hag_private.campaign_channel_ready('email') is distinct from true or hag_private.gmail_native_ready() is distinct from true then return 'provider-not-ready';end if;
 select * into s from hag_private.email_campaign_native_wake where singleton for update skip locked;
 if not found then return 'busy';end if;
 if hag_private.email_campaign_gateway_jwt_valid(s.gateway_anon_jwt) is distinct from true or clock_timestamp()>='2026-12-08T17:00:00Z'::timestamptz then return 'gateway-not-ready';end if;
 if s.last_issued_at>t-interval '55 seconds' or (s.nonce is not null and s.expires_at+interval '30 seconds'>t) then return 'throttled';end if;
 staged:=hag_private.email_campaign_execution_tick();
 if staged in ('disabled','provider-not-ready','busy') then return staged;end if;
 if not exists(select 1 from hag_private.campaign_delivery_queue q join hag_private.campaign_send_authorization a on a.review_id=q.review_id
 where q.channel='email' and q.state='queued' and q.expires_at>clock_timestamp() and a.channel='email' and a.authorized and a.max_units>0 and a.expires_at>clock_timestamp()) then return 'empty';end if;
 n:=gen_random_uuid();proof:=encode(extensions.gen_random_bytes(32),'hex');t:=clock_timestamp();
 update hag_private.email_campaign_native_wake set nonce=n,proof_hash=extensions.digest(proof,'sha256'),expires_at=t+interval '45 seconds',last_issued_at=t,tick_count=tick_count+1 where singleton;
 select net.http_post(url:='https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-campaign-email',body:='{}'::jsonb,
 headers:=jsonb_build_object('Content-Type','application/json','Authorization','Bearer '||s.gateway_anon_jwt,'x-hag-campaign-native-nonce',n::text,'x-hag-campaign-native-proof',proof),timeout_milliseconds:=15000) into rid;
 if rid is null or rid<=0 then raise exception 'Native campaign wake unavailable';end if;
 update hag_private.email_campaign_native_wake set request_id=rid where singleton;
 return 'enqueued';
end $$;

-- Keep the admin readiness check fail-closed if the public gateway config is absent or invalid.
create or replace function hag_private.email_campaign_admin_readiness() returns jsonb
language sql stable set search_path='' as $$
 select jsonb_build_object(
 'ready',coalesce(g.enabled,false) and hag_private.campaign_channel_ready('email') is true and hag_private.gmail_native_ready() is true
 and coalesce(s.approved and s.expires_at>statement_timestamp() and s.reviewed_scope='https://www.googleapis.com/auth/gmail.send' and s.generation=c.generation and c.enabled and c.credential is not null,false)
 and (select count(*)=2 from pg_catalog.pg_roles where rolname in ('hag_campaign_email_login','hag_campaign_broker_login') and rolcanlogin and not (rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolinherit or rolreplication) and (rolvaliduntil is null or rolvaliduntil>statement_timestamp()))
 and exists(select 1 from cron.job where jobname='hag-email-campaign-native' and active and command='select hag_private.email_campaign_native_tick();')
 and exists(select 1 from hag_private.email_campaign_native_wake w where w.singleton and hag_private.email_campaign_gateway_jwt_valid(w.gateway_anon_jwt))
 and statement_timestamp()<'2026-12-08T17:00:00Z'::timestamptz,
 'releaseEnabled',coalesce(g.enabled,false),
 'channelEnabled',coalesce(k.enabled,false),
 'dailyLimit',least(coalesce(k.daily_units,0),coalesce(l.daily,0)),
 'monthlyLimit',least(coalesce(k.monthly_units,0),coalesce(l.monthly,0)),
 'expiresAt',case when s.approved then least(s.expires_at,'2026-12-08T17:00:00Z'::timestamptz) else null end)
 from hag_private.email_campaign_execution_gate g
 left join hag_private.campaign_channel_gate k on k.channel='email'
 left join hag_private.subscription_email_limits l on l.singleton
 left join hag_private.campaign_email_sender_review s on s.singleton
 left join hag_private.gmail_connection c on c.singleton
 where g.singleton
$$;
commit;

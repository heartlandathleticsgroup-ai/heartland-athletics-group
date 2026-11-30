-- Review only. No extension installation, cron job, secret storage, runtime grant or network call.
begin;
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
-- Review-only request envelope: fixed destination, lane-specific domain,
-- short-lived proof, no bearer credential, arbitrary URL, Vault read or network.
-- Caller must supply a separately provisioned lane key; no scheduler is installed.
create function hag_private.delivery_scheduler_envelope(p_lane text,p_key text,p_epoch bigint,p_nonce uuid)
returns jsonb language plpgsql immutable security invoker set search_path='' as $envelope$
declare route text; domain text; target text; signature text;
begin
 case p_lane
  when 'welcome' then route:='hag-gmail-worker';domain:='hag-email-worker-v1';
  when 'ack' then route:='hag-sms-worker';domain:='hag-sms-worker-v1';
  when 'campaign-email' then route:='hag-campaign-email';domain:='hag-campaign-email-v1';
  when 'campaign-sms' then route:='hag-campaign-sms';domain:='hag-campaign-sms-v1';
  else return null;
 end case;
 if p_key is null or p_key !~ '^[a-f0-9]{64}$'
 or (select count(distinct x) from regexp_split_to_table(p_key,'') as t(x))<8
 or p_epoch is null or p_epoch not between 1000000000 and 9999999999
 or p_nonce is null or p_nonce::text !~ '^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$'
 then return null;end if;
 target:='https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/'||route;
 signature:=encode(extensions.hmac(convert_to(domain||chr(10)||'POST'||chr(10)||target||chr(10)||p_epoch::text||chr(10)||p_nonce::text,'UTF8'),decode(p_key,'hex'),'sha256'),'hex');
 return jsonb_build_object('url',target,'method','POST','headers',jsonb_build_object('Content-Type','application/json','x-hag-timestamp',p_epoch::text,'x-hag-nonce',p_nonce::text,'x-hag-signature',signature),'body','{}'::jsonb);
end $envelope$;
revoke all on function hag_private.delivery_scheduler_envelope(text,text,bigint,uuid) from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_gmail_control,hag_subscription_runtime;

-- Owner-only, bounded cleanup for welcome/campaign nonce ledgers. Existing
-- SMS maintenance owns the acknowledgment ledger; do not change it.
-- Retain 24h (well beyond 60s proof lifetime) and never delete a recent
-- consumption even if its supplied issue time was old. No schedule or grant.
create function hag_private.delivery_scheduler_nonce_cleanup()
returns jsonb language plpgsql volatile security invoker set search_path='' as $cleanup$
declare cutoff timestamptz:=clock_timestamp()-interval '24 hours'; welcome_count int; campaign_count int;
begin
 delete from hag_private.gmail_worker_nonces where nonce in
 (select nonce from hag_private.gmail_worker_nonces where issued_at<cutoff and consumed_at<cutoff order by consumed_at,nonce limit 200 for update skip locked);
 get diagnostics welcome_count=row_count;
 delete from hag_private.campaign_worker_nonces where (channel,nonce) in
 (select channel,nonce from hag_private.campaign_worker_nonces where issued_at<cutoff order by issued_at,channel,nonce limit 200 for update skip locked);
 get diagnostics campaign_count=row_count;
 return jsonb_build_object('welcome',welcome_count,'campaign',campaign_count);
end $cleanup$;
revoke all on function hag_private.delivery_scheduler_nonce_cleanup() from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_gmail_control,hag_subscription_runtime;
commit;

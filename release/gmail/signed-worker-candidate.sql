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

-- Draft-only owner scheduler. Four fixed lanes; no grants, extension creation,
-- job registration, secret provisioning or gateway change. All rows default off.
create table hag_private.delivery_scheduler_state(
 lane text primary key check(lane in ('welcome','ack','campaign-email','campaign-sms')),
 enabled boolean not null default false,
 last_attempt_at timestamptz,
 last_enqueued_at timestamptz,
 last_request_id bigint,
 last_result text check(last_result in ('configuration-unavailable','enqueue-unavailable','enqueued'))
);
insert into hag_private.delivery_scheduler_state(lane) values('welcome'),('ack'),('campaign-email'),('campaign-sms');
alter table hag_private.delivery_scheduler_state enable row level security;
alter table hag_private.delivery_scheduler_state force row level security;
revoke all on hag_private.delivery_scheduler_state from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_gmail_control,hag_subscription_runtime,hag_campaign_email,hag_campaign_sms,hag_sms_dispatch;

-- Non-reserving quota snapshot. Worker reservations remain authoritative.
-- Match the existing UTC Gmail and Chicago SMS/campaign quota buckets.
create function hag_private.delivery_scheduler_capacity(p_lane text)
returns boolean language plpgsql stable security invoker set search_path='' as $capacity$
declare d date; mo date; units_needed integer; channel_name text;
begin
 if p_lane in ('welcome','campaign-email') then
  d:=(statement_timestamp() at time zone 'UTC')::date;mo:=date_trunc('month',d::timestamp)::date;
  if not exists(select 1 from hag_private.subscription_email_limits l where singleton
   and coalesce((select reserved from hag_private.subscription_email_quota where period='day' and bucket=d),0)<l.daily
   and coalesce((select reserved from hag_private.subscription_email_quota where period='month' and bucket=mo),0)<l.monthly) then return false;end if;
 elsif p_lane in ('ack','campaign-sms') then
  units_needed:=case p_lane when 'ack' then 2 else 10 end;
  d:=(statement_timestamp() at time zone 'America/Chicago')::date;mo:=date_trunc('month',d::timestamp)::date;
  if not exists(select 1 from hag_private.sms_budget_limits l where singleton
   and coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_day=d),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_day=d),0)+units_needed<=l.daily_segments
   and coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_month=mo),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_month=mo),0)+units_needed<=l.monthly_segments) then return false;end if;
 else return false;
 end if;
 if p_lane in ('campaign-email','campaign-sms') then
  channel_name:=case p_lane when 'campaign-email' then 'email' else 'sms' end;
  units_needed:=case channel_name when 'email' then 1 else 10 end;
  d:=(statement_timestamp() at time zone 'America/Chicago')::date;mo:=date_trunc('month',d::timestamp)::date;
  return exists(select 1 from hag_private.campaign_channel_gate g where channel=channel_name and enabled and provider_reviewed
   and coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel=channel_name and local_day=d),0)+units_needed<=g.daily_units
   and coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel=channel_name and local_month=mo),0)+units_needed<=g.monthly_units);
 end if;
 return true;
end $capacity$;
revoke all on function hag_private.delivery_scheduler_capacity(text) from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_gmail_control,hag_subscription_runtime,hag_campaign_email,hag_campaign_sms,hag_sms_dispatch;

-- Scheduler readiness is only a prefilter; the actual delivery worker must
-- independently recheck consent, quota, sender generation and final send gates.
create function hag_private.delivery_scheduler_has_work(p_lane text)
returns boolean language plpgsql volatile security invoker set search_path='' as $work$
begin
 if not hag_private.delivery_scheduler_capacity(p_lane) then return false;end if;
 case p_lane
 when 'welcome' then
  return exists(select 1 from hag_private.gmail_connection where singleton and enabled and credential is not null)
  and exists(select 1 from hag_private.subscription_email_outbox where state in ('queued','retry','leased')
   and (state<>'leased' or lease_until<=clock_timestamp()) and next_at<=clock_timestamp());
 when 'ack' then
  return exists(select 1 from hag_private.sms_release_gate where singleton and enabled)
  and exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments>=2 and monthly_segments>=2)
  and exists(select 1 from hag_private.sms_confirmation_outbox q
   where q.state='queued' and q.expires_at>clock_timestamp() and hag_private.sms_quiet_allowed(q.method_id,clock_timestamp()));
 when 'campaign-email','campaign-sms' then
  return hag_private.campaign_channel_ready(case p_lane when 'campaign-email' then 'email' else 'sms' end)
  and exists(select 1 from hag_private.campaign_delivery_queue q join hag_private.campaign_send_authorization a on a.review_id=q.review_id
   where q.channel=case p_lane when 'campaign-email' then 'email' else 'sms' end
   and q.state='queued' and q.expires_at>clock_timestamp() and a.authorized and a.expires_at>clock_timestamp() and a.max_units>=case q.channel when 'sms' then 10 else 1 end+coalesce((select sum(units) from hag_private.campaign_unit_reservations where review_id=q.review_id),0)
   and hag_private.sport_approved_review_eligible(q.review_id,q.method_id)
   and (q.channel='email' or hag_private.sms_quiet_allowed(q.method_id,clock_timestamp())));
 else return false;
 end case;
end $work$;
revoke all on function hag_private.delivery_scheduler_has_work(text) from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_gmail_control,hag_subscription_runtime,hag_campaign_email,hag_campaign_sms,hag_sms_dispatch;

-- Actual pg_net adapter, exercised only with a disposable SQL test double.
-- No owner/service-role bearer in HTTP headers. Locked hosted JWT gateway
-- remains incompatible until a separately approved HMAC-only worker release.
-- The scheduler is owner-only; never grant it to public or runtime roles.
create function hag_private.delivery_scheduler_tick(p_lane text)
returns text language plpgsql volatile security invoker set search_path='' as $tick$
declare s hag_private.delivery_scheduler_state; at_time timestamptz; key_name text; signing_key text; n bigint; envelope jsonb; req_id bigint;
begin
 case p_lane
  when 'welcome' then key_name:='hag_scheduler_welcome_hmac';
  when 'ack' then key_name:='hag_scheduler_ack_hmac';
  when 'campaign-email' then key_name:='hag_scheduler_campaign_email_hmac';
  when 'campaign-sms' then key_name:='hag_scheduler_campaign_sms_hmac';
  else return 'invalid-lane';
 end case;
 select * into s from hag_private.delivery_scheduler_state where lane=p_lane for update skip locked;
 if not found then return 'busy';end if;
 if not s.enabled then return 'disabled';end if;
 at_time:=clock_timestamp();
 if s.last_attempt_at is not null and s.last_attempt_at>at_time-interval '60 seconds' then return 'throttled';end if;
 if not hag_private.delivery_scheduler_has_work(p_lane) then return 'no-work';end if;
 update hag_private.delivery_scheduler_state set last_attempt_at=at_time where lane=p_lane;
 -- Use only the named lane secret; never read SMS keys for email scheduling.
 -- Dynamic fixed statements allow installation review without these extensions.
 begin
  execute 'select count(*),min(decrypted_secret) from vault.decrypted_secrets where name=$1' into n,signing_key using key_name;
  if n=1 then
   envelope:=hag_private.delivery_scheduler_envelope(p_lane,signing_key,floor(extract(epoch from clock_timestamp()))::bigint,gen_random_uuid());
  end if;
 exception when others then envelope:=null;
 end;
 signing_key:=null;
 if envelope is null then
  update hag_private.delivery_scheduler_state set last_result='configuration-unavailable' where lane=p_lane;
  return 'configuration-unavailable';
 end if;
 begin
  execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 5000)' into req_id using envelope->>'url',envelope->'body',envelope->'headers';
  if req_id is null or req_id<=0 then raise exception 'No request identifier';end if;
 exception when others then
  update hag_private.delivery_scheduler_state set last_result='enqueue-unavailable' where lane=p_lane;
  return 'enqueue-unavailable';
 end;
 update hag_private.delivery_scheduler_state set last_enqueued_at=clock_timestamp(),last_request_id=req_id,last_result='enqueued' where lane=p_lane;
 return 'enqueued';
end $tick$;
revoke all on function hag_private.delivery_scheduler_tick(text) from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_gmail_control,hag_subscription_runtime,hag_campaign_email,hag_campaign_sms,hag_sms_dispatch;

-- Owner-only aggregate operations snapshot. No recipient identifiers, message
-- text, credentials, request IDs or raw provider errors; no queue mutations.
-- Gmail acceptance is deliberately not labelled delivery.
create function hag_private.delivery_scheduler_health()
returns jsonb language sql stable security invoker set search_path='' as $health$
 select jsonb_build_object(
 'scheduler',(select jsonb_object_agg(lane,jsonb_build_object('enabled',enabled,'lastAttempt',last_attempt_at,'lastEnqueued',last_enqueued_at,'lastResult',last_result,'capacity',hag_private.delivery_scheduler_capacity(lane))) from hag_private.delivery_scheduler_state),
 'welcome',jsonb_build_object(
  'pending',(select count(*) from hag_private.subscription_email_outbox where state in ('queued','retry','leased')),
  'expiredPending',(select count(*) from hag_private.subscription_email_outbox where state in ('queued','retry','leased') and deadline<=statement_timestamp()),
  'staleLease',(select count(*) from hag_private.subscription_email_outbox where state='leased' and lease_until<=statement_timestamp()),
  'acceptedNotDelivered',(select count(*) from hag_private.gmail_dispatch_receipt where outcome='accepted-not-delivered'),
  'openHold',(select count(*) from hag_private.gmail_dispatch_receipt where outcome='ambiguous-hold-no-resend' and reviewed_at is null),
  'stalledHold',(select count(*) from hag_private.gmail_dispatch_receipt where outcome='ambiguous-hold-no-resend' and reviewed_at is null and finished_at is null and created_at<=statement_timestamp()-interval '1 minute'),
  'reviewRequired',(select count(*) from hag_private.gmail_dispatch_receipt where outcome in ('authorization-required','hold-quota-or-policy-review','permanent-or-configuration-review'))),
 'ack',jsonb_build_object(
  'pending',(select count(*) from hag_private.sms_confirmation_outbox where state in ('queued','reserved')),
  'expiredPending',(select count(*) from hag_private.sms_confirmation_outbox where state in ('queued','reserved') and expires_at<=statement_timestamp()),
  'stalledReservation',(select count(*) from hag_private.sms_confirmation_outbox where state='reserved' and reserved_at<=statement_timestamp()-interval '1 minute'),
  'held',(select count(*) from hag_private.sms_confirmation_outbox where state='held'),
  'providerAccepted',(select count(*) from hag_private.sms_confirmation_outbox where state='accepted'),
  'delivered',(select count(*) from hag_private.sms_delivery_state where status='delivered'),
  'failed',(select count(*) from hag_private.sms_delivery_state where status in ('undelivered','failed','canceled')),
  'reviewRequired',(select count(*) from hag_private.sms_delivery_state where review_required)),
 'campaign',(select jsonb_object_agg(channel,metrics) from (
  select g.channel,jsonb_build_object(
   'pending',count(q.ticket) filter(where q.state in ('queued','reserved','started')),
   'expiredPending',count(q.ticket) filter(where q.state in ('queued','reserved','started') and q.expires_at<=statement_timestamp()),
   'stalled',count(q.ticket) filter(where (q.state='reserved' and q.reserved_at<=statement_timestamp()-interval '1 minute') or (q.state='started' and q.started_at<=statement_timestamp()-interval '1 minute')),
   'held',count(q.ticket) filter(where q.state='held'),
   'providerAccepted',count(q.ticket) filter(where q.state='accepted'),
   'delivered',count(q.ticket) filter(where q.delivery_status='delivered'),
   'failed',count(q.ticket) filter(where q.delivery_status in ('undelivered','failed','canceled')),
   'reviewRequired',count(q.ticket) filter(where q.review_required)) as metrics
  from hag_private.campaign_channel_gate g left join hag_private.campaign_delivery_queue q on q.channel=g.channel group by g.channel
 ) s)
 );
$health$;
revoke all on function hag_private.delivery_scheduler_health() from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_gmail_control,hag_subscription_runtime,hag_campaign_email,hag_campaign_sms,hag_sms_dispatch;

-- Separate dormant scheduler identity. No membership, login, credential,
-- cron registration or extension privileges. Only a fixed no-argument
-- entrypoint is callable by the future scheduler session.
create role hag_delivery_scheduler_job nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls noreplication;
grant usage on schema hag_private to hag_delivery_scheduler_job;
create function hag_private.delivery_scheduler_run()
returns jsonb language plpgsql volatile security definer set search_path='' as $run$
declare lane_name text; result jsonb:='{}'::jsonb;
begin
 if session_user<>'hag_delivery_scheduler_job' then return null;end if;
 -- Avoid holding multiple lane locks in a different order. Each tick has
 -- its own categorical outcome; the caller cannot supply a lane or URL.
 foreach lane_name in array array['welcome','ack','campaign-email','campaign-sms'] loop
  result:=result||jsonb_build_object(lane_name,hag_private.delivery_scheduler_tick(lane_name));
 end loop;
 return result;
end $run$;
revoke all on function hag_private.delivery_scheduler_run() from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_gmail_control,hag_subscription_runtime,hag_campaign_email,hag_campaign_sms,hag_sms_dispatch;
grant execute on function hag_private.delivery_scheduler_run() to hag_delivery_scheduler_job;

-- Owner-only emergency delivery pause; retains consent, suppression, queues,
-- credentials and receipts. Not a disconnect, no provider call. A previously
-- authorized external request may still finish; no claim of recall.
create function hag_private.delivery_emergency_pause(p_channel text)
returns boolean language plpgsql volatile security invoker set search_path='' as $pause$
begin
 if p_channel is null or p_channel not in ('email','sms','all') then return false;end if;
 -- Same lane ordering as scheduler run, then existing delivery gates.
 perform 1 from hag_private.delivery_scheduler_state where lane in ('welcome','ack','campaign-email','campaign-sms') order by case lane when 'welcome' then 1 when 'ack' then 2 when 'campaign-email' then 3 else 4 end for update;
 if p_channel in ('email','all') then
  update hag_private.delivery_scheduler_state set enabled=false where lane in ('welcome','campaign-email');
  update hag_private.campaign_channel_gate set enabled=false where channel='email';
  update hag_private.campaign_send_authorization set authorized=false where channel='email' and authorized;
  if exists(select 1 from hag_private.gmail_connection where singleton and enabled) then
   perform hag_private.gmail_disable(false);
  end if;
 end if;
 if p_channel in ('sms','all') then
  update hag_private.delivery_scheduler_state set enabled=false where lane in ('ack','campaign-sms');
  update hag_private.campaign_channel_gate set enabled=false where channel='sms';
  update hag_private.campaign_send_authorization set authorized=false where channel='sms' and authorized;
  update hag_private.sms_release_gate set enabled=false where singleton;
 end if;
 return true;
end $pause$;
revoke all on function hag_private.delivery_emergency_pause(text) from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_gmail_control,hag_subscription_runtime,hag_campaign_email,hag_campaign_sms,hag_sms_dispatch,hag_delivery_scheduler_job;
commit;

-- Isolated review only. No production enablement.
begin;
create temporary table sms_yes_test_init (id integer);
create temp table sms_join_pending as select * from hag_private.sms_join_pending with no data;
create temp table sms_signup_key as select true singleton,extensions.gen_random_bytes(32) secret;
create temp table sms_provider_blocks(destination text);
create temp table sms_provider_events(message_sid text);
create function pg_temp.sms_inbound_event(s text,d text,k text,t text,r text) returns boolean language plpgsql as $$begin
 if k<>'join' or not exists(select from pg_temp.sms_join_pending where destination=d and code_hash=extensions.digest(t,'sha256')) then raise exception 'unbound';end if;
 insert into pg_temp.sms_provider_events values(s);delete from pg_temp.sms_join_pending where destination=d;return true;end $$;
set local search_path='';
create temporary table pg_temp.sms_yes_prompt(
 request_id uuid primary key, ticket uuid unique default gen_random_uuid(),
 state text not null default 'queued' check(state in ('queued','claimed','started','accepted','held','blocked')),
 claimed_at timestamptz,started_at timestamptz,receipt text unique,reply_sid text unique,
 local_day date,local_month date, segments int not null default 2 check(segments=2));
alter table pg_temp.sms_yes_prompt enable row level security;
revoke all on pg_temp.sms_yes_prompt from public,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION pg_temp.sms_budget_room_at(p_at timestamp with time zone)
 RETURNS bigint
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 with bucket as (select (p_at at time zone 'America/Chicago')::date as d),
 period as (select d,date_trunc('month',d::timestamp)::date as mo from bucket),
 ledger as (
  select local_day,segments as units from pg_temp.sms_yes_prompt,period where local_month=mo
  union all select local_day,segments as units from hag_private.sms_budget_reservations,period where local_month=mo
  union all select local_day,segments from hag_private.sms_cycle_budget_reservations,period where local_month=mo
  union all select local_day,units from hag_private.campaign_unit_reservations,period where channel='sms' and local_month=mo
 ), totals as (
  select coalesce(sum(units) filter(where local_day=(select d from period)),0) as today,
   coalesce(sum(units),0) as month_to_date from ledger
 ), bounds as (
  select max(r.unit_micros) as price,greatest(max(r.month_other),sum(r.day_other)) as other
  from hag_private.sms_cost_review r,period where r.local_day between mo and d
 )
 select coalesce((select hag_private.sms_cost_room(b.price,r.day_other,b.other,t.today,t.month_to_date,
    l.daily_segments,l.monthly_segments)
 from period,totals t,bounds b,hag_private.sms_cost_review r,hag_private.sms_budget_limits l
 where l.singleton and r.local_day=d and r.reviewed_at<=least(p_at,statement_timestamp())
 and r.valid_until>p_at),-1::bigint)
$function$
;
create function pg_temp.sms_yes_available() returns boolean language sql stable security definer set search_path=''
as $$ select hag_private.sms_signup_available() and pg_temp.sms_budget_room_at(clock_timestamp()+interval '30 seconds')>=4 $$;
CREATE OR REPLACE FUNCTION pg_temp.sms_yes_request(rid uuid, full_name text, adult boolean, phone text, sports text[], updates text[], consent boolean, ver text, region text, zone_id text, confirmed boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare token text; binding bytea;
begin
 if pg_temp.sms_yes_available() is not true or rid is null or adult is not true
 or consent is not true or confirmed is not true or ver is distinct from 'hag-sports-v1'
 or full_name is null or char_length(btrim(full_name)) not between 1 and 120
 or phone is null or phone !~ '^[+]1[2-9][0-9]{9}$'
 or hag_private.sms_geography_admitted(phone) is not true
 or hag_private.sms_state_zone_matches(region,zone_id) is not true
 or hag_private.sport_selection_valid(sports,updates) is not true then return null;end if;
 -- Leave fifteen minutes for JOIN plus five minutes for queue processing.
 if not exists(select from hag_private.sms_jurisdiction_policy j
  cross join lateral (select statement_timestamp() at time zone zone_id as local_at) t
  where j.jurisdiction=region and j.review_expires_at>statement_timestamp()+interval '30 minutes'
  and extract(isodow from t.local_at)::integer=any(j.allowed_weekdays)
  and t.local_at::time>=greatest(j.opens_at,case when region='TX' and extract(isodow from t.local_at)=7 then time '12:00' else time '09:00' end)
  and t.local_at::time<least(j.closes_at,time '19:00')-interval '20 minutes')
 then return null;end if;
 binding:=convert_to(jsonb_build_array('hag-signup-v1',rid,btrim(full_name),phone,sports,updates,ver,region,zone_id)::text,'UTF8');
 select left(encode(extensions.hmac(binding,secret,'sha256'),'hex'),24)
 into strict token from pg_temp.sms_signup_key where singleton;
 if hag_private.sms_us_intake_stage(rid,btrim(full_name),adult,phone,sports,updates,consent,ver,
 encode(extensions.digest(convert_to(token,'UTF8'),'sha256'),'hex'),region,zone_id,confirmed) is true then
  insert into pg_temp.sms_yes_prompt(request_id) values(rid) on conflict do nothing;
 end if;
 return true;
end $function$

;
create function pg_temp.sms_yes_take() returns jsonb language plpgsql set search_path='' as $$
declare r record;
begin
 select y.ticket,p.destination into r from pg_temp.sms_yes_prompt y join pg_temp.sms_join_pending p using(request_id)
 where y.state='queued' and p.expires_at>clock_timestamp()+interval '10 minutes'
 order by p.requested_at limit 1 for update of y skip locked;
 if not found then return null;end if;
 update pg_temp.sms_yes_prompt set state='claimed',claimed_at=clock_timestamp() where ticket=r.ticket;
 return jsonb_build_object('ticket',r.ticket,'lane','prompt','destination',r.destination);
end $$;
create function pg_temp.sms_yes_preflight(t uuid) returns jsonb language plpgsql set search_path='' as $$
declare p pg_temp.sms_join_pending; d date; dest text;
begin
 select a.destination into dest from pg_temp.sms_yes_prompt y join pg_temp.sms_join_pending a using(request_id) where y.ticket=t;
 if dest is null then return null;end if;
 perform pg_advisory_xact_lock(hashtextextended('hag-subscription:sms:'||dest,0));
 perform 1 from hag_private.sms_budget_limits where singleton for update;
 select a.* into p from pg_temp.sms_yes_prompt y join pg_temp.sms_join_pending a using(request_id)
 where y.ticket=t and y.state='claimed' and y.claimed_at>clock_timestamp()-interval '10 seconds'
 and a.destination=dest and a.expires_at>clock_timestamp()+interval '9 minutes' for update of y,a;
 d:=(clock_timestamp() at time zone 'America/Chicago')::date;
 if p.request_id is null or true is not true
 or hag_private.sms_cost_allowed(d,2) is not true or pg_temp.sms_budget_room_at(clock_timestamp()+interval '30 seconds')<4
 or exists(select from pg_temp.sms_provider_blocks where destination=dest)
 or exists(select from hag_private.hag_contact_methods where channel='sms' and destination=dest)
 or not exists(select from hag_private.sms_jurisdiction_policy j where jurisdiction=p.declared_state
 and hag_private.sms_state_zone_matches(jurisdiction,p.declared_zone) and review_expires_at>p.expires_at
 and extract(isodow from clock_timestamp() at time zone p.declared_zone)::int=any(allowed_weekdays)
 and (clock_timestamp() at time zone p.declared_zone)::time>=greatest(opens_at,case when jurisdiction='TX' and extract(isodow from clock_timestamp() at time zone p.declared_zone)=7 then time '12:00' else time '09:00' end)
 and ((clock_timestamp()+interval '30 seconds') at time zone p.declared_zone)::time<least(closes_at,time '19:00'))
 then return null;end if;
 update pg_temp.sms_yes_prompt set state='started',started_at=clock_timestamp(),local_day=d,local_month=date_trunc('month',d::timestamp)::date where ticket=t;
 return jsonb_build_object('ticket',t,'lane','prompt','destination',dest,'remainingMs',30000,
 'digest',encode(extensions.digest('Heartland Athletics Group: Reply YES to confirm recurring marketing texts. Msg frequency varies. Msg & data rates may apply. STOP to cancel. HELP for help.','sha256'),'hex'));
end $$;

-- Record every signed YES once, including unsolicited or expired replies.
create temporary table pg_temp.sms_yes_seen(sid text primary key, received_at timestamptz default clock_timestamp());
alter table pg_temp.sms_yes_seen enable row level security;
revoke all on pg_temp.sms_yes_seen from public,anon,authenticated,service_role;
create function pg_temp.sms_yes_reply(s text,d text) returns boolean language plpgsql set search_path='' as $$
declare p pg_temp.sms_join_pending; token text;
begin
 if s is null or d is null or s !~ '^SM[0-9A-Fa-f]{32}$' or d !~ '^[+]1[2-9][0-9]{9}$' then return false; end if;
 perform 1 from hag_private.sms_cycle_gate where singleton for share;
 perform 1 from hag_private.sms_enrollment_gate where singleton for share;
 perform pg_advisory_xact_lock(hashtextextended('hag-subscription:sms:'||d,0));
 perform pg_advisory_xact_lock(hashtextextended('hag-inbound-sid:'||lower(s),0));
 insert into pg_temp.sms_yes_seen(sid) values(lower(s)) on conflict do nothing;
 if not found or exists(select from pg_temp.sms_provider_events where lower(message_sid)=lower(s)) then return true;end if;
 select a.* into p from pg_temp.sms_join_pending a join pg_temp.sms_yes_prompt y using(request_id)
 where a.destination=d and a.expires_at>clock_timestamp() and y.state='accepted' and y.receipt is not null
 and y.reply_sid is null and y.started_at>=a.requested_at and y.started_at<clock_timestamp() for update of a,y;
 if not found or true is not true
 or exists(select from pg_temp.sms_provider_blocks where destination=d) then return true;end if;
 -- Recover the request-bound internal proof only after signed YES and accepted prompt.
 select left(encode(extensions.hmac(convert_to(jsonb_build_array('hag-signup-v1',p.request_id,p.display_name,d,p.sports,p.updates,p.version,p.declared_state,p.declared_zone)::text,'UTF8'),secret,'sha256'),'hex'),24)
 into strict token from pg_temp.sms_signup_key where singleton;
 if extensions.digest(token,'sha256') is distinct from p.code_hash then return true;end if;
 update pg_temp.sms_yes_prompt set reply_sid=s where request_id=p.request_id;
 return pg_temp.sms_inbound_event(s,d,'join',token,null);
end $$;
CREATE OR REPLACE FUNCTION pg_temp.hag_sms_native_machine(p_lane text, p_op text, p_nonce uuid, p_epoch bigint, p_payload text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v jsonb;w jsonb;n int;
begin
 if hag_private.sms_native_machine_admit(p_lane,p_op,p_nonce,p_epoch,p_payload) is distinct from true then return null;end if;
 begin v:=p_payload::jsonb;exception when invalid_text_representation then return null;end;
 if jsonb_typeof(v)<>'array' then return null;end if;
 n:=jsonb_array_length(v);
 if exists(select 1 from jsonb_array_elements(v) e where jsonb_typeof(e) not in ('string','null')) then return null;end if;
 if p_op='inbound' and n=5 then
  if v->>2='yes' then
   return to_jsonb(pg_temp.sms_yes_reply(v->>0,v->>1));
  end if;
  return to_jsonb(hag_private.sms_cycle_inbound(v->>0,v->>1,v->>2,v->>3,v->>4));
 elsif p_op='receipt' and n=4 then
  return to_jsonb(hag_private.sms_cycle_receipt_route(v->>0,v->>1,v->>2,v->>3));
 elsif p_op in ('ack-initial-take','campaign-bounded-take') and n=0 then
  update hag_private.sms_fixed_slots set consumed_at=clock_timestamp() where lane=p_lane and consumed_at is null and issued_at>clock_timestamp()-interval '45 seconds' and issued_at<=clock_timestamp();
  if not found then return null;end if;
  if p_op='ack-initial-take' then
   perform 1 from hag_private.sms_cycle_gate where singleton and not enabled for share;if not found then return null;end if;
   perform 1 from hag_private.sms_enrollment_gate where singleton and enabled for share;if not found then return null;end if;
   if true is distinct from true then return null;end if;
   if not exists(select from hag_private.sms_confirmation_outbox where state='queued' and expires_at>clock_timestamp()) then
    w:=pg_temp.sms_yes_take(); if w is not null then return w;end if;
   end if;
   w:=hag_private.sms_practical_issue_wake();
   if w is null then return null;end if;
   return hag_private.sms_initial_take((w->>'nonce')::uuid,w->>'proof');

  else
   if hag_private.sms_orders_released() is distinct from true then return null;end if;
   w:=hag_private.sms_fixed_campaign_issue();
   if w is null then return null;end if;
   return to_jsonb(hag_private.sms_practical_campaign_take_rpc_core((w->>'nonce')::uuid,w->>'proof'));
  end if;
 elsif p_op='ack-initial-preflight' and n=1 and (v->>0) ~ '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' then
  perform 1 from hag_private.sms_cycle_gate where singleton and not enabled for share;if not found then return null;end if;
  perform 1 from hag_private.sms_enrollment_gate where singleton and enabled for share;if not found then return null;end if;
  if exists(select from pg_temp.sms_yes_prompt where ticket=(v->>0)::uuid) then return pg_temp.sms_yes_preflight((v->>0)::uuid);end if;
  return hag_private.sms_initial_preflight((v->>0)::uuid);
 elsif p_op in ('ack-finish','campaign-bounded-start','campaign-finish') and (v->>0) ~ '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' then
  if p_op='ack-finish' and n=4 and exists(select from pg_temp.sms_yes_prompt where ticket=(v->>0)::uuid) then
   update pg_temp.sms_yes_prompt set
   state=case when v->>1='accepted' and v->>2 ~ '^SM[0-9A-Fa-f]{32}$' then 'accepted' when v->>1='provider-blocked' then 'blocked' else 'held' end,
   receipt=case when v->>1='accepted' and v->>2 ~ '^SM[0-9A-Fa-f]{32}$' then v->>2 end
   where ticket=(v->>0)::uuid and state='started';
   return to_jsonb(found);
  end if;
  if p_op='ack-finish' and n=4 then return to_jsonb(hag_private.sms_practical_finish_rpc_core((v->>0)::uuid,v->>1,v->>2,v->>3));end if;
  if p_op='campaign-bounded-start' and n=1 and hag_private.sms_orders_released() is true then return hag_private.sms_practical_campaign_start_rpc_core((v->>0)::uuid);end if;
  if p_op='campaign-finish' and n=4 then return to_jsonb(hag_private.sms_practical_campaign_finish_rpc_core((v->>0)::uuid,v->>1,v->>2,v->>3));end if;
 end if;
 return null;
end$function$
;
CREATE OR REPLACE FUNCTION pg_temp.sms_fixed_tick(p_lane text)
 RETURNS bigint
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare t timestamptz:=clock_timestamp();u text;
begin
 if p_lane not in ('ack','campaign') or p_lane is null then return null;end if;
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton and machine_enabled for share;if not found then return null;end if;
 perform 1 from hag_private.sms_practical_gate where singleton and enabled for share;if not found then return null;end if;
 perform 1 from hag_private.sms_release_gate where singleton and enabled for share;if not found then return null;end if;
 if not exists(select 1 from hag_private.sms_native_machine_lanes where lane=p_lane and enabled) then return null;end if;
 -- Retain replay evidence through the entire accepted timestamp window.
 delete from hag_private.sms_native_machine_nonces where (lane,nonce) in (select lane,nonce from hag_private.sms_native_machine_nonces where expires_at<clock_timestamp() order by expires_at limit 200);
 if p_lane='ack' then
  if not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments>=2 and monthly_segments>=2) then return null;end if;
  if not exists(select from pg_temp.sms_yes_prompt y join pg_temp.sms_join_pending p using(request_id)
   where y.state='queued' and p.expires_at>clock_timestamp()+interval '10 minutes') and not exists(select 1 from hag_private.sms_confirmation_outbox q where q.state='queued' and q.expires_at>clock_timestamp() and hag_private.sms_quiet_allowed(q.method_id,clock_timestamp())) and not exists(select 1 from hag_private.sms_cycle_ack a where a.state='queued' and hag_private.sms_cycle_send_eligible(a.cycle_id) and exists(select 1 from hag_private.sms_cycle_gate where singleton and enabled)) then return null;end if;
  u:='https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-sms-ack-worker';
 else
  if not hag_private.campaign_channel_ready('sms') or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments>=10 and monthly_segments>=10) then return null;end if;
  if not exists(select 1 from hag_private.campaign_delivery_queue q join hag_private.campaign_send_authorization a on a.review_id=q.review_id where q.channel='sms' and q.state='queued' and q.expires_at>clock_timestamp() and a.authorized and a.channel='sms' and a.expires_at>clock_timestamp() and hag_private.sport_approved_review_eligible(q.review_id,q.method_id) and hag_private.sms_quiet_allowed(q.method_id,clock_timestamp())) then return null;end if;
  u:='https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-campaign-sms';
 end if;
 insert into hag_private.sms_fixed_slots(lane,issued_at) values(p_lane,t) on conflict(lane) do update set issued_at=excluded.issued_at,consumed_at=null where hag_private.sms_fixed_slots.issued_at<=t-interval '60 seconds';
 if not found then return null;end if;
 return net.http_post(url:=u,body:='{}'::jsonb,headers:='{"Content-Type":"application/json"}'::jsonb,timeout_milliseconds:=20000);
end$function$
;
do $$
declare id uuid:=gen_random_uuid(); d text:='+12175550123';tok text;
begin
 select left(encode(extensions.hmac(convert_to(jsonb_build_array('hag-signup-v1',id,'Test',d,array['basketball'],array['events'],'hag-sports-v1','IL','America/Chicago')::text,'UTF8'),secret,'sha256'),'hex'),24) into tok from pg_temp.sms_signup_key;
 insert into pg_temp.sms_join_pending values(id,d,'Test',array['basketball'],array['events'],extensions.digest(tok,'sha256'),'hag-sports-v1',now()-interval '1 minute',now()+interval '14 minutes','IL','America/Chicago');
 insert into pg_temp.sms_yes_prompt(request_id) values(id);
 perform pg_temp.sms_yes_reply('SM'||repeat('a',32),d);
 update pg_temp.sms_yes_prompt set state='accepted',receipt='SM'||repeat('f',32),started_at=now()-interval '30 seconds';
 perform pg_temp.sms_yes_reply('SM'||repeat('a',32),d);
 perform pg_temp.sms_yes_reply('SM'||repeat('b',32),'+12175550124');
 insert into pg_temp.sms_provider_blocks values(d);
 perform pg_temp.sms_yes_reply('SM'||repeat('c',32),d);
 delete from pg_temp.sms_provider_blocks;
 update pg_temp.sms_join_pending set expires_at=now()-interval '1 second';
 perform pg_temp.sms_yes_reply('SM'||repeat('d',32),d);
 if exists(select from pg_temp.sms_provider_events) then raise exception 'unexpected enrollment';end if;
 update pg_temp.sms_join_pending set expires_at=now()+interval '10 minutes';
 perform pg_temp.sms_yes_reply('SM'||repeat('e',32),d);
 perform pg_temp.sms_yes_reply('SM'||repeat('e',32),d);
 if (select count(*) from pg_temp.sms_provider_events)<>1 then raise exception 'bad count';end if;
end $$;
select true as passed;rollback;
-- Review-only, separate SMS campaign role. No grants or schedule.
begin;
create table hag_private.sms_practical_campaign_attempts(
 ticket uuid primary key references hag_private.campaign_delivery_queue(ticket),wake uuid not null unique references hag_private.sms_practical_wakes(nonce),
 attempted_at timestamptz,authorized_at timestamptz,outcome text check(outcome in ('accepted','held','provider-blocked')),provider_sid text,error_code text,
 finished_at timestamptz,check(error_code is null or error_code in ('21610','30630')));
alter table hag_private.sms_practical_campaign_attempts enable row level security;
revoke all on hag_private.sms_practical_campaign_attempts from public,anon,authenticated,service_role,hag_sms_dispatch,hag_campaign_sms;
create function hag_private.sms_practical_campaign_tick()
returns bigint language plpgsql set search_path='' as $tick$
declare n uuid:=gen_random_uuid();p text:=encode(extensions.gen_random_bytes(32),'hex');t timestamptz:=clock_timestamp();
begin
 if not hag_private.sms_practical_scheduler_transport_safe() then return null;end if;
 perform 1 from hag_private.sms_practical_gate where singleton and enabled for share;if not found then return null;end if;
 if not hag_private.campaign_channel_ready('sms') or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments>=10 and monthly_segments>=10) then return null;end if;
 if not exists(select 1 from hag_private.campaign_delivery_queue q join hag_private.campaign_send_authorization a on a.review_id=q.review_id where q.channel='sms' and q.state='queued' and q.expires_at>clock_timestamp() and a.authorized and a.channel='sms' and a.expires_at>clock_timestamp() and hag_private.sport_approved_review_eligible(q.review_id,q.method_id) and hag_private.sms_quiet_allowed(q.method_id,clock_timestamp())) then return null;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-sms-practical-campaign-wake',0));
 if exists(select 1 from hag_private.sms_practical_wakes where lane='campaign' and issued_at>t-interval '60 seconds') then return null;end if;
 insert into hag_private.sms_practical_wakes(nonce,lane,proof_hash,issued_at,expires_at) values(n,'campaign',extensions.digest(p,'sha256'),t,t+interval '45 seconds');
 return net.http_post(url:='https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-campaign-sms',body:='{}'::jsonb,headers:=jsonb_build_object('Content-Type','application/json','x-hag-sms-wake',n,'x-hag-sms-proof',p),timeout_milliseconds:=20000);
end$tick$;
create function hag_private.sms_practical_campaign_take(p_nonce uuid,p_proof text)
returns uuid language plpgsql security definer set search_path='' as $take$
declare w hag_private.sms_practical_wakes;j jsonb;t uuid;
begin
 if session_user<>'hag_campaign_sms_login' or current_setting('role',true) is distinct from 'hag_campaign_sms' or p_nonce is null or p_proof is null or p_proof !~ '^[a-f0-9]{64}$' then return null;end if;
 perform 1 from hag_private.sms_practical_gate where singleton and enabled for share;if not found then return null;end if;
 select * into w from hag_private.sms_practical_wakes where nonce=p_nonce and lane='campaign' for update;
 if w.nonce is null or w.consumed_at is not null or w.expires_at<=clock_timestamp() or w.proof_hash<>extensions.digest(p_proof,'sha256') then return null;end if;
 update hag_private.sms_practical_wakes set consumed_at=clock_timestamp() where nonce=p_nonce;
 j:=hag_private.campaign_signed_claim('sms',p_nonce,extract(epoch from clock_timestamp())::bigint);
 if j is null then return null;end if;
 t:=(j->>'ticket')::uuid;
 insert into hag_private.sms_practical_campaign_attempts(ticket,wake) values(t,p_nonce);
 return t;
end$take$;
-- Separate committed claim before destination-locked final start prevents queue
-- row -> destination lock inversion. No caller-chosen body or destination.
create function hag_private.sms_practical_campaign_start(p_ticket uuid)
returns jsonb language plpgsql security definer set search_path='' as $start$
declare q hag_private.campaign_delivery_queue;a hag_private.sms_practical_campaign_attempts;dest text;rendered text;d date;mon date;lim hag_private.sms_budget_limits;
begin
 if session_user<>'hag_campaign_sms_login' or current_setting('role',true) is distinct from 'hag_campaign_sms' then return null;end if;
 perform 1 from hag_private.sms_practical_gate where singleton and enabled for share;if not found then return null;end if;
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket and channel='sms';
 if q.ticket is null then return null;end if;
 select destination into dest from hag_private.hag_contact_methods where id=q.method_id and channel='sms';
 if dest is null then return null;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||dest,0));
 select * into a from hag_private.sms_practical_campaign_attempts where ticket=p_ticket for update;
 if a.ticket is null or a.attempted_at is not null or a.authorized_at is not null or a.outcome is not null then return null;end if;
 update hag_private.sms_practical_campaign_attempts set attempted_at=clock_timestamp() where ticket=p_ticket;
 rendered:='Heartland Athletics Group: '||btrim(q.body,(' '||chr(9)||chr(10)||chr(13)||chr(12)||chr(11)))||' Reply STOP to opt out. HELP for help.';
 if octet_length(rendered)>650 then return null;end if;
 if not hag_private.campaign_start_rendered(p_ticket,q.review_id,q.revision,q.method_id,'sms',dest,rendered,null) then return null;end if;
 if not hag_private.campaign_final_authorize(p_ticket,'sms',null,dest,null,rendered) then
  perform hag_private.campaign_finish(p_ticket,'held',null);
  return null;
 end if;
 -- Existing start budget trigger includes all lanes; also recheck aggregate
 -- reservations under the current locked budget row before committed handoff.
 d:=(clock_timestamp() at time zone 'America/Chicago')::date;mon:=date_trunc('month',d::timestamp)::date;
 select * into lim from hag_private.sms_budget_limits where singleton for update;
 if lim.singleton is null or coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_day=d),0)+coalesce((select sum(segments) from hag_private.sms_cycle_budget_reservations where local_day=d),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_day=d),0)>lim.daily_segments
 or coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_month=mon),0)+coalesce((select sum(segments) from hag_private.sms_cycle_budget_reservations where local_month=mon),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_month=mon),0)>lim.monthly_segments then
  perform hag_private.campaign_finish(p_ticket,'held',null);return null;
 end if;
 update hag_private.sms_practical_campaign_attempts set authorized_at=clock_timestamp() where ticket=p_ticket;
 return jsonb_build_object('ticket',p_ticket,'lane','campaign','destination',dest,'body',rendered);
end$start$;
create function hag_private.sms_practical_campaign_finish(p_ticket uuid,p_outcome text,p_sid text,p_error text)
returns boolean language plpgsql security definer set search_path='' as $finish$
declare a hag_private.sms_practical_campaign_attempts;q hag_private.campaign_delivery_queue;d text;ok boolean;
begin
 if session_user<>'hag_campaign_sms_login' or current_setting('role',true) is distinct from 'hag_campaign_sms' or p_outcome is null or p_outcome not in ('accepted','held','provider-blocked')
 or (p_outcome='accepted' and (p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$' or p_error is not null))
 or (p_outcome<>'accepted' and p_sid is not null) or (p_outcome='provider-blocked' and (p_error is null or p_error not in ('21610','30630'))) or (p_outcome='held' and p_error is not null) then return false;end if;
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket and channel='sms';
 if q.ticket is null then return false;end if;
 select destination into d from hag_private.hag_contact_methods where id=q.method_id and channel='sms';
 if d is null then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||d,0));
 select * into a from hag_private.sms_practical_campaign_attempts where ticket=p_ticket for update;
 if a.ticket is null or a.authorized_at is null then return false;end if;
 if a.outcome is not null then return a.outcome=p_outcome and a.provider_sid is not distinct from p_sid and a.error_code is not distinct from p_error;end if;
 ok:=hag_private.campaign_finish_provider(p_ticket,'sms',p_outcome,p_sid);
 if p_outcome='provider-blocked' and not coalesce(ok,false) then perform hag_private.campaign_block_sms(q.method_id,d);ok:=true;end if;
 if not coalesce(ok,false) then return false;end if;
 update hag_private.sms_practical_campaign_attempts set outcome=p_outcome,provider_sid=p_sid,error_code=p_error,finished_at=clock_timestamp() where ticket=p_ticket;
 return true;
end$finish$;
revoke all on function hag_private.sms_practical_campaign_tick(),hag_private.sms_practical_campaign_take(uuid,text),hag_private.sms_practical_campaign_start(uuid),hag_private.sms_practical_campaign_finish(uuid,text,text,text) from public,anon,authenticated,service_role,hag_sms_dispatch,hag_campaign_sms;
commit;
-- Future separately authorized job: cron.schedule('hag-sms-campaign-practical','* * * * *','select hag_private.sms_practical_campaign_tick()');

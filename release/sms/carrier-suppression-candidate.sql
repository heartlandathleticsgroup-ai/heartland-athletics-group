-- Review-only: install AFTER the existing cycle candidates. No runtime grants.
begin;
-- Fail installation on preexisting case-insensitive inbound SID collisions; never rewrite history.
create unique index sms_provider_events_normalized_sid on hag_private.sms_provider_events(lower(message_sid));
create table hag_private.sms_carrier_health(
 singleton boolean primary key default true check(singleton),
 healthy_until timestamptz, reviewed_at timestamptz, reviewer uuid,
 evidence_ref text check(char_length(evidence_ref) between 1 and 120),
 held boolean not null default true,
 held_at timestamptz not null default clock_timestamp(),
 check(held or (healthy_until is not null and reviewed_at is not null and reviewer is not null and evidence_ref is not null))
);
insert into hag_private.sms_carrier_health(singleton) values(true);
create table hag_private.sms_carrier_stop_evidence(
 event_id text primary key check(event_id ~ '^(NO|EZ)[0-9a-f]{32}$'),
 message_sid text not null check(message_sid ~ '^SM[0-9a-f]{32}$'),
 destination text not null check(destination ~ '^[+]1[2-9][0-9]{9}$'),
 observed_at timestamptz not null, received_at timestamptz not null default clock_timestamp()
);
alter table hag_private.sms_carrier_health enable row level security;
alter table hag_private.sms_carrier_stop_evidence enable row level security;
revoke all on hag_private.sms_carrier_health,hag_private.sms_carrier_stop_evidence from public,anon,authenticated,service_role,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;

-- A quiet stream is NOT a proof of coverage. Only a separately reviewed
-- completeness/health lease can make this predicate true. Default deny.
-- Lock the same row through each final start transaction to fence revocation.
create function hag_private.sms_carrier_dispatch_fresh()
returns boolean language plpgsql set search_path='' as $fresh$
declare h hag_private.sms_carrier_health;
begin
 select * into h from hag_private.sms_carrier_health where singleton for share;
 return coalesce(not h.held and h.reviewed_at<=clock_timestamp()
  and h.healthy_until>clock_timestamp()
  and h.healthy_until<=h.reviewed_at+interval '5 minutes',false);
end$fresh$;
create function hag_private.sms_carrier_hold()
returns void language sql set search_path='' as $hold$
 update hag_private.sms_carrier_health set held=true,healthy_until=null,held_at=clock_timestamp() where singleton
$hold$;
-- No automatic lease renewal, no worker access, no live monitor implemented.
create function hag_private.sms_carrier_review_lease(p_reviewer uuid,p_evidence text,p_observed timestamptz,p_until timestamptz)
returns boolean language plpgsql set search_path='' as $lease$
begin
 if p_reviewer is null or p_evidence is null or char_length(btrim(p_evidence)) not between 1 and 120 or p_observed is null or p_until is null
 or p_observed>clock_timestamp() or p_observed<clock_timestamp()-interval '60 seconds'
 or p_until<=clock_timestamp() or p_until>p_observed+interval '5 minutes' then return false;end if;
 update hag_private.sms_carrier_health set reviewed_at=p_observed,healthy_until=p_until,reviewer=p_reviewer,evidence_ref=btrim(p_evidence),held=false where singleton and p_observed>held_at and (reviewed_at is null or p_observed>reviewed_at);
 return found;
end$lease$;

-- Destination lock serializes STOP against JOIN/dispatch. Normalized SID lock
-- is also acquired in the ordinary cycle inbound route. Event ID conflicts
-- cannot become new consent; global hold and retry for owner investigation.
create function hag_private.sms_carrier_record_stop(p_event text,p_sid text,p_dest text,p_observed timestamptz)
returns boolean language plpgsql set search_path='' as $event$
declare e hag_private.sms_carrier_stop_evidence; existing hag_private.sms_provider_events;
begin
 if p_event is null or p_event !~ '^(NO|EZ)[0-9A-Fa-f]{32}$' or p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$'
 or p_dest is null or p_dest !~ '^[+]1[2-9][0-9]{9}$' or p_observed is null or p_observed>clock_timestamp()+interval '1 minute' then return false;end if;
 p_event:=left(p_event,2)||lower(substr(p_event,3));p_sid:='SM'||lower(substr(p_sid,3));
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||p_dest,0));
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-inbound-sid:'||lower(p_sid),0));
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-carrier-event:'||p_event,0));
 select * into e from hag_private.sms_carrier_stop_evidence where event_id=p_event;
 if found then
  if e.message_sid=p_sid and e.destination=p_dest and e.observed_at=p_observed then return true;end if;
  perform hag_private.sms_carrier_hold();return false;
 end if;
 select * into existing from hag_private.sms_provider_events where lower(message_sid)=lower(p_sid) limit 1;
 if found then
  if existing.destination<>p_dest or existing.kind<>'stop' then perform hag_private.sms_carrier_hold();return false;end if;
 else
  -- Unseen delayed STOP is conservatively applied, even after newer consent.
  -- START from the asynchronous stream never reaches this function.
  if not hag_private.sms_cycle_inbound(p_sid,p_dest,'stop',null,null) then perform hag_private.sms_carrier_hold();return false;end if;
 end if;
 insert into hag_private.sms_carrier_stop_evidence(event_id,message_sid,destination,observed_at) values(p_event,p_sid,p_dest,p_observed);
 return true;
end$event$;
create function hag_private.sms_carrier_stop_entry(p_event text,p_sid text,p_dest text,p_observed timestamptz)
returns boolean language plpgsql security definer set search_path='' as $entry$
begin
 if session_user<>'hag_sms_inbound_login' or current_setting('role',true) is distinct from 'hag_sms_inbound' then return false;end if;
 return hag_private.sms_carrier_record_stop(p_event,p_sid,p_dest,p_observed);
end$entry$;

-- Last-mile DB start fence for all three lanes, including legacy starts.
-- Raises before authorization; existing reservations/history never refunded.
-- Email campaign rows are expressly excluded.
create function hag_private.sms_carrier_start_fence()
returns trigger language plpgsql security definer set search_path='' as $fence$
begin
 if tg_table_name='campaign_delivery_queue' then
  if new.channel<>'sms' then return new;end if;
 end if;
 if new.started_at is not null then
  if tg_op='INSERT' then
   if not hag_private.sms_carrier_dispatch_fresh() then raise exception 'SMS carrier synchronization unavailable';end if;
  elsif old.started_at is distinct from new.started_at then
   if not hag_private.sms_carrier_dispatch_fresh() then raise exception 'SMS carrier synchronization unavailable';end if;
  end if;
 end if;
 return new;
end$fence$;
create trigger sms_carrier_legacy_start before insert or update of started_at on hag_private.sms_confirmation_outbox for each row execute function hag_private.sms_carrier_start_fence();
create trigger sms_carrier_cycle_start before insert or update of started_at on hag_private.sms_cycle_ack for each row execute function hag_private.sms_carrier_start_fence();
create trigger sms_carrier_campaign_start before insert or update of started_at on hag_private.campaign_delivery_queue for each row execute function hag_private.sms_carrier_start_fence();
revoke all on function hag_private.sms_carrier_dispatch_fresh(),hag_private.sms_carrier_hold(),hag_private.sms_carrier_review_lease(uuid,text,timestamptz,timestamptz),hag_private.sms_carrier_record_stop(text,text,text,timestamptz),hag_private.sms_carrier_stop_entry(text,text,text,timestamptz),hag_private.sms_carrier_start_fence() from public,anon,authenticated,service_role,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
commit;

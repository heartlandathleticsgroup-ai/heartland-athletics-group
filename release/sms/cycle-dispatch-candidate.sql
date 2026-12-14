-- Review-only, disposable schema. No runtime grants or dispatch transport.
begin;
alter table hag_private.sms_cycle_ack add column reserved_at timestamptz;

-- The actual legacy ledger has a foreign key to the original outbox ticket.
-- Keep that constraint and legacy history intact; use a separately linked ledger.
create table hag_private.sms_cycle_budget_reservations(
 ticket uuid primary key references hag_private.sms_cycle_ack(ticket),
 local_day date not null,local_month date not null,segments integer not null check(segments=2)
);
alter table hag_private.sms_cycle_budget_reservations enable row level security;
revoke all on hag_private.sms_cycle_budget_reservations from public,anon,authenticated,service_role,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
-- Cross-lane safety fence for future schema review: all SMS reservation inserts
-- serialize on the existing limits row and include all three ledgers. No refunds.
create function hag_private.sms_all_lane_budget_fence()
returns trigger language plpgsql security definer set search_path='' as $budget$
declare lim hag_private.sms_budget_limits; d date; mon date; n integer;
begin
 if tg_table_name='campaign_unit_reservations' then
  if new.channel<>'sms' then return new;end if;
  n:=new.units;
 else n:=new.segments;
 end if;
 d:=new.local_day;mon:=new.local_month;
 select * into lim from hag_private.sms_budget_limits where singleton for update;
 if lim.singleton is null or d is null or mon is null or n is null or n<1
 or d<>(clock_timestamp() at time zone 'America/Chicago')::date or mon<>date_trunc('month',d::timestamp)::date
 or coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_day=d),0)+coalesce((select sum(segments) from hag_private.sms_cycle_budget_reservations where local_day=d),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_day=d),0)+n>lim.daily_segments
 or coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_month=mon),0)+coalesce((select sum(segments) from hag_private.sms_cycle_budget_reservations where local_month=mon),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_month=mon),0)+n>lim.monthly_segments then
 raise exception 'SMS shared quota denied';
 end if;
 return new;
end$budget$;
revoke execute on function hag_private.sms_all_lane_budget_fence() from public,anon,authenticated,service_role,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
create trigger sms_cycle_shared_quota before insert on hag_private.sms_cycle_budget_reservations for each row execute function hag_private.sms_all_lane_budget_fence();
create trigger sms_legacy_shared_quota before insert on hag_private.sms_budget_reservations for each row execute function hag_private.sms_all_lane_budget_fence();
create trigger sms_campaign_shared_quota before insert on hag_private.campaign_unit_reservations for each row execute function hag_private.sms_all_lane_budget_fence();

create function hag_private.sms_cycle_send_eligible(p_cycle uuid)
returns boolean language sql set search_path='' as $dispatch$
 select exists(
 select 1 from hag_private.sms_cycle_ack a
 join hag_private.sms_consent_cycles c on c.id=a.cycle_id and c.method_id=a.method_id
 join hag_private.hag_contact_methods m on m.id=a.method_id
 join hag_private.sport_preferences p on p.method_id=m.id
 where a.cycle_id=p_cycle and c.confirmed_at is not null and m.channel='sms' and m.verified_at is not null
 and c.confirmed_at>clock_timestamp()-interval '15 minutes'
 and p.status='active' and p.revision=c.revision+2
 and p.sports=c.sports and p.update_types=c.updates
 and exists(select 1 from hag_private.hag_subscriptions s where s.contact_method_id=m.id and s.status='active')
 and not exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.active)
 and not exists(select 1 from hag_private.sms_provider_blocks b where b.destination=m.destination)
 and hag_private.sms_quiet_allowed(m.id,clock_timestamp()))
$dispatch$;

create function hag_private.sms_cycle_claim(p_cycle uuid)
returns uuid language plpgsql set search_path='' as $dispatch$
declare dest text; t uuid;
begin
 perform 1 from hag_private.sms_cycle_gate where singleton and enabled for share;if not found then return null;end if;
 perform 1 from hag_private.sms_release_gate where singleton and enabled for share;if not found then return null;end if;
 select m.destination into dest from hag_private.sms_cycle_ack a join hag_private.hag_contact_methods m on m.id=a.method_id where a.cycle_id=p_cycle;
 if dest is null then return null;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||dest,0));
 if not hag_private.sms_cycle_send_eligible(p_cycle) then return null;end if;
 if not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments>=2 and monthly_segments>=2) then return null;end if;
 update hag_private.sms_cycle_ack set state='reserved',ticket=gen_random_uuid(),reserved_at=clock_timestamp()
 where cycle_id=p_cycle and state='queued' and ticket is null returning ticket into t;
 return t;
end$dispatch$;

create function hag_private.sms_cycle_start(p_ticket uuid)
returns boolean language plpgsql set search_path='' as $dispatch$
declare q hag_private.sms_cycle_ack; dest text; lim hag_private.sms_budget_limits; d date; mon date;
begin
 perform 1 from hag_private.sms_cycle_gate where singleton and enabled for share;if not found then return false;end if;
 perform 1 from hag_private.sms_release_gate where singleton and enabled for share;if not found then return false;end if;
 select m.destination into dest from hag_private.sms_cycle_ack a join hag_private.hag_contact_methods m on m.id=a.method_id where a.ticket=p_ticket;
 if dest is null then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||dest,0));
 select * into q from hag_private.sms_cycle_ack where ticket=p_ticket for update;
 if q.state is distinct from 'reserved' or q.started_at is not null then return false;end if;
 if q.reserved_at is null or q.reserved_at<=clock_timestamp()-interval '30 seconds' or not hag_private.sms_cycle_send_eligible(q.cycle_id) then
  update hag_private.sms_cycle_ack set state='cancelled',finished_at=clock_timestamp() where ticket=p_ticket;return false;
 end if;
 -- Same quota lock, independent foreign-key-bound ledger, and aggregate cap.
 select * into lim from hag_private.sms_budget_limits where singleton for update;
 d:=(clock_timestamp() at time zone 'America/Chicago')::date;mon:=date_trunc('month',d::timestamp)::date;
 if lim.singleton is null or lim.daily_segments is null or lim.monthly_segments is null
 or exists(select 1 from hag_private.sms_cycle_budget_reservations where ticket=p_ticket)
 or coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_day=d),0)+coalesce((select sum(segments) from hag_private.sms_cycle_budget_reservations where local_day=d),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_day=d),0)+2>lim.daily_segments
 or coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_month=mon),0)+coalesce((select sum(segments) from hag_private.sms_cycle_budget_reservations where local_month=mon),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_month=mon),0)+2>lim.monthly_segments then
  update hag_private.sms_cycle_ack set state='held',finished_at=clock_timestamp() where ticket=p_ticket;return false;
 end if;
 insert into hag_private.sms_cycle_budget_reservations(ticket,local_day,local_month,segments) values(p_ticket,d,mon,2);
 update hag_private.sms_cycle_ack set state='started',started_at=clock_timestamp() where ticket=p_ticket;
 return true;
end$dispatch$;

create function hag_private.sms_cycle_finish(p_ticket uuid,p_outcome text,p_sid text)
returns boolean language plpgsql set search_path='' as $dispatch$
declare q hag_private.sms_cycle_ack; dest text;
begin
 if p_outcome is null or p_outcome not in ('accepted','held','provider-blocked') or (p_outcome='accepted' and (p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$')) or (p_outcome<>'accepted' and p_sid is not null) then return false;end if;
 select m.destination into dest from hag_private.sms_cycle_ack a join hag_private.hag_contact_methods m on m.id=a.method_id where a.ticket=p_ticket;
 if dest is null then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||dest,0));
 select * into q from hag_private.sms_cycle_ack where ticket=p_ticket for update;
 if q.state='accepted' then return p_outcome='accepted' and q.provider_sid=p_sid;end if;
 if q.state not in ('started','held') or q.started_at is null or not exists(select 1 from hag_private.sms_cycle_budget_reservations where ticket=p_ticket) then return false;end if;
 -- Late provider opt-out remains authoritative even if a STOP has already held the attempt.
 if p_outcome='provider-blocked' then
  perform hag_private.campaign_block_sms(q.method_id,dest);
  update hag_private.sms_cycle_ack set state='held',review_required=true,finished_at=clock_timestamp() where ticket=p_ticket;return true;
 end if;
 if p_outcome='held' then
  update hag_private.sms_cycle_ack set state='held',review_required=true,finished_at=clock_timestamp() where ticket=p_ticket;return true;
 end if;
 -- Held attempts require independent review; do not silently revive them.
 if q.state<>'started' then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-provider-sid:'||p_sid,0));
 if exists(select 1 from hag_private.sms_confirmation_outbox where provider_sid=p_sid)
 or exists(select 1 from hag_private.campaign_delivery_queue where channel='sms' and receipt=p_sid)
 or exists(select 1 from hag_private.sms_cycle_ack where provider_sid=p_sid) then
  update hag_private.sms_cycle_ack set state='held',review_required=true,finished_at=clock_timestamp() where ticket=p_ticket;return false;
 end if;
 update hag_private.sms_cycle_ack set state='accepted',provider_sid=p_sid,delivery_status='accepted',finished_at=clock_timestamp() where ticket=p_ticket;
 return true;
end$dispatch$;
revoke execute on function hag_private.sms_cycle_send_eligible(uuid),hag_private.sms_cycle_claim(uuid),hag_private.sms_cycle_start(uuid),hag_private.sms_cycle_finish(uuid,text,text) from public,anon,authenticated,service_role,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;

-- Cross-lane collision fence for review only, including late legacy finishes.
-- Acquire a normalized SID lock before checking other lanes. The caller's
-- existing destination lock is retained; do not lock other destination rows.
create function hag_private.sms_cross_lane_sid_fence()
returns trigger language plpgsql security definer set search_path='' as $sid$
declare v text;
begin
 if tg_table_name='campaign_delivery_queue' then
  if new.channel<>'sms' then return new;end if;
  v:=new.receipt;
 else v:=new.provider_sid;
 end if;
 if v is null then return new;end if;
 if v !~ '^SM[0-9A-Fa-f]{32}$' then raise exception 'Invalid SMS provider SID';end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-sms-sid-normalized:'||lower(v),0));
 if (tg_table_name<>'sms_confirmation_outbox' and exists(select 1 from hag_private.sms_confirmation_outbox where lower(provider_sid)=lower(v)))
 or (tg_table_name<>'campaign_delivery_queue' and exists(select 1 from hag_private.campaign_delivery_queue where channel='sms' and lower(receipt)=lower(v)))
 or (tg_table_name<>'sms_cycle_ack' and exists(select 1 from hag_private.sms_cycle_ack where lower(provider_sid)=lower(v))) then
 raise exception 'SMS provider SID collision';
 end if;
 return new;
end$sid$;
revoke execute on function hag_private.sms_cross_lane_sid_fence() from public,anon,authenticated,service_role,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
create trigger sms_cycle_sid_fence before insert or update of provider_sid on hag_private.sms_cycle_ack for each row execute function hag_private.sms_cross_lane_sid_fence();
create trigger sms_legacy_sid_fence before insert or update of provider_sid on hag_private.sms_confirmation_outbox for each row execute function hag_private.sms_cross_lane_sid_fence();
create trigger sms_campaign_sid_fence before insert or update of receipt,channel on hag_private.campaign_delivery_queue for each row execute function hag_private.sms_cross_lane_sid_fence();

commit;

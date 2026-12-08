-- Review-only, disposable schema. No runtime grants or dispatch transport.
begin;
alter table hag_private.sms_cycle_ack add column reserved_at timestamptz;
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
 -- Same quota lock and reservation ledger as legacy acknowledgments and campaigns.
 select * into lim from hag_private.sms_budget_limits where singleton for update;
 d:=(clock_timestamp() at time zone 'America/Chicago')::date;mon:=date_trunc('month',d::timestamp)::date;
 if lim.singleton is null or lim.daily_segments is null or lim.monthly_segments is null
 or exists(select 1 from hag_private.sms_budget_reservations where ticket=p_ticket)
 or coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_day=d),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_day=d),0)+2>lim.daily_segments
 or coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_month=mon),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_month=mon),0)+2>lim.monthly_segments then
  update hag_private.sms_cycle_ack set state='held',finished_at=clock_timestamp() where ticket=p_ticket;return false;
 end if;
 insert into hag_private.sms_budget_reservations(ticket,local_day,local_month,segments) values(p_ticket,d,mon,2);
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
 if q.state not in ('started','held') or q.started_at is null or not exists(select 1 from hag_private.sms_budget_reservations where ticket=p_ticket) then return false;end if;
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
commit;

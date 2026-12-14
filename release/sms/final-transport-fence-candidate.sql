-- Review only, after carrier-suppression and legacy-provider-block candidates.
-- No provider credentials, runtime grants, network calls or hosted activation.
begin;
create table hag_private.sms_coverage_review(
 id uuid primary key,
 reviewer uuid not null,
 evidence_digest text not null unique check(evidence_digest ~ '^[a-f0-9]{64}$'),
 observed_at timestamptz not null,
 covered_through timestamptz not null,
 health_reviewed_at timestamptz not null,
 recorded_at timestamptz not null default clock_timestamp(),
 check(covered_through<=observed_at and observed_at<=recorded_at)
);
-- An owner-approved exact payload digest is independent of the health lease.
-- No raw message body, phone number or credential is retained here.
create table hag_private.sms_transport_payload_review(
 lane text not null check(lane in ('legacy','cycle','campaign')),
 ticket uuid not null,
 method_id uuid not null references hag_private.hag_contact_methods(id),
 payload_digest text not null check(payload_digest ~ '^[a-f0-9]{64}$'),
 reviewer uuid not null,
 expires_at timestamptz not null,
 primary key(lane,ticket)
);
create table hag_private.sms_transport_handoffs(
 lane text not null check(lane in ('legacy','cycle','campaign')),
 ticket uuid not null,
 method_id uuid not null references hag_private.hag_contact_methods(id),
 coverage_id uuid not null references hag_private.sms_coverage_review(id),
 payload_digest text not null check(payload_digest ~ '^[a-f0-9]{64}$'),
 consumed_at timestamptz not null default clock_timestamp(),
 primary key(lane,ticket)
);
alter table hag_private.sms_coverage_review enable row level security;
alter table hag_private.sms_transport_handoffs enable row level security;
alter table hag_private.sms_transport_payload_review enable row level security;
revoke all on hag_private.sms_coverage_review,hag_private.sms_transport_handoffs,hag_private.sms_transport_payload_review from public,anon,authenticated,service_role,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch,hag_campaign_sms,hag_campaign_receipts;

-- No function creates coverage approval. Owner-reviewed authoritative
-- provider evidence is an unsatisfied release prerequisite, not a heartbeat.
-- No provider source has been approved to insert these rows.
create function hag_private.sms_transport_consume(p_lane text,p_ticket uuid,p_dest text,p_rendered text)
returns boolean language plpgsql set search_path='' as $fence$
declare m uuid; c uuid; started timestamptz; coverage uuid; h hag_private.sms_carrier_health; d date; mon date; p_digest text; rid uuid; mid uuid; did uuid; lim hag_private.sms_budget_limits;
begin
 if p_ticket is null or p_dest is null or p_dest !~ '^[+]1[2-9][0-9]{9}$' or p_lane is null or p_lane not in ('legacy','cycle','campaign') or p_rendered is null or octet_length(p_rendered) not between 1 and 650 then return false;end if;
 -- Same canonical digest as audited hosted campaign_start_rendered.
 p_digest:=encode(extensions.digest(jsonb_build_array('sms',p_dest,null::text,p_rendered)::text,'sha256'),'hex');
 if p_lane='cycle' then
  perform 1 from hag_private.sms_cycle_gate where singleton and enabled for share;
  if not found then return false;end if;
 end if;
 if p_lane='cycle' then
  perform 1 from hag_private.sms_release_gate where singleton and enabled for share;
  if not found then return false;end if;
 end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||p_dest,0));
 -- Match campaign_start's destination -> draft -> review -> preferences ->
 -- channel gate -> authorization -> ticket order, before reading eligibility.
 if p_lane='campaign' then
  select q.review_id,q.method_id,v.draft_id into rid,mid,did from hag_private.campaign_delivery_queue q
  join hag_private.sport_campaign_reviews v on v.id=q.review_id
  join hag_private.hag_contact_methods x on x.id=q.method_id
  where q.ticket=p_ticket and q.channel='sms' and x.channel='sms' and x.destination=p_dest;
  if rid is null or mid is null or did is null then return false;end if;
  perform 1 from hag_private.sport_announcement_drafts where id=did for share;
  perform 1 from hag_private.sport_campaign_reviews where id=rid and draft_id=did for share;
  if not found then return false;end if;
  perform 1 from hag_private.sport_preferences where method_id=mid for share;
  perform 1 from hag_private.campaign_channel_gate where channel='sms' and enabled and provider_reviewed and daily_units>0 and monthly_units>0 for share;
  if not found then return false;end if;
  perform 1 from hag_private.campaign_send_authorization where review_id=rid and authorized and channel='sms' for share;
  if not found then return false;end if;
 end if;
 if p_lane<>'cycle' then
  perform 1 from hag_private.sms_release_gate where singleton and enabled for share;
  if not found then return false;end if;
 end if;
 d:=(clock_timestamp() at time zone 'America/Chicago')::date;mon:=date_trunc('month',d::timestamp)::date;
 if p_lane='legacy' then
  select q.method_id,q.started_at into m,started from hag_private.sms_confirmation_outbox q
  join hag_private.hag_contact_methods x on x.id=q.method_id
  join hag_private.sms_budget_reservations b on b.ticket=q.ticket
  where q.ticket=p_ticket and q.state='reserved' and q.provider_sid is null and q.expires_at>clock_timestamp()
  and x.channel='sms' and x.destination=p_dest and b.segments=2 and b.local_day=d and b.local_month=mon for update of q;
 elsif p_lane='cycle' then
  select q.method_id,q.started_at,q.cycle_id into m,started,c from hag_private.sms_cycle_ack q
  join hag_private.hag_contact_methods x on x.id=q.method_id
  join hag_private.sms_cycle_budget_reservations b on b.ticket=q.ticket
  where q.ticket=p_ticket and q.state='started' and q.provider_sid is null
  and x.channel='sms' and x.destination=p_dest and b.segments=2 and b.local_day=d and b.local_month=mon for update of q;
  if c is null or not hag_private.sms_cycle_send_eligible(c) then return false;end if;
 else
  select q.method_id,q.started_at into m,started from hag_private.campaign_delivery_queue q
  join hag_private.hag_contact_methods x on x.id=q.method_id
  join hag_private.campaign_unit_reservations b on b.ticket=q.ticket and b.channel='sms' and b.review_id=q.review_id
  join hag_private.campaign_send_authorization a on a.review_id=q.review_id and a.channel='sms'
  join hag_private.sport_campaign_reviews v on v.id=q.review_id
  join hag_private.sport_announcement_drafts draft on draft.id=v.draft_id
  join hag_private.sport_preferences p on p.method_id=q.method_id and p.revision=q.revision
  where q.ticket=p_ticket and q.channel='sms' and q.state='started' and q.receipt is null and q.rendered_digest=p_digest
  and p_rendered='Heartland Athletics Group: '||btrim(q.body,(' '||chr(9)||chr(10)||chr(13)||chr(12)||chr(11)))||' Reply STOP to opt out. HELP for help.'
  and q.expires_at>clock_timestamp() and a.authorized and a.expires_at>clock_timestamp()
  and q.review_id=rid and q.method_id=mid and v.draft_id=did and v.state='approved' and v.draft_revision=draft.revision and draft.channel='sms'
  and x.channel='sms' and x.destination=p_dest and b.local_day=d and b.local_month=mon for update of q;
 end if;
 if m is null or started is null or started>clock_timestamp() or started<=clock_timestamp()-interval '5 seconds'
 or not exists(select 1 from hag_private.hag_contact_methods where id=m and verified_at is not null)
 or not exists(select 1 from hag_private.sport_preferences where method_id=m and status='active' and channel='sms')
 or not exists(select 1 from hag_private.hag_subscriptions where contact_method_id=m and status='active')
 or exists(select 1 from hag_private.hag_suppressions where contact_method_id=m and active)
 or exists(select 1 from hag_private.sms_provider_blocks where destination=p_dest)
 or not hag_private.sms_quiet_allowed(m,clock_timestamp()) then return false;end if;
 -- Check the existing global budget lock after the ticket lock; deny a
 -- subsequently withdrawn budget. No reservation is refunded.
 select * into lim from hag_private.sms_budget_limits where singleton for share;
 if not found or lim.daily_segments<=0 or lim.monthly_segments<=0 then return false;end if;
 if coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_day=d),0)+coalesce((select sum(segments) from hag_private.sms_cycle_budget_reservations where local_day=d),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_day=d),0)>lim.daily_segments
 or coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_month=mon),0)+coalesce((select sum(segments) from hag_private.sms_cycle_budget_reservations where local_month=mon),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_month=mon),0)>lim.monthly_segments then return false;end if;
 if p_lane='campaign' and exists(select 1 from hag_private.campaign_channel_gate g join hag_private.campaign_send_authorization a on a.review_id=rid where g.channel='sms' and
 (coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_day=d),0)>g.daily_units
 or coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_month=mon),0)>g.monthly_units
 or coalesce((select sum(units) from hag_private.campaign_unit_reservations where review_id=rid),0)>a.max_units)) then return false;end if;
 if not hag_private.sms_carrier_dispatch_fresh() then return false;end if;
 select * into h from hag_private.sms_carrier_health where singleton;
 -- A separately recorded coverage review must match this exact lease and
 -- remain current for the entire proposed short transport deadline.
 select id into coverage from hag_private.sms_coverage_review
 where health_reviewed_at=h.reviewed_at and reviewer=h.reviewer and observed_at>h.held_at
 and observed_at<=clock_timestamp() and covered_through>clock_timestamp()-interval '30 seconds'
 and h.healthy_until>clock_timestamp()+interval '6 seconds'
 order by recorded_at desc limit 1 for share;
 if coverage is null then return false;end if;
 perform 1 from hag_private.sms_transport_payload_review where lane=p_lane and ticket=p_ticket and method_id=m and payload_digest=p_digest and expires_at>clock_timestamp()+interval '6 seconds' for share;
 if not found then return false;end if;
 -- A blocked lock acquisition can consume the entire authorization window.
 -- Recheck after all locks, including review expiry and date rollover.
 if started<=clock_timestamp()-interval '5 seconds' or d<>(clock_timestamp() at time zone 'America/Chicago')::date
 or h.healthy_until<=clock_timestamp()+interval '6 seconds'
 or not hag_private.sms_quiet_allowed(m,clock_timestamp())
 or not exists(select 1 from hag_private.sms_coverage_review where id=coverage and covered_through>clock_timestamp()-interval '30 seconds')
 or not exists(select 1 from hag_private.sms_transport_payload_review where lane=p_lane and ticket=p_ticket and expires_at>clock_timestamp()+interval '6 seconds')
 or (p_lane='campaign' and not exists(select 1 from hag_private.campaign_send_authorization where review_id=rid and authorized and expires_at>clock_timestamp()+interval '6 seconds')) then return false;end if;
 -- Single durable handoff; ambiguous commit never retry. No budget refund.
 insert into hag_private.sms_transport_handoffs(lane,ticket,method_id,coverage_id,payload_digest) values(p_lane,p_ticket,m,coverage,p_digest)
 on conflict do nothing;
 return found;
end$fence$;
revoke all on function hag_private.sms_transport_consume(text,uuid,text,text) from public,anon,authenticated,service_role,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch,hag_campaign_sms,hag_campaign_receipts;
commit;

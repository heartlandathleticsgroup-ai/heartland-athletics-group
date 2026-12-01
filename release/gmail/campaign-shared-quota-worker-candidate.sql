-- Separate candidate AFTER campaign-delivery-queue-candidate.sql; never rerun installed baseline.
-- Owner-only, no runtime grants. Shared quota counts reservations, never refunds uncertain sends.
begin;
create function hag_private.campaign_reserve_shared(p_channel text,p_units integer,p_day date)
returns boolean language plpgsql security invoker set search_path='' as $$
declare d date; mon date; e hag_private.subscription_email_limits; s hag_private.sms_budget_limits;
begin
 if p_units is null or p_units not between 1 and 10 then return false;end if;
 if p_channel='email' then
  if p_units<>1 then return false;end if;
  -- Existing Gmail reservation uses this connection lock then quota row, UTC buckets.
  perform 1 from hag_private.gmail_connection where singleton and enabled and credential is not null for update;
  if not found then return false;end if;
  select * into e from hag_private.subscription_email_limits where singleton for update;
  if e.singleton is null then return false;end if;
  d:=(clock_timestamp() at time zone 'UTC')::date;mon:=date_trunc('month',d::timestamp)::date;
  if coalesce((select reserved from hag_private.subscription_email_quota where period='day' and bucket=d),0)+1>e.daily or coalesce((select reserved from hag_private.subscription_email_quota where period='month' and bucket=mon),0)+1>e.monthly then return false;end if;
  insert into hag_private.subscription_email_quota values('day',d,1),('month',mon,1) on conflict(period,bucket) do update set reserved=hag_private.subscription_email_quota.reserved+1;
  return true;
 elsif p_channel='sms' then
  -- Same singleton lock as acknowledgment reservation, Chicago buckets.
  select * into s from hag_private.sms_budget_limits where singleton for update;
  if s.singleton is null then return false;end if;
  d:=(clock_timestamp() at time zone 'America/Chicago')::date;mon:=date_trunc('month',d::timestamp)::date;
  if d is distinct from p_day then return false;end if;
  return coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_day=d),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_day=d),0)+p_units<=s.daily_segments
  and coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_month=mon),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_month=mon),0)+p_units<=s.monthly_segments;
 end if;
 return false;
end$$;
create or replace function hag_private.campaign_start(p_ticket uuid,p_review uuid,p_revision bigint,p_method uuid,p_channel text,p_destination text,p_subject text,p_body text)
returns boolean language plpgsql security invoker set search_path='' as $$
declare q hag_private.campaign_delivery_queue; a hag_private.campaign_send_authorization; g hag_private.campaign_channel_gate; r hag_private.sport_campaign_reviews; dest text; day_now date; mon date; units_now integer;
begin
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket;
 if q.ticket is null or q.review_id is distinct from p_review or q.revision is distinct from p_revision or q.method_id is distinct from p_method or q.channel is distinct from p_channel or q.subject is distinct from p_subject or q.body is distinct from p_body then return false;end if;
 select destination into dest from hag_private.hag_contact_methods where id=q.method_id and channel=q.channel;
 if dest is null or dest is distinct from p_destination then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:'||q.channel||':'||dest,0));
 -- Lock the same draft/review rows as approval and the current preference row.
 select * into r from hag_private.sport_campaign_reviews where id=q.review_id;
 perform 1 from hag_private.sport_announcement_drafts where id=r.draft_id for update;
 perform 1 from hag_private.sport_campaign_reviews where id=q.review_id for update;
 perform 1 from hag_private.sport_preferences where method_id=q.method_id for update;
 select * into g from hag_private.campaign_channel_gate where channel=q.channel for update;
 select * into a from hag_private.campaign_send_authorization where review_id=q.review_id for update;
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket for update;
 if q.state<>'reserved' or q.reserved_at<=clock_timestamp()-interval '30 seconds' or q.expires_at<=clock_timestamp()
 or not hag_private.campaign_channel_ready(q.channel) or not a.authorized or a.channel<>q.channel or a.expires_at<=clock_timestamp()
 or not hag_private.sport_approved_review_eligible(q.review_id,q.method_id)
 or (q.channel='sms' and not hag_private.sms_quiet_allowed(q.method_id,clock_timestamp())) then return false;end if;
 units_now:=case q.channel when 'sms' then 10 else 1 end;
 day_now:=(clock_timestamp() at time zone 'America/Chicago')::date;mon:=date_trunc('month',day_now::timestamp)::date;
 if coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel=q.channel and local_day=day_now),0)+units_now>g.daily_units
 or coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel=q.channel and local_month=mon),0)+units_now>g.monthly_units
 or coalesce((select sum(units) from hag_private.campaign_unit_reservations where review_id=q.review_id),0)+units_now>a.max_units then return false;end if;
 -- Serialize shared provider usage with existing welcome/ack paths.
 if not hag_private.campaign_reserve_shared(q.channel,units_now,day_now) then return false;end if;
 insert into hag_private.campaign_unit_reservations values(q.ticket,q.channel,q.review_id,day_now,mon,units_now);
 update hag_private.campaign_delivery_queue set state='started',started_at=clock_timestamp() where ticket=q.ticket;
 return true;
end$$;
create or replace function hag_private.sms_reserve_ack_segments(p_ticket uuid) returns boolean language plpgsql security definer set search_path='' as $$
declare lim hag_private.sms_budget_limits; d date; mon date;
begin
 -- One lock serializes quota use across every destination. No refunds after start,
 -- even when the provider response is ambiguous. No automatic retries.
 if not exists(select 1 from hag_private.sms_confirmation_outbox where ticket=p_ticket and state='reserved' and started_at is not null) then return false;end if;
 select * into lim from hag_private.sms_budget_limits where singleton for update;
 if lim.singleton is null then return false;end if;
 d:=(clock_timestamp() at time zone 'America/Chicago')::date;mon:=date_trunc('month',d::timestamp)::date;
 if exists(select 1 from hag_private.sms_budget_reservations where ticket=p_ticket) then return false;end if;
 if coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_day=d),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_day=d),0)+2>lim.daily_segments or coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_month=mon),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_month=mon),0)+2>lim.monthly_segments then return false;end if;
 insert into hag_private.sms_budget_reservations(ticket,local_day,local_month,segments) values(p_ticket,d,mon,2);
 return true;
end$$;
create table hag_private.campaign_worker_nonces(
 channel text not null check(channel in ('email','sms')), nonce uuid not null, issued_at timestamptz not null, primary key(channel,nonce)
);
alter table hag_private.campaign_worker_nonces enable row level security;
alter table hag_private.campaign_worker_nonces force row level security;
revoke all on hag_private.campaign_worker_nonces from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
create function hag_private.campaign_signed_claim(p_channel text,p_nonce uuid,p_epoch bigint)
returns jsonb language plpgsql security invoker set search_path='' as $$
begin
 if p_nonce is null or p_epoch is null or p_epoch not between 1000000000 and 9999999999 or to_timestamp(p_epoch)>clock_timestamp()+interval '5 seconds' or to_timestamp(p_epoch)<clock_timestamp()-interval '60 seconds' or not hag_private.campaign_channel_ready(p_channel) then return null;end if;
 insert into hag_private.campaign_worker_nonces values(p_channel,p_nonce,to_timestamp(p_epoch)) on conflict do nothing;
 if not found then return null;end if;
 return hag_private.campaign_claim(p_channel);
end$$;
revoke all on function hag_private.campaign_reserve_shared(text,integer,date),hag_private.campaign_signed_claim(text,uuid,bigint) from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
commit;

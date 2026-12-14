CREATE OR REPLACE FUNCTION hag_private.campaign_final_eligible(p_ticket uuid, p_channel text, p_generation bigint)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare q hag_private.campaign_delivery_queue; a hag_private.campaign_send_authorization; g hag_private.campaign_channel_gate; b hag_private.campaign_unit_reservations; dest text; d date; mo date; s hag_private.sms_budget_limits; e hag_private.subscription_email_limits; c hag_private.gmail_connection; cfg hag_private.campaign_email_sender_review;
begin
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket;
 if q.ticket is null or q.channel is distinct from p_channel then return false;end if;
 select destination into dest from hag_private.hag_contact_methods where id=q.method_id and channel=q.channel;
 if dest is null then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:'||q.channel||':'||dest,0));
 if p_channel='email' then select * into cfg from hag_private.campaign_email_sender_review where singleton for update;end if;
 perform 1 from hag_private.sport_announcement_drafts where id=(select draft_id from hag_private.sport_campaign_reviews where id=q.review_id) for update;
 perform 1 from hag_private.sport_campaign_reviews where id=q.review_id for update;
 perform 1 from hag_private.sport_preferences where method_id=q.method_id for update;
 select * into g from hag_private.campaign_channel_gate where channel=q.channel for update;
 select * into a from hag_private.campaign_send_authorization where review_id=q.review_id for update;
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket for update;
 select * into b from hag_private.campaign_unit_reservations where ticket=p_ticket;
 d:=(clock_timestamp() at time zone 'America/Chicago')::date;mo:=date_trunc('month',d::timestamp)::date;
 if q.state<>'started' or q.started_at is null or q.started_at<=clock_timestamp()-interval '30 seconds' or q.expires_at<=clock_timestamp() or q.rendered_digest is null or b.ticket is null or b.channel<>q.channel or b.review_id<>q.review_id or b.local_day<>d or b.local_month<>mo or not hag_private.campaign_channel_ready(q.channel) or a.authorized is distinct from true or a.channel<>q.channel or a.expires_at<=clock_timestamp() or not hag_private.sport_approved_review_eligible(q.review_id,q.method_id) then return false;end if;
 if (select sum(units) from hag_private.campaign_unit_reservations where channel=q.channel and local_day=d)>g.daily_units or (select sum(units) from hag_private.campaign_unit_reservations where channel=q.channel and local_month=mo)>g.monthly_units or (select sum(units) from hag_private.campaign_unit_reservations where review_id=q.review_id)>a.max_units then return false;end if;
 if p_channel='sms' then
  perform 1 from hag_private.sms_release_gate where singleton and enabled for update;
  if not found or p_generation is not null or b.units<>10 or not hag_private.sms_quiet_allowed(q.method_id,clock_timestamp()) then return false;end if;
  select * into s from hag_private.sms_budget_limits where singleton for update;
  return s.singleton is true and (select coalesce(sum(segments),0) from hag_private.sms_budget_reservations where local_day=d)+(select coalesce(sum(units),0) from hag_private.campaign_unit_reservations where channel='sms' and local_day=d)<=s.daily_segments and (select coalesce(sum(segments),0) from hag_private.sms_budget_reservations where local_month=mo)+(select coalesce(sum(units),0) from hag_private.campaign_unit_reservations where channel='sms' and local_month=mo)<=s.monthly_segments;
 elsif p_channel='email' then
  select * into c from hag_private.gmail_connection where singleton for update;
  select * into e from hag_private.subscription_email_limits where singleton for update;
  if cfg.approved is distinct from true or cfg.expires_at<=clock_timestamp() or cfg.reviewed_scope is distinct from 'https://www.googleapis.com/auth/gmail.send' or p_generation is null or cfg.generation is distinct from p_generation or c.generation is distinct from p_generation or c.enabled is distinct from true or c.credential is null or b.units<>1 or not exists(select 1 from hag_private.campaign_email_link_evidence where ticket=p_ticket and generation=p_generation) then return false;end if;
  d:=(clock_timestamp() at time zone 'UTC')::date;mo:=date_trunc('month',d::timestamp)::date;
  return (q.started_at at time zone 'UTC')::date=d and e.singleton is true and exists(select 1 from hag_private.subscription_email_quota where period='day' and bucket=d and reserved between 1 and e.daily) and exists(select 1 from hag_private.subscription_email_quota where period='month' and bucket=mo and reserved between 1 and e.monthly);
 end if;
 return false;
end$function$;

CREATE OR REPLACE FUNCTION hag_private.sms_quiet_allowed(p_method uuid, p_at timestamp with time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select coalesce((select (p_at at time zone z.zone)::time>=greatest(time '08:00',j.opens_at)
 and (p_at at time zone z.zone)::time<least(time '19:00',j.closes_at)
 and extract(isodow from p_at at time zone z.zone)::integer=any(j.allowed_weekdays)
 from hag_private.sms_recipient_timezone z join hag_private.hag_contact_methods c on c.id=z.method_id
 join hag_private.sms_jurisdiction_policy j on j.jurisdiction=z.jurisdiction
 where z.method_id=p_method and c.channel='sms' and hag_private.sms_geography_admitted(c.destination) and hag_private.sms_us_jurisdiction(z.jurisdiction) and z.verified_by is not null
 and z.verified_at<=p_at and z.verified_at>p_at-interval '30 days' and j.review_expires_at>p_at),false)
$function$;

CREATE OR REPLACE FUNCTION hag_private.sport_approved_review_eligible(p_review uuid, p_method uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select exists(select 1 from hag_private.sport_campaign_reviews r
 join hag_private.sport_campaign_plans p on p.id=r.id
 join hag_private.sport_announcement_drafts d on d.id=r.draft_id and d.revision=r.draft_revision and d.channel=p.channel and d.targets=p.targets
 join hag_private.sport_campaign_plan_recipients x on x.campaign_id=r.id and x.method_id=p_method
 join hag_private.sport_preferences s on s.method_id=x.method_id and s.revision=x.preference_revision
 cross join lateral hag_private.sport_audience_union(p.targets,p.channel) a
 where r.id=p_review and r.state='approved' and a.method_id=x.method_id)
$function$;
revoke all on function hag_private.sport_approved_review_eligible(uuid,uuid),hag_private.campaign_final_eligible(uuid,text,bigint),hag_private.sms_quiet_allowed(uuid,timestamp with time zone) from public,anon,authenticated,service_role;

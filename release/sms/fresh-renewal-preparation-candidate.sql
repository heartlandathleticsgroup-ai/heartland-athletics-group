-- Dormant renewal preparation and marketing hold; no new admission or delivery authority.
begin;
do $guard$ begin
 if not exists(select 1 from hag_private.sms_cycle_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_enrollment_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_fixed_rpc_gate where singleton and not intake_enabled and machine_enabled)
 or not exists(select 1 from hag_private.sms_release_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_practical_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)
 or not exists(select 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled)
 or exists(select 1 from hag_private.sms_native_machine_lanes where lane in ('ack','campaign') and enabled)
 or exists(select 1 from hag_private.sms_join_pending)
 or exists(select 1 from hag_private.sms_consent_cycles where confirmed_at is null and expires_at>clock_timestamp())
 then raise exception 'Closed-state prerequisites failed';end if;
 if exists(select 1 from (values ('campaign_final_eligible','1f9d197c860574e66af9ae6afbe26482','{postgres=X/postgres}'),
('sms_quiet_allowed','33e9dd4f282d008810a40c3d3101e0c2','{postgres=X/postgres}'),
('sport_approved_review_eligible','b416d91296a6fc69be576209edad5e7d','{postgres=X/postgres}')) v(name,definition_hash,acl) where not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hag_private' and p.proname=v.name and md5(pg_get_functiondef(p.oid))=v.definition_hash and p.proacl::text=v.acl and pg_get_userbyid(p.proowner)='postgres')) then raise exception 'Reviewed definitions changed';end if;
end $guard$;
-- Exact actor-linked active cycle with an expired, never attempted acknowledgment.
-- This is an evidence predicate, NOT staging authority or an alternate send route.
create function hag_private.sms_active_renewal_prior(p_actor uuid,p_method uuid,p_at timestamptz) returns uuid
language sql stable set search_path='' as $$
 select (array_agg(c.id))[1]
 from hag_private.sms_consent_cycles c
 join hag_private.sms_cycle_review r on r.id=c.review_id and r.method_id=c.method_id
 join hag_private.sms_cycle_ack a on a.cycle_id=c.id and a.method_id=c.method_id
 join hag_private.hag_contact_methods m on m.id=c.method_id
 join hag_private.sport_preferences p on p.method_id=m.id
 where p_actor is not null and p_at is not null and m.id=p_method and r.reviewer=p_actor
 and m.channel='sms' and m.verified_at is not null and hag_private.sms_geography_admitted(m.destination)
 and p.status='active' and p.revision=c.revision+2 and p.sports=c.sports and p.update_types=c.updates
 and c.confirmed_at is not null and c.confirmed_at+interval '15 minutes'<=p_at
 and a.state='cancelled' and a.finished_at>=c.confirmed_at+interval '15 minutes' and a.finished_at<=p_at
 and a.ticket is null and a.reserved_at is null and a.started_at is null and a.provider_sid is null and a.delivery_status is null and not a.review_required
 and exists(select 1 from hag_private.hag_subscriptions x where x.contact_method_id=m.id and x.status='active')
 and not exists(select 1 from hag_private.hag_suppressions x where x.contact_method_id=m.id and x.active)
 and not exists(select 1 from hag_private.sms_provider_blocks x where x.destination=m.destination)
 and not exists(select 1 from hag_private.sms_join_pending x where x.destination=m.destination)
 and not exists(select 1 from hag_private.sms_consent_cycles x where x.method_id=m.id and x.confirmed_at is null and x.expires_at>p_at)
 and not exists(select 1 from hag_private.sms_confirmation_outbox x where x.method_id=m.id and x.state in ('queued','reserved','started','held'))
 and not exists(select 1 from hag_private.sms_cycle_ack x where x.method_id=m.id and x.state in ('queued','reserved','started','held'))
 and not exists(select 1 from hag_private.campaign_delivery_queue x where x.method_id=m.id and x.channel='sms' and x.state in ('queued','reserved','started','held'))
 having count(*)=1
$$;
-- Conservative campaign hold: require receipt evidence for the current confirmed cycle,
-- not merely API acceptance, older consent, or a queued/cancelled acknowledgment.
-- Legacy recipients lacking cycle delivery evidence remain held pending reviewed migration.
create function hag_private.sms_marketing_confirmation_complete(p_method uuid) returns boolean
language sql stable set search_path='' as $$
 select exists(select 1 from hag_private.sms_consent_cycles c
 join hag_private.sms_cycle_ack a on a.cycle_id=c.id and a.method_id=c.method_id
 join hag_private.sport_preferences p on p.method_id=c.method_id
 join hag_private.hag_contact_methods m on m.id=p.method_id
 where m.id=p_method and m.channel='sms' and p.status='active' and p.revision=c.revision+2
 and p.sports=c.sports and p.update_types=c.updates and c.confirmed_at is not null
 and a.state='accepted' and a.provider_sid is not null and a.delivery_status='delivered' and a.started_at is not null and not a.review_required
 and not exists(select 1 from hag_private.sms_consent_cycles n where n.method_id=m.id and n.revision>c.revision)
 and not exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.active)
 and not exists(select 1 from hag_private.sms_provider_blocks b where b.destination=m.destination))
$$;
-- Require a current exact Illinois policy and enough quiet-hour margin for admission and acknowledgment.
-- A positive result only establishes policy timing; never authorizes dispatch or substitutes provider acceptance.
create function hag_private.sms_il_renewal_window_ready(p_method uuid,p_at timestamptz) returns boolean
language sql stable set search_path='' as $$
 select coalesce(exists(select 1 from hag_private.sms_recipient_timezone z
 join hag_private.sms_jurisdiction_policy j on j.jurisdiction=z.jurisdiction
 where z.method_id=p_method and z.jurisdiction='IL' and z.zone='America/Chicago'
 and j.opens_at=time '09:00' and j.closes_at=time '19:00' and j.allowed_weekdays @> array[1,2,3,4,5,6,7]
 and hag_private.sms_quiet_allowed(p_method,p_at)
 and hag_private.sms_quiet_allowed(p_method,p_at+interval '30 minutes')),false)
$$;
revoke all on function hag_private.sms_active_renewal_prior(uuid,uuid,timestamptz),hag_private.sms_marketing_confirmation_complete(uuid),hag_private.sms_il_renewal_window_ready(uuid,timestamptz) from public,anon,authenticated,service_role;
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
 where r.id=p_review and r.state='approved' and a.method_id=x.method_id
 and (p.channel<>'sms' or hag_private.sms_marketing_confirmation_complete(p_method)))
$function$;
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
  if not found or p_generation is not null or b.units<>10 or not hag_private.sms_marketing_confirmation_complete(q.method_id) or not hag_private.sms_quiet_allowed(q.method_id,clock_timestamp()) then return false;end if;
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
commit;

-- Synthetic additional dependency tables for actual SMS campaign function replay.
-- No real credential, subscriber, campaign or configuration data; email branch not invoked.
create table hag_private.campaign_final_send_fence(ticket uuid primary key,broker_read_at timestamptz,authorized_at timestamptz);
create table hag_private.campaign_worker_nonces(channel text,nonce uuid,issued_at timestamptz,primary key(channel,nonce));
create table hag_private.sport_campaign_plan_recipients(campaign_id uuid,method_id uuid,preference_revision bigint,primary key(campaign_id,method_id));
create table hag_private.subscription_email_limits(singleton boolean primary key,daily integer,monthly integer);
create table hag_private.gmail_connection(singleton boolean primary key,generation bigint,enabled boolean,credential text,key_version text);
create table hag_private.campaign_email_sender_review(singleton boolean primary key,generation bigint,postal_footer text,approved boolean,expires_at timestamptz,reviewed_scope text);
CREATE OR REPLACE FUNCTION hag_private.sport_target_valid(p_sport text, p_update text, p_channel text)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select coalesce(p_channel in ('email','sms') and exists(select 1 from hag_private.sport_update_types t where t.code=p_update and
 case when p_sport is null then t.scope in ('general','either') else t.scope in ('sport','either') or t.scope='basketball' and p_sport='basketball' end)
 and (p_sport is null or exists(select 1 from hag_private.sport_catalog where code=p_sport and active)),false)
$function$;

CREATE OR REPLACE FUNCTION hag_private.sport_audience(p_sport text, p_update text, p_channel text)
 RETURNS TABLE(method_id uuid)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select p.method_id from hag_private.sport_preferences p join hag_private.hag_contact_methods m on m.id=p.method_id and m.channel=p.channel
 where hag_private.sport_target_valid(p_sport,p_update,p_channel) and p.channel=p_channel and p.status='active'
 and p_update=any(p.update_types) and (p_sport is null or p_sport=any(p.sports) or 'all-sports'=any(p.sports))
 and (p_channel='email' or m.verified_at is not null)
 and exists(select 1 from hag_private.hag_subscriptions s where s.contact_method_id=p.method_id and s.channel=p_channel and s.status='active')
 and not exists(select 1 from hag_private.hag_suppressions x where x.contact_method_id=p.method_id and x.active)
 and (p_channel<>'sms' or not exists(select 1 from hag_private.sms_provider_blocks b where b.destination=m.destination))
$function$;

CREATE OR REPLACE FUNCTION hag_private.sport_audience_union(p_targets jsonb, p_channel text)
 RETURNS TABLE(method_id uuid)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
begin
 if p_targets is null or jsonb_typeof(p_targets)<>'array' or jsonb_array_length(p_targets) not between 1 and 30 then raise exception 'Invalid audience rules';end if;
 if exists(select 1 from jsonb_array_elements(p_targets) v where jsonb_typeof(v)<>'object' or not (v ? 'sport' and v ? 'update') or (v - 'sport' - 'update')<>'{}'::jsonb or not hag_private.sport_target_valid(v->>'sport',v->>'update',p_channel)) then raise exception 'Invalid audience rules';end if;
 return query select distinct a.method_id from jsonb_array_elements(p_targets) v cross join lateral hag_private.sport_audience(v->>'sport',v->>'update',p_channel) a;
end$function$;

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

CREATE OR REPLACE FUNCTION hag_private.campaign_channel_ready(p_channel text)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select coalesce((select enabled and provider_reviewed and daily_units>0 and monthly_units>0
 from hag_private.campaign_channel_gate where channel=p_channel),false)
 and case p_channel when 'sms' then exists(select 1 from hag_private.sms_release_gate where singleton and enabled)
 when 'email' then exists(select 1 from hag_private.gmail_connection where singleton and enabled and credential is not null)
 else false end
$function$;

CREATE OR REPLACE FUNCTION hag_private.campaign_claim(p_channel text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare q hag_private.campaign_delivery_queue; dest text;
begin
 if not hag_private.campaign_channel_ready(p_channel) then return null;end if;
 select x.* into q from hag_private.campaign_delivery_queue x join hag_private.campaign_send_authorization a on a.review_id=x.review_id
 where x.channel=p_channel and x.state='queued' and x.expires_at>clock_timestamp()
 and a.channel=p_channel and a.authorized and a.expires_at>clock_timestamp() and a.max_units>0
 and hag_private.sport_approved_review_eligible(x.review_id,x.method_id)
 and (p_channel<>'sms' or hag_private.sms_quiet_allowed(x.method_id,clock_timestamp()))
 order by x.created_at,x.ticket limit 1 for update of x skip locked;
 if q.ticket is null then return null;end if;
 select destination into dest from hag_private.hag_contact_methods where id=q.method_id and channel=q.channel;
 if dest is null then return null;end if;
 update hag_private.campaign_delivery_queue set state='reserved',reserved_at=clock_timestamp() where ticket=q.ticket;
 return jsonb_build_object('ticket',q.ticket,'reviewId',q.review_id,'methodId',q.method_id,'revision',q.revision,'channel',q.channel,'subject',q.subject,'body',q.body,'destination',dest);
end$function$;

CREATE OR REPLACE FUNCTION hag_private.campaign_signed_claim(p_channel text, p_nonce uuid, p_epoch bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
 if p_nonce is null or p_epoch is null or p_epoch not between 1000000000 and 9999999999 or to_timestamp(p_epoch)>clock_timestamp()+interval '5 seconds' or to_timestamp(p_epoch)<clock_timestamp()-interval '60 seconds' or not hag_private.campaign_channel_ready(p_channel) then return null;end if;
 insert into hag_private.campaign_worker_nonces values(p_channel,p_nonce,to_timestamp(p_epoch)) on conflict do nothing;
 if not found then return null;end if;
 return hag_private.campaign_claim(p_channel);
end$function$;

CREATE OR REPLACE FUNCTION hag_private.campaign_reserve_shared(p_channel text, p_units integer, p_day date)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
end$function$;

CREATE OR REPLACE FUNCTION hag_private.campaign_start(p_ticket uuid, p_review uuid, p_revision bigint, p_method uuid, p_channel text, p_destination text, p_subject text, p_body text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
end$function$;

CREATE OR REPLACE FUNCTION hag_private.campaign_start_rendered(p_ticket uuid, p_review uuid, p_revision bigint, p_method uuid, p_channel text, p_destination text, p_rendered text, p_rendered_subject text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare q hag_private.campaign_delivery_queue; expected text; subj text;
begin
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket;
 if q.ticket is null or q.channel<>'sms' or p_channel is distinct from q.channel then return false;end if;
 if q.channel='sms' then
  expected:='Heartland Athletics Group: '||btrim(q.body,(' '||chr(9)||chr(10)||chr(13)||chr(12)||chr(11)))||' Reply STOP to opt out. HELP for help.';
  if octet_length(expected)>650 or p_rendered_subject is not null then return false;end if;
 else
  expected:=btrim(q.body,(' '||chr(9)||chr(10)||chr(13)||chr(12)||chr(11)))||E'\n\nHeartland Athletics Group\n[Verified business mailing address]\n[Manage preferences] | [Unsubscribe]';
  subj:=btrim(q.subject,(' '||chr(9)||chr(10)||chr(13)||chr(12)||chr(11)));
  if p_rendered_subject is distinct from subj then return false;end if;
 end if;
 if p_rendered is distinct from expected then return false;end if;
 if not hag_private.campaign_start(p_ticket,p_review,p_revision,p_method,p_channel,p_destination,q.subject,q.body) then return false;end if;
 update hag_private.campaign_delivery_queue set rendered_digest=encode(extensions.digest(jsonb_build_array(p_channel,p_destination,p_rendered_subject,p_rendered)::text,'sha256'),'hex') where ticket=p_ticket;
 return true;
end$function$;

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

CREATE OR REPLACE FUNCTION hag_private.campaign_final_authorize(p_ticket uuid, p_channel text, p_generation bigint, p_dest text, p_subject text, p_body text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare q hag_private.campaign_delivery_queue; dest text;
begin
 if p_body is null or length(p_body)>12000 or p_dest is null then return false;end if;
 if hag_private.campaign_final_eligible(p_ticket,p_channel,p_generation) is distinct from true then return false;end if;
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket;
 select destination into dest from hag_private.hag_contact_methods where id=q.method_id and channel=q.channel;
 if dest is distinct from p_dest or q.rendered_digest is distinct from encode(extensions.digest(jsonb_build_array(p_channel,p_dest,p_subject,p_body)::text,'sha256'),'hex') then return false;end if;
 if p_channel='email' then
  update hag_private.campaign_final_send_fence set authorized_at=clock_timestamp() where ticket=p_ticket and broker_read_at is not null and authorized_at is null and broker_read_at>clock_timestamp()-interval '20 seconds';
  return found;
 elsif p_channel='sms' and p_subject is null then
  insert into hag_private.campaign_final_send_fence(ticket,authorized_at) values(p_ticket,clock_timestamp()) on conflict do nothing;
  return found;
 end if;
 return false;
end$function$;

CREATE OR REPLACE FUNCTION hag_private.campaign_finish(p_ticket uuid, p_outcome text, p_receipt text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
 if p_outcome is null or p_outcome not in ('accepted','cancelled','held') or (p_outcome='accepted' and (p_receipt is null or p_receipt !~ '^[A-Za-z0-9_-]{1,128}$')) or (p_outcome<>'accepted' and p_receipt is not null) then return false;end if;
 update hag_private.campaign_delivery_queue set state=p_outcome,receipt=p_receipt,finished_at=clock_timestamp()
 where ticket=p_ticket and ((state='started' and p_outcome in ('accepted','held')) or (state='reserved' and p_outcome in ('cancelled','held')));
 return found;
end$function$;

CREATE OR REPLACE FUNCTION hag_private.campaign_finish_provider(p_ticket uuid, p_channel text, p_outcome text, p_receipt text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare q hag_private.campaign_delivery_queue; dest text; e record;
begin
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket;
 if q.ticket is null or q.channel is distinct from p_channel then return false;end if;
 select destination into dest from hag_private.hag_contact_methods where id=q.method_id;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:'||q.channel||':'||dest,0));
 if p_outcome='accepted' and q.channel='sms' then
  if p_receipt is null or p_receipt !~ '^SM[0-9A-Fa-f]{32}$' then return false;end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-provider-sid:'||p_receipt,0));
 end if;
 if p_outcome='accepted' then
  if q.rendered_digest is null or p_receipt is null then return false;end if;
  if q.channel='sms' and (p_receipt !~ '^SM[0-9A-Fa-f]{32}$' or exists(select 1 from hag_private.sms_confirmation_outbox where provider_sid=p_receipt)) then return false;end if;
  if q.channel='email' and (p_receipt !~ '^[A-Za-z0-9_-]{1,128}$' or not exists(select 1 from hag_private.campaign_email_link_evidence where ticket=p_ticket)) then return false;end if;
 end if;
 if p_outcome='provider-blocked' then
  if q.channel<>'sms' or q.state<>'started' or q.rendered_digest is null or p_receipt is not null then return false;end if;
  if not hag_private.campaign_finish(p_ticket,'held',null) then return false;end if;
  perform hag_private.campaign_block_sms(q.method_id,dest);
  update hag_private.campaign_delivery_queue set review_required=true where ticket=p_ticket;
  return true;
 end if;
 if not hag_private.campaign_finish(p_ticket,p_outcome,p_receipt) then return false;end if;
 if p_outcome='accepted' then
  update hag_private.campaign_delivery_queue set delivery_status=case p_channel when 'email' then 'accepted-not-delivered' else 'accepted' end where ticket=p_ticket;
  if p_channel='sms' then
   for e in select * from hag_private.campaign_early_receipts where provider_sid=p_receipt and method_id=q.method_id order by received_at,status,error_code loop
    if not hag_private.campaign_sms_receipt(p_receipt,dest,e.status,nullif(e.error_code,'')) then raise exception 'Campaign receipt reconciliation failed';end if;
   end loop;
   delete from hag_private.campaign_early_receipts where provider_sid=p_receipt and method_id=q.method_id;
   -- A receipt may have reached the acknowledgment lane before campaign binding.
   for e in select x.* from hag_private.sms_early_receipts x join hag_private.sms_confirmation_outbox a on a.ticket=x.ticket where x.provider_sid=p_receipt and a.method_id=q.method_id order by x.received_at,x.status,x.error_code loop
    if not hag_private.campaign_sms_receipt(p_receipt,dest,e.status,nullif(e.error_code,'')) then raise exception 'Cross-lane campaign receipt reconciliation failed';end if;
   end loop;
   delete from hag_private.sms_early_receipts x using hag_private.sms_confirmation_outbox a where a.ticket=x.ticket and a.method_id=q.method_id and x.provider_sid=p_receipt;
  end if;
 end if;
 return true;
end$function$;

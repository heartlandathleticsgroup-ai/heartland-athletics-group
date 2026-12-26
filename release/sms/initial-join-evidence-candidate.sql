-- DRAFT ONLY. First-time consent evidence integration; do not independently install.
-- No provider, delivery, scheduler, policy or authorization changes. No historical backfill.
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
 if exists(select 1 from (values ('sms_marketing_confirmation_complete','a91f741273d7c3848a0e78ea7dff95e8','{postgres=X/postgres}'),
('sms_record_inbound','a89451bffebc8d4de50966c851f628c6','{postgres=X/postgres}')) v(name,definition_hash,acl) where not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hag_private' and p.proname=v.name and md5(pg_get_functiondef(p.oid))=v.definition_hash and p.proacl::text=v.acl and pg_get_userbyid(p.proowner)='postgres')) then raise exception 'Reviewed SMS definitions changed';end if;
end $guard$;

create function hag_private.sms_launch_initial_release_ready() returns boolean
language sql immutable set search_path='' as $$select false$$;
create table hag_private.sms_initial_ack_evidence(
 method_id uuid primary key references hag_private.sms_confirmation_outbox(method_id) on delete restrict,
 consent_event_id uuid not null unique references hag_private.sport_consent_events(id) on delete restrict,
 request_id uuid not null unique,
 join_sid text not null unique references hag_private.sms_provider_events(message_sid) on delete restrict,
 revision bigint not null check(revision=2),
 sports text[] not null, updates text[] not null,
 outbox_created_at timestamptz not null
);
alter table hag_private.sms_initial_ack_evidence enable row level security;
revoke all on hag_private.sms_initial_ack_evidence from public,anon,authenticated,service_role;
create function hag_private.sms_initial_confirmation_evidence(p_method uuid) returns boolean
language sql stable set search_path='' as $$
 select exists(select 1 from hag_private.sms_initial_ack_evidence x
 join hag_private.sms_confirmation_outbox q on q.method_id=x.method_id and q.created_at=x.outbox_created_at
 join hag_private.sport_consent_events e on e.id=x.consent_event_id and e.method_id=x.method_id and e.revision=x.revision
 join hag_private.sport_preferences p on p.method_id=x.method_id and p.revision=x.revision
 join hag_private.hag_contact_methods m on m.id=x.method_id
 join hag_private.sms_provider_events j on j.message_sid=x.join_sid and j.destination=m.destination and j.kind='join'
 join hag_private.sms_delivery_state ds on ds.provider_sid=q.provider_sid
 join hag_private.sms_budget_reservations b on b.ticket=q.ticket
 join hag_private.sms_recipient_timezone z on z.method_id=x.method_id
 join hag_private.sms_jurisdiction_policy jp on jp.jurisdiction=z.jurisdiction
 where x.method_id=p_method and m.channel='sms' and m.verified_at is not null and hag_private.sms_geography_admitted(m.destination)
 and p.status='active' and p.sports=x.sports and p.update_types=x.updates
 and e.channel='sms' and e.event_kind='confirmed' and e.version='hag-sports-v1' and e.sports=x.sports and e.update_types=x.updates
 and q.state='accepted' and q.started_at>=q.created_at and q.started_at<q.expires_at and q.finished_at>=q.started_at and q.provider_sid is not null and b.segments=2
 and ds.status='delivered' and not ds.review_required
 and exists(select 1 from hag_private.sms_delivery_receipts r where r.provider_sid=q.provider_sid and r.status='delivered' and r.error_code='' and r.received_at>=q.started_at)
 and not exists(select 1 from hag_private.sms_delivery_receipts r where r.provider_sid=q.provider_sid and (r.status in ('failed','undelivered','canceled') or r.error_code<>''))
 and z.verified_by is not null and z.verified_at<=clock_timestamp() and z.verified_at>clock_timestamp()-interval '30 days' and hag_private.sms_us_jurisdiction(z.jurisdiction) and jp.review_expires_at>clock_timestamp()
 and not exists(select 1 from hag_private.sms_consent_cycles c where c.method_id=m.id)
 and exists(select 1 from hag_private.hag_subscriptions s where s.contact_method_id=m.id and s.status='active')
 and not exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.active)
 and not exists(select 1 from hag_private.sms_provider_blocks b where b.destination=m.destination))
$$;
revoke all on function hag_private.sms_launch_initial_release_ready(),hag_private.sms_initial_confirmation_evidence(uuid) from public,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION hag_private.sms_record_inbound(p_sid text, p_dest text, p_kind text, p_code text DEFAULT NULL::text, p_review text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare pending hag_private.sms_join_pending; m uuid; raw text;
begin
 if p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$' or p_dest is null or p_dest !~ '^[+]1[2-9][0-9]{9}$' or p_kind is null or p_kind not in ('stop','start','help','join','review') then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||p_dest,0));
 insert into hag_private.sms_provider_events(message_sid,destination,kind) values(p_sid,p_dest,p_kind) on conflict do nothing;
 if not found then return true;end if;
 if p_kind='stop' then
  insert into hag_private.sms_provider_blocks(destination) values(p_dest) on conflict(destination) do update set blocked_at=clock_timestamp(),provider_unblocked_at=null;
  delete from hag_private.sms_join_pending where destination=p_dest;
  select id into m from hag_private.hag_contact_methods where channel='sms' and destination=p_dest for update;
  if m is not null then
   insert into hag_private.hag_consent_events(subscription_id,event_kind,consent_version,consent_text,source,channel)
   select id,'withdrawn','hag-sports-v1','Provider-confirmed SMS revocation.','provider_stop','sms' from hag_private.hag_subscriptions where contact_method_id=m and status in ('pending','active');
   update hag_private.hag_subscriptions set status='withdrawn' where contact_method_id=m and status in ('pending','active');
   insert into hag_private.hag_suppressions(contact_method_id,reason,active) values(m,'stop',true) on conflict(contact_method_id,reason) do update set active=true;
   update hag_private.subscription_capabilities set used_at=clock_timestamp() where method_id=m and used_at is null and purpose<>'unsubscribe';
  end if;
 elsif p_kind='review' then
  -- Unknown replies might be reasonable-language opt-outs. Conservatively stop
  -- marketing while a staff member reviews the actual text. Never auto-unblock.
  insert into hag_private.sms_review_queue(message_sid,reply_text) values(p_sid,left(coalesce(p_review,''),1600));
  insert into hag_private.sms_provider_blocks(destination) values(p_dest) on conflict(destination) do update set blocked_at=clock_timestamp(),provider_unblocked_at=null;
  delete from hag_private.sms_join_pending where destination=p_dest;
  select id into m from hag_private.hag_contact_methods where channel='sms' and destination=p_dest;
  if m is not null then
   insert into hag_private.hag_suppressions(contact_method_id,reason,active) values(m,'manual',true) on conflict(contact_method_id,reason) do update set active=true;
   insert into hag_private.hag_consent_events(subscription_id,event_kind,consent_version,consent_text,source,channel)
   select id,'withdrawn','hag-sports-v1','SMS reply requires manual review; marketing withdrawn conservatively.','manual_revocation','sms' from hag_private.hag_subscriptions where contact_method_id=m and status in ('pending','active');
   update hag_private.hag_subscriptions set status='withdrawn' where contact_method_id=m and status in ('pending','active');
   update hag_private.subscription_capabilities set used_at=clock_timestamp() where method_id=m and used_at is null and purpose<>'unsubscribe';
  end if;
 elsif p_kind='start' then
  update hag_private.sms_provider_blocks set provider_unblocked_at=clock_timestamp() where destination=p_dest;
 elsif p_kind='join' then
  if not hag_private.sms_geography_admitted(p_dest) or p_code is null or p_code !~ '^[a-f0-9]{24}$' or exists(select 1 from hag_private.sms_provider_blocks where destination=p_dest) then return true;end if;
  select * into pending from hag_private.sms_join_pending where destination=p_dest and code_hash=extensions.digest(p_code,'sha256') and expires_at>clock_timestamp() for update;
  if pending.request_id is null or not hag_private.sms_launch_initial_release_ready() then return true;end if;
  -- Existing atomic sport SMS confirmation remains authoritative; the raw capability
  -- never leaves this transaction. Any failed creation/confirmation rolls back.
  raw:=hag_private.sport_sms_signup(pending.request_id,pending.display_name,true,p_dest,pending.sports,pending.updates,true,pending.version);
  if raw is null or not hag_private.sport_sms_confirm(raw) then raise exception 'SMS confirmation unavailable';end if;
  select id into m from hag_private.hag_contact_methods where channel='sms' and destination=p_dest;
  insert into hag_private.sms_confirmation_outbox(method_id) values(m) on conflict do nothing;
  if not found then raise exception 'Initial acknowledgment already exists';end if;
  insert into hag_private.sms_initial_ack_evidence(method_id,consent_event_id,request_id,join_sid,revision,sports,updates,outbox_created_at)
  select p.method_id,e.id,pending.request_id,p_sid,p.revision,p.sports,p.update_types,q.created_at
  from hag_private.sport_preferences p join hag_private.sport_consent_events e on e.method_id=p.method_id and e.revision=p.revision
  join hag_private.sms_confirmation_outbox q on q.method_id=p.method_id
  where p.method_id=m and p.channel='sms' and p.status='active' and p.revision=2 and p.sports=pending.sports and p.update_types=pending.updates
  and e.event_kind='confirmed' and e.channel='sms' and e.version=pending.version and e.sports=p.sports and e.update_types=p.update_types;
  if not found then raise exception 'Initial consent evidence unavailable';end if;
  delete from hag_private.sms_join_pending where request_id=pending.request_id;
 end if;
 if p_kind in ('stop','review') and m is not null then update hag_private.sms_confirmation_outbox set state='cancelled',finished_at=clock_timestamp() where method_id=m and state='queued';end if;
 return true;
end$function$;
CREATE OR REPLACE FUNCTION hag_private.sms_marketing_confirmation_complete(p_method uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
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
 or (hag_private.sms_launch_initial_release_ready() and hag_private.sms_initial_confirmation_evidence(p_method))
$function$;
commit;

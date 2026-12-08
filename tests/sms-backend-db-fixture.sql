-- Synthetic disposable PostgreSQL fixture. Actual hosted function bodies captured 2026-12-08; no production records, keys or login credentials.
create schema hag_private;
create schema extensions;
create extension pgcrypto with schema extensions;
create role anon;
create role authenticated;
create role service_role;
create role hag_sms_inbound nologin;
create role hag_sms_receipts nologin;
grant usage on schema hag_private to hag_sms_inbound,hag_sms_receipts;
create table hag_private.sms_enrollment_gate(singleton boolean primary key,enabled boolean);
insert into hag_private.sms_enrollment_gate values(true,false);
create table hag_private.sms_provider_events(message_sid text primary key,destination text,kind text);
create table hag_private.sms_provider_blocks(destination text primary key,blocked_at timestamptz default now(),provider_unblocked_at timestamptz);
create table hag_private.sms_join_pending(request_id uuid primary key,destination text unique,display_name text,sports text[],updates text[],code_hash bytea,version text,expires_at timestamptz);
create table hag_private.hag_contact_methods(id uuid primary key default gen_random_uuid(),channel text,destination text,unique(channel,destination));
create table hag_private.hag_subscriptions(id uuid primary key default gen_random_uuid(),contact_method_id uuid,status text);
create table hag_private.hag_consent_events(id uuid primary key default gen_random_uuid(),subscription_id uuid,event_kind text,consent_version text,consent_text text,source text,channel text);
create table hag_private.hag_suppressions(contact_method_id uuid,reason text,active boolean,primary key(contact_method_id,reason));
create table hag_private.sport_preferences(method_id uuid primary key,status text,revision bigint,channel text,sports text[],update_types text[],updated_at timestamptz);
create table hag_private.sport_consent_events(method_id uuid,revision bigint,channel text,sports text[],update_types text[],event_kind text,version text,wording text);
create table hag_private.subscription_capabilities(method_id uuid,used_at timestamptz,purpose text);
create table hag_private.sms_confirmation_outbox(method_id uuid primary key,state text default 'queued',finished_at timestamptz,ticket uuid,started_at timestamptz,provider_sid text unique);
create table hag_private.sms_review_queue(message_sid text primary key,reply_text text);
create table hag_private.sms_delivery_state(provider_sid text primary key,status text,review_required boolean default false,updated_at timestamptz);
create table hag_private.sms_delivery_receipts(provider_sid text,status text,error_code text,primary key(provider_sid,status,error_code));
create table hag_private.sms_budget_reservations(ticket uuid primary key);
create table hag_private.sms_early_receipts(ticket uuid,provider_sid text,status text,error_code text);
create table hag_private.campaign_delivery_queue(ticket uuid primary key,method_id uuid,channel text,state text,receipt text,delivery_status text,review_required boolean default false,started_at timestamptz,rendered_digest text);
create table hag_private.campaign_sms_receipts(ticket uuid,provider_sid text,status text,error_code text,primary key(ticket,provider_sid,status,error_code));
create table hag_private.campaign_unit_reservations(ticket uuid primary key);
create table hag_private.campaign_early_receipts(provider_sid text,method_id uuid,status text,error_code text,unique(provider_sid,method_id,status,error_code));
-- Existing deeper enrollment boundary represented by a synthetic transaction contract:
-- it cannot establish production readiness or prove actual sport signup semantics.
create function hag_private.sport_sms_signup(uuid,text,boolean,text,text[],text[],boolean,text) returns text language plpgsql as $$
declare m uuid;begin
 insert into hag_private.hag_contact_methods(channel,destination) values('sms',$4) returning id into m;
 insert into hag_private.hag_subscriptions(contact_method_id,status) values(m,'pending');
 insert into hag_private.sport_preferences(method_id,status,revision,channel,sports,update_types) values(m,'pending',1,'sms',$5,$6);
 return m::text;end$$;
create function hag_private.sport_sms_confirm(text) returns boolean language plpgsql as $$begin
 update hag_private.hag_subscriptions set status='active' where contact_method_id=$1::uuid;
 update hag_private.sport_preferences set status='active',revision=2 where method_id=$1::uuid;return found;end$$;
CREATE OR REPLACE FUNCTION hag_private.campaign_block_sms(m uuid, p_dest text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  insert into hag_private.sms_provider_blocks(destination) values(p_dest) on conflict(destination) do update set blocked_at=clock_timestamp(),provider_unblocked_at=null;
  delete from hag_private.sms_join_pending where destination=p_dest;
  insert into hag_private.hag_consent_events(subscription_id,event_kind,consent_version,consent_text,source,channel)
   select id,'withdrawn','hag-sports-v1','Provider status reported blocked SMS destination.','provider_stop','sms' from hag_private.hag_subscriptions where contact_method_id=m and status in ('pending','active');
  update hag_private.hag_subscriptions set status='withdrawn' where contact_method_id=m and status in ('pending','active');
  insert into hag_private.hag_suppressions(contact_method_id,reason,active) values(m,'stop',true) on conflict(contact_method_id,reason) do update set active=true;
  update hag_private.subscription_capabilities set used_at=clock_timestamp() where method_id=m and used_at is null and purpose<>'unsubscribe';
end$function$
;

CREATE OR REPLACE FUNCTION hag_private.campaign_receive_receipt(p_sid text, p_dest text, p_status text, p_error text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare m uuid;
begin
 if p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$' or p_dest is null or p_dest !~ '^[+]1[2-9][0-9]{9}$' or p_status is null or p_status not in ('accepted','queued','sending','sent','delivered','undelivered','failed','canceled') or (p_error is not null and p_error !~ '^[0-9]{1,8}$') then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||p_dest,0));
 -- Known SID must match destination. Never rebind a known provider ID.
 if exists(select 1 from hag_private.campaign_delivery_queue where channel='sms' and receipt=p_sid) then
  return hag_private.campaign_sms_receipt(p_sid,p_dest,p_status,p_error);
 end if;
 if exists(select 1 from hag_private.sms_confirmation_outbox where provider_sid=p_sid) then
  return hag_private.sms_receive_receipt(p_sid,p_dest,p_status,p_error);
 end if;
 select id into m from hag_private.hag_contact_methods where channel='sms' and destination=p_dest;
 if m is null then return false;end if;
 if not exists(select 1 from hag_private.campaign_delivery_queue q join hag_private.campaign_unit_reservations b on b.ticket=q.ticket where q.method_id=m and q.channel='sms' and q.state in ('started','held') and q.started_at>clock_timestamp()-interval '24 hours' and q.rendered_digest is not null and q.receipt is null) then
  return hag_private.sms_receive_receipt(p_sid,p_dest,p_status,p_error);
 end if;
 -- Signed opt-out takes precedence even if quarantine full; no consent restoration.
 if p_error='21610' then perform hag_private.campaign_block_sms(m,p_dest);end if;
 if exists(select 1 from hag_private.campaign_early_receipts where provider_sid=p_sid and method_id=m and status=p_status and error_code=coalesce(p_error,'')) then return true;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-campaign-early-receipt-cap',0));
 if (select count(*) from hag_private.campaign_early_receipts where provider_sid=p_sid)>=32 or (select count(*) from hag_private.campaign_early_receipts where method_id=m)>=128 or (select count(*) from hag_private.campaign_early_receipts)>=5000 then return false;end if;
 insert into hag_private.campaign_early_receipts(provider_sid,method_id,status,error_code) values(p_sid,m,p_status,coalesce(p_error,'')) on conflict do nothing;
 return true;
end$function$
;

CREATE OR REPLACE FUNCTION hag_private.campaign_sms_receipt(p_sid text, p_dest text, p_status text, p_error text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare m uuid; t uuid; old_status text; old_rank int; new_rank int;
begin
 if p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$' or p_dest is null or p_dest !~ '^[+]1[2-9][0-9]{9}$' or p_status is null or p_status not in ('accepted','queued','sending','sent','delivered','undelivered','failed','canceled') or (p_error is not null and p_error !~ '^[0-9]{1,8}$') then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||p_dest,0));
 select q.ticket,q.method_id,q.delivery_status into t,m,old_status from hag_private.campaign_delivery_queue q join hag_private.hag_contact_methods c on c.id=q.method_id where q.channel='sms' and q.state='accepted' and q.receipt=p_sid and c.channel='sms' and c.destination=p_dest for update of q;
 if t is null or old_status is null then return false;end if;
 insert into hag_private.campaign_sms_receipts(ticket,provider_sid,status,error_code) values(t,p_sid,p_status,coalesce(p_error,'')) on conflict do nothing;
 if not found then return true;end if;
 old_rank:=case old_status when 'accepted' then 0 when 'queued' then 1 when 'sending' then 2 when 'sent' then 3 else 4 end;
 new_rank:=case p_status when 'accepted' then 0 when 'queued' then 1 when 'sending' then 2 when 'sent' then 3 else 4 end;
 update hag_private.campaign_delivery_queue set delivery_status=case when new_rank>old_rank then p_status else old_status end,review_required=review_required or (old_rank=4 and new_rank=4 and old_status<>p_status) or (p_error='21610') is true where ticket=t;
 if p_error='21610' then perform hag_private.campaign_block_sms(m,p_dest);end if;
 return true;
end$function$
;

CREATE OR REPLACE FUNCTION hag_private.sms_inbound_event(p_sid text, p_dest text, p_kind text, p_code text, p_review text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare enabled_now boolean;
begin
 if p_kind='join' then
  select enabled into enabled_now from hag_private.sms_enrollment_gate where singleton for share;
  if enabled_now is distinct from true then return true;end if;
 end if;
 -- STOP and manual review remain independent from signup and delivery gates.
 return hag_private.sms_record_inbound(p_sid,p_dest,p_kind,p_code,p_review);
end$function$
;

CREATE OR REPLACE FUNCTION hag_private.sms_receive_receipt(p_sid text, p_dest text, p_status text, p_error text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare j uuid;
begin
 if p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$' or p_dest is null or p_dest !~ '^[+]1[2-9][0-9]{9}$' or p_status is null or p_status not in ('accepted','queued','sending','sent','delivered','undelivered','failed','canceled') or (p_error is not null and p_error !~ '^[0-9]{1,8}$') then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||p_dest,0));
 if hag_private.sms_record_delivery(p_sid,p_dest,p_status,p_error) then return true;end if;
 -- An already bound SID for a different destination must never enter quarantine.
 if exists(select 1 from hag_private.sms_confirmation_outbox where provider_sid=p_sid) then return false;end if;
 select q.ticket into j from hag_private.sms_confirmation_outbox q join hag_private.hag_contact_methods c on c.id=q.method_id where c.channel='sms' and c.destination=p_dest and q.state in ('reserved','held') and q.started_at>clock_timestamp()-interval '24 hours' and q.provider_sid is null and exists(select 1 from hag_private.sms_budget_reservations b where b.ticket=q.ticket) for update of q;
 if j is null then return false;end if;
 if exists(select 1 from hag_private.sms_early_receipts where ticket=j and provider_sid=p_sid and status=p_status and error_code=coalesce(p_error,'')) then return true;end if;
 -- Signed 21610 on a started attempt is sufficient for conservative destination
 -- suppression, even before SID binding. Never use a receipt to restore consent.
 if p_error='21610' then
  insert into hag_private.sms_provider_blocks(destination) values(p_dest) on conflict(destination) do update set blocked_at=clock_timestamp(),provider_unblocked_at=null;
  delete from hag_private.sms_join_pending where destination=p_dest;
  insert into hag_private.hag_consent_events(subscription_id,event_kind,consent_version,consent_text,source,channel)
   select s.id,'withdrawn','hag-sports-v1','Early signed provider receipt reported blocked destination.','provider_stop','sms' from hag_private.hag_subscriptions s join hag_private.hag_contact_methods c on c.id=s.contact_method_id where c.channel='sms' and c.destination=p_dest and s.status in ('pending','active');
  update hag_private.hag_subscriptions s set status='withdrawn' from hag_private.hag_contact_methods c where c.id=s.contact_method_id and c.channel='sms' and c.destination=p_dest and s.status in ('pending','active');
  insert into hag_private.hag_suppressions(contact_method_id,reason,active) select id,'stop',true from hag_private.hag_contact_methods where channel='sms' and destination=p_dest on conflict(contact_method_id,reason) do update set active=true;
  update hag_private.subscription_capabilities k set used_at=clock_timestamp() from hag_private.hag_contact_methods c where c.id=k.method_id and c.channel='sms' and c.destination=p_dest and k.used_at is null and k.purpose<>'unsubscribe';
 end if;
 -- Suppression above must persist even when quarantine capacity is exhausted.
 if (select count(*) from hag_private.sms_early_receipts where ticket=j)>=32 then return false;end if;
 insert into hag_private.sms_early_receipts(ticket,provider_sid,status,error_code) values(j,p_sid,p_status,coalesce(p_error,''));
 return true;
end$function$
;

CREATE OR REPLACE FUNCTION hag_private.sms_record_delivery(p_sid text, p_dest text, p_status text, p_error text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m uuid; old_status text; old_rank integer; new_rank integer;
begin
 if p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$' or p_dest is null or p_dest !~ '^[+]1[2-9][0-9]{9}$' or p_status is null or p_status not in ('accepted','queued','sending','sent','delivered','undelivered','failed','canceled') or (p_error is not null and p_error !~ '^[0-9]{1,8}$') then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||p_dest,0));
 select q.method_id into m from hag_private.sms_confirmation_outbox q join hag_private.hag_contact_methods c on c.id=q.method_id where q.provider_sid=p_sid and q.state='accepted' and c.channel='sms' and c.destination=p_dest for update of q;
 -- Unknown or early receipt is NOT attributed to a subscriber. Adapter returns 503;
 -- production must reconcile early/lost callbacks against the provider API before release.
 if m is null then return false;end if;
 insert into hag_private.sms_delivery_state(provider_sid,status) values(p_sid,'accepted') on conflict do nothing;
 select status into old_status from hag_private.sms_delivery_state where provider_sid=p_sid for update;
 insert into hag_private.sms_delivery_receipts(provider_sid,status,error_code) values(p_sid,p_status,coalesce(p_error,'')) on conflict do nothing;
 if not found then return true;end if;
 old_rank:=case old_status when 'accepted' then 0 when 'queued' then 1 when 'sending' then 2 when 'sent' then 3 else 4 end;
 new_rank:=case p_status when 'accepted' then 0 when 'queued' then 1 when 'sending' then 2 when 'sent' then 3 else 4 end;
 update hag_private.sms_delivery_state set status=case when new_rank>old_rank then p_status else old_status end,
 review_required=review_required or (old_rank=4 and new_rank=4 and old_status<>p_status) or p_error='21610' is true,
 updated_at=clock_timestamp() where provider_sid=p_sid;
 -- Explicit provider opt-out error must suppress even if delivery statuses conflict.
 if p_error='21610' then
  insert into hag_private.sms_provider_blocks(destination) values(p_dest) on conflict(destination) do update set blocked_at=clock_timestamp(),provider_unblocked_at=null;
  delete from hag_private.sms_join_pending where destination=p_dest;
  insert into hag_private.hag_consent_events(subscription_id,event_kind,consent_version,consent_text,source,channel)
   select id,'withdrawn','hag-sports-v1','Provider status reported blocked SMS destination.','provider_stop','sms' from hag_private.hag_subscriptions where contact_method_id=m and status in ('pending','active');
  update hag_private.hag_subscriptions set status='withdrawn' where contact_method_id=m and status in ('pending','active');
  insert into hag_private.hag_suppressions(contact_method_id,reason,active) values(m,'stop',true) on conflict(contact_method_id,reason) do update set active=true;
  update hag_private.subscription_capabilities set used_at=clock_timestamp() where method_id=m and used_at is null and purpose<>'unsubscribe';
 end if;
 return true;
end$function$
;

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
  if p_code is null or p_code !~ '^[a-f0-9]{24}$' or exists(select 1 from hag_private.sms_provider_blocks where destination=p_dest) then return true;end if;
  select * into pending from hag_private.sms_join_pending where destination=p_dest and code_hash=extensions.digest(p_code,'sha256') and expires_at>clock_timestamp() for update;
  if pending.request_id is null then return true;end if;
  -- Existing atomic sport SMS confirmation remains authoritative; the raw capability
  -- never leaves this transaction. Any failed creation/confirmation rolls back.
  raw:=hag_private.sport_sms_signup(pending.request_id,pending.display_name,true,p_dest,pending.sports,pending.updates,true,pending.version);
  if raw is null or not hag_private.sport_sms_confirm(raw) then raise exception 'SMS confirmation unavailable';end if;
  select id into m from hag_private.hag_contact_methods where channel='sms' and destination=p_dest;
  insert into hag_private.sms_confirmation_outbox(method_id) values(m) on conflict do nothing;
  delete from hag_private.sms_join_pending where request_id=pending.request_id;
 end if;
 if p_kind in ('stop','review') and m is not null then update hag_private.sms_confirmation_outbox set state='cancelled',finished_at=clock_timestamp() where method_id=m and state='queued';end if;
 return true;
end$function$
;

CREATE OR REPLACE FUNCTION hag_private.sport_suppression_withdraw()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare p hag_private.sport_preferences;
begin
 if new.active then
 update hag_private.sport_preferences set status='withdrawn',revision=revision+1,updated_at=clock_timestamp() where method_id=new.contact_method_id and status<>'withdrawn' returning * into p;
 if p.method_id is not null then
 insert into hag_private.sport_consent_events(method_id,revision,channel,sports,update_types,event_kind,version,wording) values(p.method_id,p.revision,p.channel,p.sports,p.update_types,'withdrawn','hag-sports-v1','Channel suppression applied.');
 end if;
 end if;
 return new;
end$function$
;

create trigger sport_suppression_withdraw after insert or update of active on hag_private.hag_suppressions for each row execute function hag_private.sport_suppression_withdraw();
revoke execute on all functions in schema hag_private from public;
grant execute on function hag_private.sms_inbound_event(text,text,text,text,text) to hag_sms_inbound;
grant execute on function hag_private.sms_receive_receipt(text,text,text,text) to hag_sms_receipts;

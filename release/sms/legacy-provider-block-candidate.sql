-- Review-only replacement of audited baseline bodies; preserve signatures, security mode and existing ACL.
-- Apply only after exact hosted source/ACL comparison and explicit approval. No grants.
begin;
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
 if p_error in ('21610','30630') then perform hag_private.campaign_block_sms(m,p_dest);end if;
 if exists(select 1 from hag_private.campaign_early_receipts where provider_sid=p_sid and method_id=m and status=p_status and error_code=coalesce(p_error,'')) then return true;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-campaign-early-receipt-cap',0));
 if (select count(*) from hag_private.campaign_early_receipts where provider_sid=p_sid)>=32 or (select count(*) from hag_private.campaign_early_receipts where method_id=m)>=128 or (select count(*) from hag_private.campaign_early_receipts)>=5000 then return false;end if;
 insert into hag_private.campaign_early_receipts(provider_sid,method_id,status,error_code) values(p_sid,m,p_status,coalesce(p_error,'')) on conflict do nothing;
 return true;
end$function$;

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
 update hag_private.campaign_delivery_queue set delivery_status=case when new_rank>old_rank then p_status else old_status end,review_required=review_required or (old_rank=4 and new_rank=4 and old_status<>p_status) or (p_error in ('21610','30630')) is true where ticket=t;
 if p_error in ('21610','30630') then perform hag_private.campaign_block_sms(m,p_dest);end if;
 return true;
end$function$;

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
 if p_error in ('21610','30630') then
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
end$function$;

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
 review_required=review_required or (old_rank=4 and new_rank=4 and old_status<>p_status) or p_error in ('21610','30630') is true,
 updated_at=clock_timestamp() where provider_sid=p_sid;
 -- Explicit provider opt-out error must suppress even if delivery statuses conflict.
 if p_error in ('21610','30630') then
  insert into hag_private.sms_provider_blocks(destination) values(p_dest) on conflict(destination) do update set blocked_at=clock_timestamp(),provider_unblocked_at=null;
  delete from hag_private.sms_join_pending where destination=p_dest;
  insert into hag_private.hag_consent_events(subscription_id,event_kind,consent_version,consent_text,source,channel)
   select id,'withdrawn','hag-sports-v1','Provider status reported blocked SMS destination.','provider_stop','sms' from hag_private.hag_subscriptions where contact_method_id=m and status in ('pending','active');
  update hag_private.hag_subscriptions set status='withdrawn' where contact_method_id=m and status in ('pending','active');
  insert into hag_private.hag_suppressions(contact_method_id,reason,active) values(m,'stop',true) on conflict(contact_method_id,reason) do update set active=true;
  update hag_private.subscription_capabilities set used_at=clock_timestamp() where method_id=m and used_at is null and purpose<>'unsubscribe';
 end if;
 return true;
end$function$;

-- Legacy router now handles both codes directly; avoid duplicate suppression.
create or replace function hag_private.sms_cycle_receipt_route(p_sid text,p_dest text,p_status text,p_error text)
returns boolean language plpgsql set search_path='' as $review$
declare m uuid;
begin
 if p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$' or p_dest is null or p_dest !~ '^[+]1[2-9][0-9]{9}$' or p_status is null or p_status not in ('accepted','queued','sending','sent','delivered','undelivered','failed','canceled') or (p_error is not null and p_error !~ '^[0-9]{1,8}$') then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||p_dest,0));
 if exists(select 1 from hag_private.sms_cycle_ack where provider_sid=p_sid) then
  return hag_private.sms_cycle_record_receipt(p_sid,p_dest,p_status,p_error);
 end if;
 if exists(select 1 from hag_private.sms_confirmation_outbox where provider_sid=p_sid)
 or exists(select 1 from hag_private.campaign_delivery_queue where channel='sms' and receipt=p_sid) then
  return hag_private.sms_webhook_receipt(p_sid,p_dest,p_status,p_error);
 end if;
 select id into m from hag_private.hag_contact_methods where channel='sms' and destination=p_dest;
 if m is not null and exists(select 1 from hag_private.sms_cycle_ack a join hag_private.sms_cycle_budget_reservations b on b.ticket=a.ticket where a.method_id=m and a.state in ('started','held') and a.started_at>clock_timestamp()-interval '24 hours' and a.provider_sid is null) then
  if exists(select 1 from hag_private.sms_cycle_unbound_receipts where provider_sid=p_sid and method_id=m and status=p_status and error_code=coalesce(p_error,'')) then return true;end if;
  if p_error in ('21610','30630') then perform hag_private.campaign_block_sms(m,p_dest);end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-cycle-unbound-receipt-cap',0));
  if (select count(*) from hag_private.sms_cycle_unbound_receipts where provider_sid=p_sid)>=32 or (select count(*) from hag_private.sms_cycle_unbound_receipts where method_id=m)>=128 or (select count(*) from hag_private.sms_cycle_unbound_receipts)>=5000 then return false;end if;
  insert into hag_private.sms_cycle_unbound_receipts(provider_sid,method_id,status,error_code) values(p_sid,m,p_status,coalesce(p_error,'')) on conflict do nothing;
  return true;
 end if;
 return hag_private.sms_webhook_receipt(p_sid,p_dest,p_status,p_error);
end$review$;


commit;

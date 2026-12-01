-- Separate disabled candidate. Existing acknowledgment capability unchanged; exact SID lock across both ledgers.
begin;
create or replace function hag_private.campaign_finish_provider(p_ticket uuid,p_channel text,p_outcome text,p_receipt text)
returns boolean language plpgsql security invoker set search_path='' as $$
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
end$$;
create or replace function hag_private.sms_finish_reconcile(p_ticket uuid,p_outcome text,p_sid text)
returns boolean language plpgsql security definer set search_path='' as $$
declare d text; r record; m uuid;
begin
 select c.destination,c.id into d,m from hag_private.sms_confirmation_outbox q join hag_private.hag_contact_methods c on c.id=q.method_id where q.ticket=p_ticket;
 if d is null then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||d,0));
 if p_outcome='accepted' then
  if p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$' then return false;end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-provider-sid:'||p_sid,0));
  if exists(select 1 from hag_private.campaign_delivery_queue where channel='sms' and receipt=p_sid) then return false;end if;
 end if;
 if not hag_private.sms_ack_finish(p_ticket,p_outcome,p_sid) then return false;end if;
 if p_outcome='accepted' then
  for r in select * from hag_private.sms_early_receipts where ticket=p_ticket and provider_sid=p_sid order by received_at,status,error_code loop
   if not hag_private.sms_record_delivery(p_sid,d,r.status,nullif(r.error_code,'')) then raise exception 'Receipt reconciliation failed';end if;
  end loop;
  delete from hag_private.sms_early_receipts where ticket=p_ticket and provider_sid=p_sid;
  for r in select * from hag_private.campaign_early_receipts where provider_sid=p_sid and method_id=m order by received_at,status,error_code loop
   if not hag_private.sms_record_delivery(p_sid,d,r.status,nullif(r.error_code,'')) then raise exception 'Cross-lane acknowledgment receipt reconciliation failed';end if;
  end loop;
  delete from hag_private.campaign_early_receipts where provider_sid=p_sid and method_id=m;
 end if;
 -- Unmatched receipts remain private, never attached to a different message.
 return true;
end$$;
commit;

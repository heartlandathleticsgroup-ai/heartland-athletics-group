alter table hag_private.sms_owner_probe add column owner_reported_at timestamptz;
create table hag_private.sms_probe_receipts(
 provider_sid text not null, status text not null, error_code text not null,
 received_at timestamptz not null default clock_timestamp(),
 primary key(provider_sid,status,error_code));
alter table hag_private.sms_probe_receipts enable row level security;
revoke all on hag_private.sms_probe_receipts from public,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION hag_private.sms_cycle_receipt_route(p_sid text, p_dest text, p_status text, p_error text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
 -- Never rebind a legacy, renewed or campaign SID to the private test.
 if exists(select from hag_private.sms_owner_probe where receipt=p_sid) then
  select r.method into m from hag_private.sms_owner_probe r
   join hag_private.hag_contact_methods h on h.id=r.method
   where r.receipt=p_sid and h.channel='sms' and h.destination=p_dest
   and r.destination_hash=extensions.digest(convert_to(p_dest,'UTF8'),'sha256')
   and r.state in ('accepted','delivered','failed','review') for update of r;
  if not found then return false;end if;
  if exists(select from hag_private.sms_probe_receipts where provider_sid=p_sid and status=p_status and error_code=coalesce(p_error,'')) then return true;end if;
  if p_error in ('21610','30630') then perform hag_private.campaign_block_sms(m,p_dest);end if;
  if (select count(*) from hag_private.sms_probe_receipts where provider_sid=p_sid)>=32 then return false;end if;
  insert into hag_private.sms_probe_receipts(provider_sid,status,error_code) values(p_sid,p_status,coalesce(p_error,'')) on conflict do nothing;
  update hag_private.sms_owner_probe set state=case
    when state='review' then state
    when p_status='delivered' and (p_error is not null or state='failed') then 'review'
    when p_status='delivered' then 'delivered'
    when p_status in ('failed','undelivered','canceled') or p_error is not null then
     case when state='delivered' then 'review' else 'failed' end
    else state end where receipt=p_sid;
  return true;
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
end$function$
;

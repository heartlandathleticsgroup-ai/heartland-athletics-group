-- Owner-only early receipt quarantine: never guess a ticket from a destination.
begin;
create table hag_private.campaign_early_receipts(
 provider_sid text not null check(provider_sid ~ '^SM[0-9A-Fa-f]{32}$'),
 method_id uuid not null references hag_private.hag_contact_methods(id),
 status text not null check(status in ('accepted','queued','sending','sent','delivered','undelivered','failed','canceled')),
 error_code text not null default '' check(error_code ~ '^([0-9]{1,8})?$'),
 received_at timestamptz not null default clock_timestamp(),
 primary key(provider_sid,method_id,status,error_code)
);
alter table hag_private.campaign_early_receipts enable row level security;
alter table hag_private.campaign_early_receipts force row level security;
revoke all on hag_private.campaign_early_receipts from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
create function hag_private.campaign_receive_receipt(p_sid text,p_dest text,p_status text,p_error text)
returns boolean language plpgsql security invoker set search_path='' as $$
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
end$$;
create or replace function hag_private.campaign_finish_provider(p_ticket uuid,p_channel text,p_outcome text,p_receipt text)
returns boolean language plpgsql security invoker set search_path='' as $$
declare q hag_private.campaign_delivery_queue; dest text; e record;
begin
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket;
 if q.ticket is null or q.channel is distinct from p_channel then return false;end if;
 select destination into dest from hag_private.hag_contact_methods where id=q.method_id;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:'||q.channel||':'||dest,0));
 if p_outcome='accepted' then
  if q.rendered_digest is null or p_receipt is null then return false;end if;
  if q.channel='sms' and (p_receipt !~ '^SM[0-9A-Fa-f]{32}$' or exists(select 1 from hag_private.sms_confirmation_outbox where provider_sid=p_receipt)) then return false;end if;
  if q.channel='email' and p_receipt !~ '^[A-Za-z0-9_-]{1,128}$' then return false;end if;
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
  end if;
 end if;
 return true;
end$$;
-- Preserve ambiguous evidence; no auto-retry, guessed attachment or deletion.
revoke all on function hag_private.campaign_receive_receipt(text,text,text,text) from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
commit;

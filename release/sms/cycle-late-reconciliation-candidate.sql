-- Review-only evidence handling; no production grants, live lookup or send.
begin;
create table hag_private.sms_cycle_unbound_receipts(
 provider_sid text not null check(provider_sid ~ '^SM[0-9A-Fa-f]{32}$'),
 method_id uuid not null references hag_private.hag_contact_methods(id),
 status text not null check(status in ('accepted','queued','sending','sent','delivered','undelivered','failed','canceled')),
 error_code text not null default '',received_at timestamptz not null default clock_timestamp(),
 primary key(provider_sid,method_id,status,error_code)
);
create table hag_private.sms_cycle_late_acceptance_evidence(
 ticket uuid primary key references hag_private.sms_cycle_ack(ticket),provider_sid text not null unique,
 reviewer uuid not null,evidence_ref text not null check(char_length(evidence_ref) between 1 and 120),
 reviewed_at timestamptz not null default clock_timestamp(),observed_at timestamptz not null,
 check(provider_sid ~ '^SM[0-9A-Fa-f]{32}$')
);
alter table hag_private.sms_cycle_unbound_receipts enable row level security;
alter table hag_private.sms_cycle_late_acceptance_evidence enable row level security;
revoke all on hag_private.sms_cycle_unbound_receipts,hag_private.sms_cycle_late_acceptance_evidence from public,anon,authenticated,service_role,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;

-- Unknown signed callbacks must not fall into legacy early-receipt inference
-- when a cycle may own the SID. Do not guess a ticket by destination.
create or replace function hag_private.sms_cycle_receipt_route(p_sid text,p_dest text,p_status text,p_error text)
returns boolean language plpgsql set search_path='' as $review$
declare m uuid; ok boolean; seen_block boolean:=false;
begin
 if p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$' or p_dest is null or p_dest !~ '^[+]1[2-9][0-9]{9}$' or p_status is null or p_status not in ('accepted','queued','sending','sent','delivered','undelivered','failed','canceled') or (p_error is not null and p_error !~ '^[0-9]{1,8}$') then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||p_dest,0));
 if exists(select 1 from hag_private.sms_cycle_ack where provider_sid=p_sid) then
  return hag_private.sms_cycle_record_receipt(p_sid,p_dest,p_status,p_error);
 end if;
 -- Detect already persisted legacy evidence before invoking its router.
 -- Replays of the same receipt must not invalidate a later reviewed consent.
 if p_error='30630' then
  select exists(select 1 from hag_private.sms_delivery_receipts where provider_sid=p_sid and status=p_status and error_code=p_error)
   or exists(select 1 from hag_private.sms_early_receipts where provider_sid=p_sid and status=p_status and error_code=p_error)
   or exists(select 1 from hag_private.campaign_sms_receipts where provider_sid=p_sid and status=p_status and error_code=p_error)
   or exists(select 1 from hag_private.campaign_early_receipts where provider_sid=p_sid and status=p_status and error_code=p_error)
  into seen_block;
 end if;
 if exists(select 1 from hag_private.sms_confirmation_outbox where provider_sid=p_sid)
 or exists(select 1 from hag_private.campaign_delivery_queue where channel='sms' and receipt=p_sid) then
  -- Preserve the raw provider code in existing receipts; block only after
  -- the established legacy router has accepted the bound or early evidence.
  ok:=hag_private.sms_webhook_receipt(p_sid,p_dest,p_status,p_error);
  if ok and p_error='30630' and not seen_block then
   select id into m from hag_private.hag_contact_methods where channel='sms' and destination=p_dest;
   if m is not null then perform hag_private.campaign_block_sms(m,p_dest);end if;
  end if;
  return ok;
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
 -- Preserve the raw provider code in existing receipts; block only after
  -- the established legacy router has accepted the bound or early evidence.
  ok:=hag_private.sms_webhook_receipt(p_sid,p_dest,p_status,p_error);
  if ok and p_error='30630' and not seen_block then
   select id into m from hag_private.hag_contact_methods where channel='sms' and destination=p_dest;
   if m is not null then perform hag_private.campaign_block_sms(m,p_dest);end if;
  end if;
  return ok;
end$review$;

-- Owner-only reconciliation after independent review of a definitive original
-- ticket-bound provider response and a matching single-SID provider lookup.
-- Never infer from callback/destination alone. No send, budget refund or consent changes.
create function hag_private.sms_cycle_review_late_acceptance(p_ticket uuid,p_sid text,p_reviewer uuid,p_evidence text,p_observed timestamptz)
returns boolean language plpgsql set search_path='' as $review$
declare q hag_private.sms_cycle_ack; dest text; r record;
begin
 if p_ticket is null or p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$' or p_reviewer is null or p_evidence is null or char_length(btrim(p_evidence)) not between 1 and 120 or p_observed is null or p_observed>clock_timestamp() then return false;end if;
 select m.destination into dest from hag_private.sms_cycle_ack a join hag_private.hag_contact_methods m on m.id=a.method_id where a.ticket=p_ticket and m.channel='sms';
 if dest is null then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||dest,0));
 select * into q from hag_private.sms_cycle_ack where ticket=p_ticket for update;
 if q.state='accepted' then return q.provider_sid=p_sid and exists(select 1 from hag_private.sms_cycle_late_acceptance_evidence where ticket=p_ticket and provider_sid=p_sid);end if;
 if q.state<>'held' or q.started_at is null or p_observed<q.started_at or not exists(select 1 from hag_private.sms_cycle_budget_reservations where ticket=p_ticket) then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-sms-sid-normalized:'||lower(p_sid),0));
 if exists(select 1 from hag_private.sms_confirmation_outbox where lower(provider_sid)=lower(p_sid)) or exists(select 1 from hag_private.campaign_delivery_queue where channel='sms' and lower(receipt)=lower(p_sid)) or exists(select 1 from hag_private.sms_cycle_ack where lower(provider_sid)=lower(p_sid)) then return false;end if;
 insert into hag_private.sms_cycle_late_acceptance_evidence(ticket,provider_sid,reviewer,evidence_ref,observed_at) values(p_ticket,p_sid,p_reviewer,btrim(p_evidence),p_observed);
 update hag_private.sms_cycle_ack set state='accepted',provider_sid=p_sid,delivery_status='accepted',review_required=true,finished_at=clock_timestamp() where ticket=p_ticket;
 for r in select status,error_code from hag_private.sms_cycle_unbound_receipts where provider_sid=p_sid and method_id=q.method_id order by received_at,status,error_code loop
  if not hag_private.sms_cycle_record_receipt(p_sid,dest,r.status,nullif(r.error_code,'')) then raise exception 'Late receipt reconciliation failed';end if;
 end loop;
 -- Retain quarantine evidence; no delete or unsuppression.
 return true;
end$review$;
revoke all on function hag_private.sms_cycle_receipt_route(text,text,text,text),hag_private.sms_cycle_review_late_acceptance(uuid,text,uuid,text,timestamptz) from public,anon,authenticated,service_role,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;

-- Reconcile callbacks that arrived before a definitive binding, for both normal
-- finishes and owner-reviewed late finishes. Never remove quarantine evidence.
create function hag_private.sms_cycle_reconcile_bound_quarantine()
returns trigger language plpgsql set search_path='' as $review$
declare dest text;r record;
begin
 if new.provider_sid is null or new.provider_sid is not distinct from old.provider_sid or new.state<>'accepted' then return new;end if;
 select destination into dest from hag_private.hag_contact_methods where id=new.method_id and channel='sms';
 if dest is null then raise exception 'Cycle receipt destination unavailable';end if;
 for r in select status,error_code from hag_private.sms_cycle_unbound_receipts where provider_sid=new.provider_sid and method_id=new.method_id order by received_at,status,error_code loop
  if not hag_private.sms_cycle_record_receipt(new.provider_sid,dest,r.status,nullif(r.error_code,'')) then raise exception 'Bound cycle receipt reconciliation failed';end if;
 end loop;
 return new;
end$review$;
revoke all on function hag_private.sms_cycle_reconcile_bound_quarantine() from public,anon,authenticated,service_role,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
create trigger sms_cycle_reconcile_bound after update of provider_sid on hag_private.sms_cycle_ack for each row execute function hag_private.sms_cycle_reconcile_bound_quarantine();

commit;

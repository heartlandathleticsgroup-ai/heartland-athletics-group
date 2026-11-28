-- Review-only incremental candidate after SMS role boundaries. No credentials or activation.
begin;
create table hag_private.sms_early_receipts(
 ticket uuid not null references hag_private.sms_confirmation_outbox(ticket),
 provider_sid text not null check(provider_sid ~ '^SM[0-9A-Fa-f]{32}$'),
 status text not null check(status in ('accepted','queued','sending','sent','delivered','undelivered','failed','canceled')),
 error_code text not null default '' check(error_code ~ '^([0-9]{1,8})?$'),
 received_at timestamptz not null default clock_timestamp(),
 primary key(ticket,provider_sid,status,error_code)
);
alter table hag_private.sms_early_receipts enable row level security;
alter table hag_private.sms_early_receipts force row level security;
revoke all on hag_private.sms_early_receipts from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_dispatch,hag_gmail_control,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
create function hag_private.sms_receive_receipt(p_sid text,p_dest text,p_status text,p_error text)
returns boolean language plpgsql security definer set search_path='' as $$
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
end$$;
create function hag_private.sms_finish_reconcile(p_ticket uuid,p_outcome text,p_sid text)
returns boolean language plpgsql security definer set search_path='' as $$
declare d text; r record;
begin
 select c.destination into d from hag_private.sms_confirmation_outbox q join hag_private.hag_contact_methods c on c.id=q.method_id where q.ticket=p_ticket;
 if d is null then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||d,0));
 if not hag_private.sms_ack_finish(p_ticket,p_outcome,p_sid) then return false;end if;
 if p_outcome='accepted' then
  for r in select * from hag_private.sms_early_receipts where ticket=p_ticket and provider_sid=p_sid order by received_at,status,error_code loop
   if not hag_private.sms_record_delivery(p_sid,d,r.status,nullif(r.error_code,'')) then raise exception 'Receipt reconciliation failed';end if;
  end loop;
  delete from hag_private.sms_early_receipts where ticket=p_ticket and provider_sid=p_sid;
 end if;
 -- Unmatched receipts remain private, never attached to a different message.
 return true;
end$$;
revoke all on function hag_private.sms_receive_receipt(text,text,text,text),hag_private.sms_finish_reconcile(uuid,text,text) from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_dispatch,hag_gmail_control,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
revoke execute on function hag_private.sms_record_delivery(text,text,text,text) from hag_sms_receipts;
revoke execute on function hag_private.sms_ack_finish(uuid,text,text) from hag_sms_dispatch;
grant execute on function hag_private.sms_receive_receipt(text,text,text,text) to hag_sms_receipts;
grant execute on function hag_private.sms_finish_reconcile(uuid,text,text) to hag_sms_dispatch;
commit;

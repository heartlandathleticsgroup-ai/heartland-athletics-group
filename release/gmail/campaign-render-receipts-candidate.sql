-- Isolated campaign receipt and exact-preview binding; no live worker grants.
begin;
alter table hag_private.campaign_delivery_queue add column rendered_digest text;
alter table hag_private.campaign_delivery_queue add column delivery_status text check(delivery_status in ('accepted-not-delivered','accepted','queued','sending','sent','delivered','undelivered','failed','canceled'));
alter table hag_private.campaign_delivery_queue add column review_required boolean not null default false;
create table hag_private.campaign_sms_receipts(
 ticket uuid not null references hag_private.campaign_delivery_queue(ticket),
 provider_sid text not null check(provider_sid ~ '^SM[0-9A-Fa-f]{32}$'),
 status text not null check(status in ('accepted','queued','sending','sent','delivered','undelivered','failed','canceled')),
 error_code text not null default '' check(error_code ~ '^([0-9]{1,8})?$'),
 received_at timestamptz not null default clock_timestamp(),primary key(ticket,provider_sid,status,error_code)
);
alter table hag_private.campaign_sms_receipts enable row level security;
alter table hag_private.campaign_sms_receipts force row level security;
revoke all on hag_private.campaign_sms_receipts from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
-- Match the existing preview renderer. ASCII whitespace trim; other boundary
-- whitespace is rejected by exact equality, not silently normalized differently.
-- Email remains a fixture preview with unusable placeholders.
create function hag_private.campaign_start_rendered(p_ticket uuid,p_review uuid,p_revision bigint,p_method uuid,p_channel text,p_destination text,p_rendered text,p_rendered_subject text)
returns boolean language plpgsql security invoker set search_path='' as $$
declare q hag_private.campaign_delivery_queue; expected text; subj text;
begin
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket;
 if q.ticket is null or p_channel is distinct from q.channel then return false;end if;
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
end$$;
create function hag_private.campaign_block_sms(m uuid,p_dest text)
returns void language plpgsql security invoker set search_path='' as $$
begin
  insert into hag_private.sms_provider_blocks(destination) values(p_dest) on conflict(destination) do update set blocked_at=clock_timestamp(),provider_unblocked_at=null;
  delete from hag_private.sms_join_pending where destination=p_dest;
  insert into hag_private.hag_consent_events(subscription_id,event_kind,consent_version,consent_text,source,channel)
   select id,'withdrawn','hag-sports-v1','Provider status reported blocked SMS destination.','provider_stop','sms' from hag_private.hag_subscriptions where contact_method_id=m and status in ('pending','active');
  update hag_private.hag_subscriptions set status='withdrawn' where contact_method_id=m and status in ('pending','active');
  insert into hag_private.hag_suppressions(contact_method_id,reason,active) values(m,'stop',true) on conflict(contact_method_id,reason) do update set active=true;
  update hag_private.subscription_capabilities set used_at=clock_timestamp() where method_id=m and used_at is null and purpose<>'unsubscribe';
end$$;
create function hag_private.campaign_finish_provider(p_ticket uuid,p_channel text,p_outcome text,p_receipt text)
returns boolean language plpgsql security invoker set search_path='' as $$
declare q hag_private.campaign_delivery_queue; dest text;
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
 if p_outcome='accepted' then update hag_private.campaign_delivery_queue set delivery_status=case p_channel when 'email' then 'accepted-not-delivered' else 'accepted' end where ticket=p_ticket;end if;
 return true;
end$$;
-- Called only by a future signature-verified receipt adapter. Unknown SID or
-- early receipt stays unbound; provider lookup/quarantine is a release blocker.
create function hag_private.campaign_sms_receipt(p_sid text,p_dest text,p_status text,p_error text)
returns boolean language plpgsql security invoker set search_path='' as $$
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
end$$;
revoke all on function hag_private.campaign_block_sms(uuid,text),hag_private.campaign_start_rendered(uuid,uuid,bigint,uuid,text,text,text,text),hag_private.campaign_finish_provider(uuid,text,text,text),hag_private.campaign_sms_receipt(text,text,text,text) from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
commit;

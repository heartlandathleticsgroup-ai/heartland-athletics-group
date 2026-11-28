-- No approved postal configuration, no grants, no real message.
begin;
create table hag_private.campaign_email_sender_review(
 singleton boolean primary key check(singleton),
 generation bigint not null,
 postal_footer text not null check(length(postal_footer) between 15 and 300 and postal_footer !~ '[[:cntrl:]]'),
 approved boolean not null default false,
 expires_at timestamptz not null
);
create table hag_private.campaign_email_link_evidence(
 ticket uuid primary key references hag_private.campaign_delivery_queue(ticket),
 manage_hash bytea not null unique,
 unsubscribe_hash bytea not null unique,
 generation bigint not null,
 created_at timestamptz not null default clock_timestamp()
);
alter table hag_private.campaign_email_sender_review enable row level security;
alter table hag_private.campaign_email_sender_review force row level security;
alter table hag_private.campaign_email_link_evidence enable row level security;
alter table hag_private.campaign_email_link_evidence force row level security;
revoke all on hag_private.campaign_email_sender_review,hag_private.campaign_email_link_evidence from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
-- One atomic owner-only reservation plus rendering. Raw tokens never persisted
-- in campaign tables or returned to a browser. No call can recreate a started job.
create function hag_private.campaign_prepare_email(p_ticket uuid,p_review uuid,p_revision bigint,p_method uuid,p_destination text,p_generation bigint)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare q hag_private.campaign_delivery_queue; cfg hag_private.campaign_email_sender_review; c hag_private.gmail_connection; manage_raw text; unsubscribe_raw text; rendered text; subj text;
begin
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket;
 if q.ticket is null or q.channel<>'email' or q.method_id is distinct from p_method or not hag_private.subscription_destination_valid('email',p_destination) then return null;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:email:'||p_destination,0));
 select * into cfg from hag_private.campaign_email_sender_review where singleton for update;
 if cfg.singleton is null or not cfg.approved or cfg.generation is distinct from p_generation or cfg.expires_at<=clock_timestamp() then return null;end if;
 -- campaign_start uses the shared Gmail connection/quota locks. A stale
 -- generation causes the entire statement to roll back, including its budget.
 if not hag_private.campaign_start(p_ticket,p_review,p_revision,p_method,'email',p_destination,q.subject,q.body) then return null;end if;
 select * into c from hag_private.gmail_connection where singleton for update;
 if not c.enabled or c.generation is distinct from p_generation or c.credential is null then raise exception 'Campaign sender review changed';end if;
 manage_raw:=hag_private.subscription_new_token(p_method,'manage');
 unsubscribe_raw:=hag_private.subscription_new_token(p_method,'unsubscribe');
 subj:=btrim(q.subject,(' '||chr(9)||chr(10)||chr(13)||chr(12)||chr(11)));
 rendered:=btrim(q.body,(' '||chr(9)||chr(10)||chr(13)||chr(12)||chr(11)))||E'\n\nHeartland Athletics Group LLC\n'||cfg.postal_footer||E'\nManage preferences: https://heartlandathleticsgroup.com/preferences/#manage:'||manage_raw||E'\nIf your management link expires, request a fresh link at https://heartlandathleticsgroup.com/preferences/.\nUnsubscribe: https://heartlandathleticsgroup.com/preferences/#unsubscribe:'||unsubscribe_raw||E'\nQuestions: info@heartlandathleticsgroup.com';
 insert into hag_private.campaign_email_link_evidence(ticket,manage_hash,unsubscribe_hash,generation) values(p_ticket,extensions.digest(manage_raw,'sha256'),extensions.digest(unsubscribe_raw,'sha256'),p_generation);
 update hag_private.campaign_delivery_queue set rendered_digest=encode(extensions.digest(jsonb_build_array('email',p_destination,subj,rendered)::text,'sha256'),'hex') where ticket=p_ticket;
 return jsonb_build_object('channel','email','destination',p_destination,'subject',subj,'body',rendered,'generation',p_generation);
end$$;
revoke all on function hag_private.campaign_prepare_email(uuid,uuid,bigint,uuid,text,bigint) from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
-- Only the recipient-specific preparation path may start a campaign email.
create or replace function hag_private.campaign_start_rendered(p_ticket uuid,p_review uuid,p_revision bigint,p_method uuid,p_channel text,p_destination text,p_rendered text,p_rendered_subject text)
returns boolean language plpgsql security invoker set search_path='' as $$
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
  if q.channel='email' and (p_receipt !~ '^[A-Za-z0-9_-]{1,128}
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
end$$; or not exists(select 1 from hag_private.campaign_email_link_evidence where ticket=p_ticket)) then return false;end if;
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
create function hag_private.campaign_email_generation()
returns bigint language sql stable security invoker set search_path='' as $$
 select c.generation from hag_private.gmail_connection c join hag_private.campaign_email_sender_review r on r.singleton=c.singleton and r.generation=c.generation where c.singleton and c.enabled and c.credential is not null and r.approved and r.expires_at>clock_timestamp()
$$;
revoke all on function hag_private.campaign_email_generation() from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
commit;

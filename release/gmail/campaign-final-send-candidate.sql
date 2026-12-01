-- REVIEW ONLY, incremental after all three installed releases. No activation.
begin;
alter table hag_private.campaign_email_sender_review add column reviewed_scope text check(reviewed_scope is null or reviewed_scope='https://www.googleapis.com/auth/gmail.send');
create table hag_private.campaign_final_send_fence(
 ticket uuid primary key references hag_private.campaign_delivery_queue(ticket),
 broker_read_at timestamptz,
 authorized_at timestamptz,
 check(broker_read_at is not null or authorized_at is not null)
);
alter table hag_private.campaign_final_send_fence enable row level security;
alter table hag_private.campaign_final_send_fence force row level security;
revoke all on hag_private.campaign_final_send_fence from public,anon,authenticated,service_role,hag_campaign_email,hag_campaign_sms,hag_campaign_receipts,hag_gmail_control,hag_gmail_dispatch,hag_subscription_runtime,hag_sms_dispatch,hag_sms_receipts,hag_email_worker;
create role hag_campaign_broker nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role hag_campaign_broker_login nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant hag_campaign_broker to hag_campaign_broker_login;
grant usage on schema hag_private to hag_campaign_broker;
-- Same lock order as campaign_start, plus current shared budget/connection.
-- Locks end before provider I/O; no exactly-once guarantee across network.
create function hag_private.campaign_final_eligible(p_ticket uuid,p_channel text,p_generation bigint)
returns boolean language plpgsql security invoker set search_path='' as $$
declare q hag_private.campaign_delivery_queue; a hag_private.campaign_send_authorization; g hag_private.campaign_channel_gate; b hag_private.campaign_unit_reservations; dest text; d date; mo date; s hag_private.sms_budget_limits; e hag_private.subscription_email_limits; c hag_private.gmail_connection; cfg hag_private.campaign_email_sender_review;
begin
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket;
 if q.ticket is null or q.channel is distinct from p_channel then return false;end if;
 select destination into dest from hag_private.hag_contact_methods where id=q.method_id and channel=q.channel;
 if dest is null then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:'||q.channel||':'||dest,0));
 if p_channel='email' then select * into cfg from hag_private.campaign_email_sender_review where singleton for update;end if;
 perform 1 from hag_private.sport_announcement_drafts where id=(select draft_id from hag_private.sport_campaign_reviews where id=q.review_id) for update;
 perform 1 from hag_private.sport_campaign_reviews where id=q.review_id for update;
 perform 1 from hag_private.sport_preferences where method_id=q.method_id for update;
 select * into g from hag_private.campaign_channel_gate where channel=q.channel for update;
 select * into a from hag_private.campaign_send_authorization where review_id=q.review_id for update;
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket for update;
 select * into b from hag_private.campaign_unit_reservations where ticket=p_ticket;
 d:=(clock_timestamp() at time zone 'America/Chicago')::date;mo:=date_trunc('month',d::timestamp)::date;
 if q.state<>'started' or q.started_at is null or q.started_at<=clock_timestamp()-interval '30 seconds' or q.expires_at<=clock_timestamp() or q.rendered_digest is null or b.ticket is null or b.channel<>q.channel or b.review_id<>q.review_id or b.local_day<>d or b.local_month<>mo or not hag_private.campaign_channel_ready(q.channel) or a.authorized is distinct from true or a.channel<>q.channel or a.expires_at<=clock_timestamp() or not hag_private.sport_approved_review_eligible(q.review_id,q.method_id) then return false;end if;
 if (select sum(units) from hag_private.campaign_unit_reservations where channel=q.channel and local_day=d)>g.daily_units or (select sum(units) from hag_private.campaign_unit_reservations where channel=q.channel and local_month=mo)>g.monthly_units or (select sum(units) from hag_private.campaign_unit_reservations where review_id=q.review_id)>a.max_units then return false;end if;
 if p_channel='sms' then
  perform 1 from hag_private.sms_release_gate where singleton and enabled for update;
  if not found or p_generation is not null or b.units<>10 or not hag_private.sms_quiet_allowed(q.method_id,clock_timestamp()) then return false;end if;
  select * into s from hag_private.sms_budget_limits where singleton for update;
  return s.singleton is true and (select coalesce(sum(segments),0) from hag_private.sms_budget_reservations where local_day=d)+(select coalesce(sum(units),0) from hag_private.campaign_unit_reservations where channel='sms' and local_day=d)<=s.daily_segments and (select coalesce(sum(segments),0) from hag_private.sms_budget_reservations where local_month=mo)+(select coalesce(sum(units),0) from hag_private.campaign_unit_reservations where channel='sms' and local_month=mo)<=s.monthly_segments;
 elsif p_channel='email' then
  select * into c from hag_private.gmail_connection where singleton for update;
  select * into e from hag_private.subscription_email_limits where singleton for update;
  if cfg.approved is distinct from true or cfg.expires_at<=clock_timestamp() or cfg.reviewed_scope is distinct from 'https://www.googleapis.com/auth/gmail.send' or p_generation is null or cfg.generation is distinct from p_generation or c.generation is distinct from p_generation or c.enabled is distinct from true or c.credential is null or b.units<>1 or not exists(select 1 from hag_private.campaign_email_link_evidence where ticket=p_ticket and generation=p_generation) then return false;end if;
  d:=(clock_timestamp() at time zone 'UTC')::date;mo:=date_trunc('month',d::timestamp)::date;
  return (q.started_at at time zone 'UTC')::date=d and e.singleton is true and exists(select 1 from hag_private.subscription_email_quota where period='day' and bucket=d and reserved between 1 and e.daily) and exists(select 1 from hag_private.subscription_email_quota where period='month' and bucket=mo and reserved between 1 and e.monthly);
 end if;
 return false;
end$$;
create function hag_private.campaign_runtime_broker_read(p_ticket uuid,p_generation bigint)
returns jsonb language plpgsql security definer set search_path='' as $$
declare c hag_private.gmail_connection;
begin
 if session_user<>'hag_campaign_broker_login' or not pg_catalog.pg_has_role(session_user,'hag_campaign_broker','MEMBER') then return null;end if;
 if hag_private.campaign_final_eligible(p_ticket,'email',p_generation) is distinct from true then return null;end if;
 insert into hag_private.campaign_final_send_fence(ticket,broker_read_at) values(p_ticket,clock_timestamp()) on conflict do nothing;
 if not found then return null;end if;
 select * into c from hag_private.gmail_connection where singleton;
 return jsonb_build_object('ticket',p_ticket,'generation',p_generation,'scope','https://www.googleapis.com/auth/gmail.send','credential',c.credential,'key_version',c.key_version);
end$$;
create function hag_private.campaign_final_authorize(p_ticket uuid,p_channel text,p_generation bigint,p_dest text,p_subject text,p_body text)
returns boolean language plpgsql security invoker set search_path='' as $$
declare q hag_private.campaign_delivery_queue; dest text;
begin
 if p_body is null or length(p_body)>12000 or p_dest is null then return false;end if;
 if hag_private.campaign_final_eligible(p_ticket,p_channel,p_generation) is distinct from true then return false;end if;
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket;
 select destination into dest from hag_private.hag_contact_methods where id=q.method_id and channel=q.channel;
 if dest is distinct from p_dest or q.rendered_digest is distinct from encode(extensions.digest(jsonb_build_array(p_channel,p_dest,p_subject,p_body)::text,'sha256'),'hex') then return false;end if;
 if p_channel='email' then
  update hag_private.campaign_final_send_fence set authorized_at=clock_timestamp() where ticket=p_ticket and broker_read_at is not null and authorized_at is null and broker_read_at>clock_timestamp()-interval '20 seconds';
  return found;
 elsif p_channel='sms' and p_subject is null then
  insert into hag_private.campaign_final_send_fence(ticket,authorized_at) values(p_ticket,clock_timestamp()) on conflict do nothing;
  return found;
 end if;
 return false;
end$$;
create function hag_private.campaign_runtime_email_authorize(p_ticket uuid,p_generation bigint,p_dest text,p_subject text,p_body text)
returns boolean language plpgsql security definer set search_path='' as $$
begin
 if session_user<>'hag_campaign_email_login' or not pg_catalog.pg_has_role(session_user,'hag_campaign_email','MEMBER') then return false;end if;
 return hag_private.campaign_final_authorize(p_ticket,'email',p_generation,p_dest,p_subject,p_body);
end$$;
create function hag_private.campaign_runtime_sms_authorize(p_ticket uuid,p_dest text,p_body text)
returns boolean language plpgsql security definer set search_path='' as $$
begin
 if session_user<>'hag_campaign_sms_login' or not pg_catalog.pg_has_role(session_user,'hag_campaign_sms','MEMBER') then return false;end if;
 return hag_private.campaign_final_authorize(p_ticket,'sms',null,p_dest,null,p_body);
end$$;
revoke all on function hag_private.campaign_final_eligible(uuid,text,bigint),hag_private.campaign_final_authorize(uuid,text,bigint,text,text,text),hag_private.campaign_runtime_broker_read(uuid,bigint),hag_private.campaign_runtime_email_authorize(uuid,bigint,text,text,text),hag_private.campaign_runtime_sms_authorize(uuid,text,text) from public,anon,authenticated,service_role,hag_campaign_email,hag_campaign_sms,hag_campaign_receipts,hag_campaign_broker,hag_gmail_control,hag_gmail_dispatch,hag_sms_dispatch,hag_sms_receipts,hag_subscription_runtime,hag_email_worker;
grant execute on function hag_private.campaign_runtime_broker_read(uuid,bigint) to hag_campaign_broker;
grant execute on function hag_private.campaign_runtime_email_authorize(uuid,bigint,text,text,text) to hag_campaign_email;
grant execute on function hag_private.campaign_runtime_sms_authorize(uuid,text,text) to hag_campaign_sms;
-- Prevent successful provider outcome recording without the consumed final fence.
create or replace function hag_private.campaign_runtime_email_finish(p_ticket uuid,p_outcome text,p_receipt text)
returns boolean language plpgsql security definer set search_path='' as $$
begin
 if session_user<>'hag_campaign_email_login' or not pg_catalog.pg_has_role(session_user,'hag_campaign_email','MEMBER') then return false;end if;
 if p_outcome='accepted' and not exists(select 1 from hag_private.campaign_final_send_fence where ticket=p_ticket and authorized_at is not null) then return false;end if;
 return hag_private.campaign_finish_provider(p_ticket,'email',p_outcome,p_receipt);
end$$;
create or replace function hag_private.campaign_runtime_sms_finish(p_ticket uuid,p_outcome text,p_receipt text)
returns boolean language plpgsql security definer set search_path='' as $$
begin
 if session_user<>'hag_campaign_sms_login' or not pg_catalog.pg_has_role(session_user,'hag_campaign_sms','MEMBER') then return false;end if;
 if p_outcome in ('accepted','provider-blocked') and not exists(select 1 from hag_private.campaign_final_send_fence where ticket=p_ticket and authorized_at is not null) then return false;end if;
 return hag_private.campaign_finish_provider(p_ticket,'sms',p_outcome,p_receipt);
end$$;
commit;

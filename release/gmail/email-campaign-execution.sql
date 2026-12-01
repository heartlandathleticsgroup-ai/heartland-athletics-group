begin;
-- Separate owner-only execution gate and exact, explicitly armed plan permits.
create table hag_private.email_campaign_execution_gate(singleton boolean primary key default true check(singleton),enabled boolean not null default false);
insert into hag_private.email_campaign_execution_gate(singleton) values(true);
create table hag_private.email_campaign_execution_permit(
 review_id uuid primary key references hag_private.sport_campaign_reviews(id),
 plan_version bigint not null check(plan_version>=1),
 max_units integer not null check(max_units between 1 and 10000),
 expires_at timestamptz not null,
 armed boolean not null default false,
 state text not null default 'waiting' check(state in ('waiting','staged','held','cancelled'))
);
alter table hag_private.email_campaign_execution_gate enable row level security;
alter table hag_private.email_campaign_execution_permit enable row level security;
revoke all on hag_private.email_campaign_execution_gate,hag_private.email_campaign_execution_permit from public,anon,authenticated,service_role,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts,hag_gmail_dispatch,hag_subscription_runtime;
create function hag_private.email_campaign_execution_tick() returns text
language plpgsql set search_path='' as $$
declare p hag_private.email_campaign_schedule_intent; x hag_private.email_campaign_execution_permit;
 d hag_private.sport_announcement_drafts; r hag_private.sport_campaign_reviews;
 frozen bigint; current_count bigint; matched bigint; n bigint; until_at timestamptz;
begin
 if not pg_catalog.pg_try_advisory_xact_lock(pg_catalog.hashtextextended('hag-email-campaign-execution',0)) then return 'busy';end if;
 if not exists(select 1 from hag_private.email_campaign_execution_gate where singleton and enabled) then return 'disabled';end if;
 if hag_private.campaign_channel_ready('email') is distinct from true or hag_private.gmail_native_ready() is distinct from true
 or not exists(select 1 from hag_private.campaign_email_sender_review s join hag_private.gmail_connection c on c.singleton and c.generation=s.generation where s.singleton and s.approved and s.expires_at>clock_timestamp() and s.reviewed_scope='https://www.googleapis.com/auth/gmail.send' and c.enabled and c.credential is not null)
 then return 'provider-not-ready';end if;
 select s.* into p from hag_private.email_campaign_schedule_intent s
 join hag_private.email_campaign_execution_permit a on a.review_id=s.review_id
 where s.planned_for<=clock_timestamp() and a.armed and a.state='waiting'
 order by s.planned_for,s.review_id limit 1;
 if p.review_id is null then return 'empty';end if;
 select * into d from hag_private.sport_announcement_drafts where id=p.draft_id for update;
 select * into r from hag_private.sport_campaign_reviews where id=p.review_id for update;
 select * into p from hag_private.email_campaign_schedule_intent where review_id=r.id for update;
 select * into x from hag_private.email_campaign_execution_permit where review_id=r.id for update;
 if x.review_id is null or not x.armed or x.state<>'waiting' then return 'empty';end if;
 if p.review_id is null or r.id is null or d.id is null or d.channel<>'email' or r.state<>'approved' or r.draft_id<>d.id or r.draft_revision<>d.revision or p.draft_id<>d.id or p.draft_revision<>d.revision or p.state<>'planned' or p.version<>x.plan_version or p.planned_for>clock_timestamp() or p.planned_for<clock_timestamp()-interval '15 minutes' or x.expires_at<=clock_timestamp()
 or exists(select 1 from hag_private.campaign_send_authorization where review_id=r.id)
 then update hag_private.email_campaign_execution_permit set armed=false,state='held' where review_id=x.review_id;return 'held-review';end if;
 select count(*) into frozen from hag_private.sport_campaign_plan_recipients where campaign_id=r.id;
 select count(*),count(f.method_id) into current_count,matched
 from hag_private.sport_audience_union(d.targets,'email') a
 join hag_private.sport_preferences s on s.method_id=a.method_id
 left join hag_private.sport_campaign_plan_recipients f on f.campaign_id=r.id and f.method_id=a.method_id and f.preference_revision=s.revision;
 if frozen=0 or frozen<>current_count or frozen<>matched or frozen>x.max_units then
  update hag_private.email_campaign_execution_permit set armed=false,state='held' where review_id=x.review_id;return 'held-audience';end if;
 until_at:=least(x.expires_at,clock_timestamp()+interval '24 hours');
 begin
  n:=hag_private.campaign_stage(r.id,until_at);
  if n is distinct from frozen then raise exception 'Stage audience changed';end if;
  update hag_private.campaign_send_authorization set authorized=true,max_units=frozen::integer
   where review_id=r.id and channel='email' and not authorized and max_units=0;
  if not found then raise exception 'Stage authorization missing';end if;
  update hag_private.email_campaign_execution_permit set armed=false,state='staged' where review_id=x.review_id;
 exception when raise_exception then
  update hag_private.email_campaign_execution_permit set armed=false,state='held' where review_id=x.review_id;
  return 'held-stage';
 end;
 return 'staged';
end $$;
revoke all on function hag_private.email_campaign_execution_tick() from public,anon,authenticated,service_role,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts,hag_gmail_dispatch,hag_subscription_runtime;
-- Shutdown and cancellation only revoke permission; do not retry or claim to recall started messages.
create function hag_private.email_campaign_execution_stop() returns boolean
language plpgsql set search_path='' as $$
begin
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-email-campaign-execution',0));
 update hag_private.email_campaign_execution_gate set enabled=false where singleton;
 update hag_private.campaign_channel_gate set enabled=false where channel='email';
 update hag_private.email_campaign_execution_permit set armed=false,state='cancelled' where state='waiting';
 update hag_private.campaign_send_authorization set authorized=false where channel='email' and authorized;
 return true;
end $$;
revoke all on function hag_private.email_campaign_execution_stop() from public,anon,authenticated,service_role,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts,hag_gmail_dispatch,hag_subscription_runtime;
create function hag_private.email_campaign_execution_cancel(p_review uuid) returns boolean
language plpgsql set search_path='' as $$
begin
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-email-campaign-execution',0));
 if not exists(select 1 from hag_private.email_campaign_execution_permit where review_id=p_review) then return false;end if;
 update hag_private.email_campaign_execution_permit set armed=false,state='cancelled' where review_id=p_review;
 update hag_private.campaign_send_authorization set authorized=false where review_id=p_review and channel='email' and authorized;
 return true;
end $$;
revoke all on function hag_private.email_campaign_execution_cancel(uuid) from public,anon,authenticated,service_role,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts,hag_gmail_dispatch,hag_subscription_runtime;
commit;

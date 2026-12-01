begin;
-- Audit only administrator actions. No recipient addresses, tokens or body content.
create table hag_private.email_campaign_admin_action(
 id bigint generated always as identity primary key,actor uuid not null,review_id uuid references hag_private.sport_campaign_reviews(id),
 action text not null check(action in ('send-now','schedule','cancel','stop')),
 plan_version bigint,recipient_count bigint,created_at timestamptz not null default clock_timestamp()
);
alter table hag_private.email_campaign_admin_action enable row level security;
revoke all on hag_private.email_campaign_admin_action from public,anon,authenticated,service_role,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts,hag_gmail_dispatch,hag_subscription_runtime;
-- Owner-reviewed release readiness. No public path changes any release gate.
create function hag_private.email_campaign_admin_readiness() returns jsonb
language sql stable set search_path='' as $$
 select jsonb_build_object(
 'ready',coalesce(g.enabled,false) and hag_private.campaign_channel_ready('email') is true and hag_private.gmail_native_ready() is true
 and coalesce(s.approved and s.expires_at>statement_timestamp() and s.reviewed_scope='https://www.googleapis.com/auth/gmail.send' and s.generation=c.generation and c.enabled and c.credential is not null,false)
 and (select count(*)=2 from pg_catalog.pg_roles where rolname in ('hag_campaign_email_login','hag_campaign_broker_login') and rolcanlogin and not (rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolinherit or rolreplication) and (rolvaliduntil is null or rolvaliduntil>statement_timestamp()))
 and exists(select 1 from cron.job where jobname='hag-email-campaign-native' and active and command='select hag_private.email_campaign_native_tick();')
 and statement_timestamp()<'2026-12-08T17:00:00Z'::timestamptz,
 'releaseEnabled',coalesce(g.enabled,false),
 'channelEnabled',coalesce(k.enabled,false),
 'dailyLimit',least(coalesce(k.daily_units,0),coalesce(l.daily,0)),
 'monthlyLimit',least(coalesce(k.monthly_units,0),coalesce(l.monthly,0)),
 'expiresAt',case when s.approved then least(s.expires_at,'2026-12-08T17:00:00Z'::timestamptz) else null end)
 from hag_private.email_campaign_execution_gate g
 left join hag_private.campaign_channel_gate k on k.channel='email'
 left join hag_private.subscription_email_limits l on l.singleton
 left join hag_private.campaign_email_sender_review s on s.singleton
 left join hag_private.gmail_connection c on c.singleton
 where g.singleton
$$;
revoke all on function hag_private.email_campaign_admin_readiness() from public,anon,authenticated,service_role,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts,hag_gmail_dispatch,hag_subscription_runtime;

create function hag_private.admin_email_campaign_operations(p_action text,p_review uuid default null,p_revision bigint default null,p_plan_version bigint default null,p_expected_count bigint default null,p_confirm boolean default false)
returns jsonb language plpgsql security definer set search_path='' as $$
declare proof jsonb;actor uuid; r hag_private.sport_campaign_reviews;d hag_private.sport_announcement_drafts;
 p hag_private.email_campaign_schedule_intent; x hag_private.email_campaign_execution_permit; a hag_private.campaign_send_authorization;
 status jsonb; audience jsonb; frozen bigint; due timestamptz; expires timestamptz; v bigint; hist jsonb;
begin
 if auth.uid() is null then raise exception 'Access denied' using errcode='42501';end if;
 proof:=hag_private.gmail_admin_proof();
 if proof is null then raise exception 'Fresh administrator verification required' using errcode='42501';end if;
 actor:=(proof->>'actor')::uuid;
 if p_action is null or p_action not in ('status','send-now','schedule','cancel','stop') then raise exception 'Invalid action' using errcode='22023';end if;
 if p_action in ('status','stop') then
  if p_review is not null or p_revision is not null or p_plan_version is not null or p_expected_count is not null then raise exception 'Invalid global action' using errcode='22023';end if;
 else
  if p_review is null or p_revision is null or p_revision<1 then raise exception 'Review required' using errcode='22023';end if;
  if p_action in ('send-now','schedule') and (p_plan_version is null or p_plan_version<0 or p_expected_count is null or p_expected_count not between 1 and 10000) then raise exception 'Exact plan and count required' using errcode='22023';end if;
  if p_action='cancel' and (p_plan_version is not null or p_expected_count is not null) then raise exception 'Invalid cancel fields' using errcode='22023';end if;
 end if;
 if p_action<>'status' then
  if p_confirm is distinct from true then raise exception 'Explicit confirmation required' using errcode='22023';end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-email-campaign-execution',0));
 end if;
 if p_action='stop' then
  perform hag_private.email_campaign_execution_stop();
  update hag_private.campaign_delivery_queue set state='cancelled',finished_at=clock_timestamp() where channel='email' and state in ('queued','reserved');
  insert into hag_private.email_campaign_admin_action(actor,action) values(actor,p_action);
 elsif p_action='cancel' then
  -- Historical review cancellation remains possible after draft edits or revocation.
  select * into r from hag_private.sport_campaign_reviews where id=p_review and draft_revision=p_revision;
  if r.id is null or not exists(select 1 from hag_private.sport_campaign_plans where id=r.id and channel='email') then return jsonb_build_object('ok',false,'reason','review-changed');end if;
  if not hag_private.email_campaign_execution_cancel(r.id) then return jsonb_build_object('ok',false,'reason','no-execution-permit');end if;
  update hag_private.campaign_delivery_queue set state='cancelled',finished_at=clock_timestamp() where review_id=r.id and channel='email' and state in ('queued','reserved');
  insert into hag_private.email_campaign_admin_action(actor,review_id,action) values(actor,r.id,p_action);
 elsif p_action in ('send-now','schedule') then
  status:=hag_private.email_campaign_admin_readiness();
  if status->>'ready' is distinct from 'true' then return jsonb_build_object('ok',false,'reason','release-locked');end if;
  select * into r from hag_private.sport_campaign_reviews where id=p_review;
  if r.id is null then return jsonb_build_object('ok',false,'reason','review-changed');end if;
  select * into d from hag_private.sport_announcement_drafts where id=r.draft_id for update;
  select * into r from hag_private.sport_campaign_reviews where id=p_review for update;
  if d.id is null or d.channel<>'email' or r.state<>'approved' or r.draft_revision<>p_revision or d.revision<>p_revision then return jsonb_build_object('ok',false,'reason','draft-changed');end if;
  select * into p from hag_private.email_campaign_schedule_intent where review_id=r.id for update;
  if coalesce(p.version,0)<>p_plan_version then return jsonb_build_object('ok',false,'reason','schedule-changed');end if;
  -- Never rearm a review, or send the same already-authorized draft revision via a new review.
  if exists(select 1 from hag_private.email_campaign_execution_permit where review_id=r.id)
  or exists(select 1 from hag_private.sport_campaign_reviews old join hag_private.campaign_send_authorization a on a.review_id=old.id where old.draft_id=d.id and old.draft_revision=d.revision)
  or exists(select 1 from hag_private.sport_campaign_reviews old join hag_private.email_campaign_execution_permit x on x.review_id=old.id where old.draft_id=d.id and old.draft_revision=d.revision and (x.armed or x.state='staged'))
  then return jsonb_build_object('ok',false,'reason','already-authorized');end if;
  audience:=hag_private.sport_admin_campaign_review('status',d.id,d.revision,r.id);
  frozen:=coalesce((audience->>'frozenCount')::bigint,0);
  if audience->>'ok' is distinct from 'true' or audience->>'state' is distinct from 'approved' or audience->>'reviewId' is distinct from r.id::text or frozen<>p_expected_count or audience->>'frozenCount' is distinct from audience->>'currentCount' or audience->>'frozenCount' is distinct from audience->>'matchingCount'
  then return jsonb_build_object('ok',false,'reason','audience-changed');end if;
  if frozen>coalesce((status->>'dailyLimit')::integer,0) or frozen>coalesce((status->>'monthlyLimit')::integer,0) then return jsonb_build_object('ok',false,'reason','capacity-exceeded');end if;
  if p_action='schedule' then
   if p.review_id is null or p.state<>'planned' or p.draft_revision<>d.revision or p.planned_for<clock_timestamp()+interval '5 minutes' then return jsonb_build_object('ok',false,'reason','future-plan-required');end if;
   due:=p.planned_for;v:=p.version;
  else
   due:=clock_timestamp();v:=coalesce(p.version,0)+1;
  end if;
  expires:=least(due+interval '24 hours',(status->>'expiresAt')::timestamptz);
  if expires is null or expires<due+interval '15 minutes' then return jsonb_build_object('ok',false,'reason','review-window-too-short');end if;
  if p_action='send-now' then
   insert into hag_private.email_campaign_schedule_intent(review_id,draft_id,draft_revision,planned_for,state,version,updated_by)
   values(r.id,d.id,d.revision,due,'planned',v,actor)
   on conflict(review_id) do update set planned_for=excluded.planned_for,state='planned',version=excluded.version,updated_by=actor,updated_at=clock_timestamp();
  end if;
  insert into hag_private.email_campaign_execution_permit(review_id,plan_version,max_units,expires_at,armed,state)
   values(r.id,v,frozen::integer,expires,true,'waiting');
  insert into hag_private.email_campaign_admin_action(actor,review_id,action,plan_version,recipient_count) values(actor,r.id,p_action,v,frozen);
 end if;
 status:=hag_private.email_campaign_admin_readiness();
 -- Historical rows contain only campaign-level metadata and aggregate outcomes.
 select coalesce(jsonb_agg(z order by z->>'plannedFor' desc,z->>'reviewId'),'[]'::jsonb) into hist from (
 select jsonb_build_object('reviewId',x.review_id,'revision',r.draft_revision,'planVersion',x.plan_version,
 'subject',coalesce(q.subject,case when d.revision=r.draft_revision then d.subject end,'Earlier draft revision'),
 'plannedFor',p.planned_for,'expiresAt',x.expires_at,'state',x.state,'armed',x.armed and x.expires_at>statement_timestamp(),
 'authorized',coalesce(a.authorized and a.expires_at>statement_timestamp(),false),'maxUnits',x.max_units,
 'counts',jsonb_build_object('queued',q.queued,'reserved',q.reserved,'started',q.started,'accepted',q.accepted,'cancelled',q.cancelled,'held',q.held,'reviewRequired',q.review_required)) z
 from hag_private.email_campaign_execution_permit x
 join hag_private.sport_campaign_reviews r on r.id=x.review_id join hag_private.sport_announcement_drafts d on d.id=r.draft_id
 join hag_private.email_campaign_schedule_intent p on p.review_id=x.review_id
 left join hag_private.campaign_send_authorization a on a.review_id=x.review_id and a.channel='email'
 cross join lateral(select min(subject) subject,count(*) filter(where state='queued') queued,count(*) filter(where state='reserved') reserved,count(*) filter(where state='started') started,count(*) filter(where state='accepted') accepted,count(*) filter(where state='cancelled') cancelled,count(*) filter(where state='held') held,count(*) filter(where review_required) review_required from hag_private.campaign_delivery_queue where review_id=x.review_id and channel='email') q
 order by p.planned_for desc,x.review_id limit 50) t;
 return jsonb_build_object('ok',true,'version',1,'readiness',status,'history',hist,'action',p_action);
end $$;
revoke all on function hag_private.admin_email_campaign_operations(text,uuid,bigint,bigint,bigint,boolean) from public,anon,authenticated,service_role;
grant execute on function hag_private.admin_email_campaign_operations(text,uuid,bigint,bigint,bigint,boolean) to authenticated;
create function public.hag_admin_email_campaign_operations(p_action text,p_review uuid default null,p_revision bigint default null,p_plan_version bigint default null,p_expected_count bigint default null,p_confirm boolean default false)
returns jsonb language sql security invoker set search_path='' as $$
 select hag_private.admin_email_campaign_operations(p_action,p_review,p_revision,p_plan_version,p_expected_count,p_confirm)
$$;
revoke all on function public.hag_admin_email_campaign_operations(text,uuid,bigint,bigint,bigint,boolean) from public,anon,authenticated,service_role;
grant execute on function public.hag_admin_email_campaign_operations(text,uuid,bigint,bigint,bigint,boolean) to authenticated;
commit;

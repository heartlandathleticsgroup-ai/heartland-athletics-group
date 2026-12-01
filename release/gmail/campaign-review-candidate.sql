-- Review-only migration after SMS reconciliation. Approval is not send authorization.
begin;
-- Existing audience matcher, hardened to exclude provider blocks independently of
-- application suppression, and require a current, channel-matched contact.
create or replace function hag_private.sport_audience(p_sport text,p_update text,p_channel text)
returns table(method_id uuid) language sql stable security invoker set search_path='' as $$
 select p.method_id from hag_private.sport_preferences p join hag_private.hag_contact_methods m on m.id=p.method_id and m.channel=p.channel
 where hag_private.sport_target_valid(p_sport,p_update,p_channel) and p.channel=p_channel and p.status='active'
 and p_update=any(p.update_types) and (p_sport is null or p_sport=any(p.sports) or 'all-sports'=any(p.sports))
 and (p_channel='email' or m.verified_at is not null)
 and exists(select 1 from hag_private.hag_subscriptions s where s.contact_method_id=p.method_id and s.channel=p_channel and s.status='active')
 and not exists(select 1 from hag_private.hag_suppressions x where x.contact_method_id=p.method_id and x.active)
 and (p_channel<>'sms' or not exists(select 1 from hag_private.sms_provider_blocks b where b.destination=m.destination))
$$;
-- Reuse private campaign plans, with one immutable preference revision per contact.
alter table hag_private.sport_campaign_plan_recipients add column preference_revision bigint;
create table hag_private.sport_campaign_reviews(
 id uuid primary key references hag_private.sport_campaign_plans(id),
 draft_id uuid not null references hag_private.sport_announcement_drafts(id),
 draft_revision bigint not null,
 reviewed_by uuid not null,
 reviewed_at timestamptz not null default clock_timestamp(),
 approved_by uuid,
 approved_at timestamptz,
 state text not null check(state in ('reviewed','approved','revoked','superseded')),
 constraint approval_record check((approved_by is null)=(approved_at is null))
);
create unique index sport_one_current_review on hag_private.sport_campaign_reviews(draft_id) where state in ('reviewed','approved');
alter table hag_private.sport_campaign_reviews enable row level security;
alter table hag_private.sport_campaign_reviews force row level security;
revoke all on hag_private.sport_campaign_reviews from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
-- Prevent the legacy fixture plan function from adding to a frozen plan, including
-- an approved plan. No public or worker access to that helper.
create or replace function hag_private.sport_plan_review(p_id uuid,p_targets jsonb,p_channel text)
returns bigint language plpgsql volatile security invoker set search_path='' as $$
begin
 if p_id is null then raise exception 'Invalid campaign';end if;
 perform count(*) from hag_private.sport_audience_union(p_targets,p_channel);
 insert into hag_private.sport_campaign_plans(id,channel,targets) values(p_id,p_channel,p_targets) on conflict do nothing;
 perform 1 from hag_private.sport_campaign_plans where id=p_id and channel=p_channel and targets=p_targets for update;
 if not found then raise exception 'Campaign target immutable';end if;
 if exists(select 1 from hag_private.sport_campaign_reviews where id=p_id) then raise exception 'Campaign review frozen';end if;
 insert into hag_private.sport_campaign_plan_recipients(campaign_id,method_id) select p_id,a.method_id from hag_private.sport_audience_union(p_targets,p_channel) a on conflict do nothing;
 return (select count(*) from hag_private.sport_campaign_plan_recipients r join hag_private.sport_audience_union(p_targets,p_channel) a using(method_id) where r.campaign_id=p_id);
end$$;
-- Eligibility is review-only, not a dispatch permit. Current draft revision,
-- review approval, exact frozen contact revision and live audience must agree.
create function hag_private.sport_approved_review_eligible(p_review uuid,p_method uuid)
returns boolean language sql stable security invoker set search_path='' as $$
 select exists(select 1 from hag_private.sport_campaign_reviews r
 join hag_private.sport_campaign_plans p on p.id=r.id
 join hag_private.sport_announcement_drafts d on d.id=r.draft_id and d.revision=r.draft_revision and d.channel=p.channel and d.targets=p.targets
 join hag_private.sport_campaign_plan_recipients x on x.campaign_id=r.id and x.method_id=p_method
 join hag_private.sport_preferences s on s.method_id=x.method_id and s.revision=x.preference_revision
 cross join lateral hag_private.sport_audience_union(p.targets,p.channel) a
 where r.id=p_review and r.state='approved' and a.method_id=x.method_id)
$$;
revoke all on function hag_private.sport_approved_review_eligible(uuid,uuid) from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
create function hag_private.sport_admin_campaign_review(p_action text,p_draft uuid,p_revision bigint,p_review uuid default null)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare proof jsonb; actor uuid; d hag_private.sport_announcement_drafts; r hag_private.sport_campaign_reviews; new_id uuid; frozen bigint; current_count bigint; matched bigint;
begin
 proof:=hag_private.gmail_admin_proof();
 if proof is null then raise exception 'Access unavailable';end if;
 actor:=(proof->>'actor')::uuid;
 select * into d from hag_private.sport_announcement_drafts where id=p_draft for update;
 if d.id is null or p_revision is distinct from d.revision then return jsonb_build_object('ok',false,'reason','draft-changed');end if;
 select * into r from hag_private.sport_campaign_reviews where draft_id=d.id and state in ('reviewed','approved') for update;
 if p_action='review' then
  -- Every re-review supersedes the prior plan. No automatic audience expansion.
  update hag_private.sport_campaign_reviews set state='superseded' where draft_id=d.id and state in ('reviewed','approved');
  new_id:=gen_random_uuid();
  insert into hag_private.sport_campaign_plans(id,channel,targets) values(new_id,d.channel,d.targets);
  insert into hag_private.sport_campaign_reviews(id,draft_id,draft_revision,reviewed_by,state) values(new_id,d.id,d.revision,actor,'reviewed') returning * into r;
  insert into hag_private.sport_campaign_plan_recipients(campaign_id,method_id,preference_revision)
   select new_id,a.method_id,p.revision from hag_private.sport_audience_union(d.targets,d.channel) a join hag_private.sport_preferences p using(method_id);
 elsif p_action in ('approve','revoke') then
  if r.id is null or r.id is distinct from p_review or r.draft_revision<>d.revision then return jsonb_build_object('ok',false,'reason','review-changed');end if;
  if p_action='revoke' then
   update hag_private.sport_campaign_reviews set state='revoked' where id=r.id;
   return jsonb_build_object('ok',true,'state','revoked','sendAuthorized',false);
  end if;
  if r.state<>'reviewed' then return jsonb_build_object('ok',false,'reason','review-changed');end if;
 elsif p_action<>'status' then raise exception 'Invalid review action';end if;
 if r.id is null or r.draft_revision<>d.revision then return jsonb_build_object('ok',true,'state','not-reviewed','sendAuthorized',false);end if;
 select count(*) into frozen from hag_private.sport_campaign_plan_recipients where campaign_id=r.id;
 -- One statement snapshot for current and exact matching counts.
 select count(*),count(x.method_id) into current_count,matched
 from hag_private.sport_audience_union(d.targets,d.channel) a
 join hag_private.sport_preferences p using(method_id)
 left join hag_private.sport_campaign_plan_recipients x on x.campaign_id=r.id and x.method_id=a.method_id and x.preference_revision=p.revision;
 if p_action='approve' then
  if frozen=0 or current_count<>frozen or matched<>frozen then return jsonb_build_object('ok',false,'reason','audience-changed-or-empty','sendAuthorized',false);end if;
  update hag_private.sport_campaign_reviews set state='approved',approved_by=actor,approved_at=clock_timestamp() where id=r.id returning * into r;
 end if;
 return jsonb_build_object('ok',true,'reviewId',r.id,'revision',d.revision,'state',r.state,'frozenCount',frozen,'currentCount',current_count,'matchingCount',matched,'sendAuthorized',false);
end$$;
revoke all on function hag_private.sport_admin_campaign_review(text,uuid,bigint,uuid) from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
grant execute on function hag_private.sport_admin_campaign_review(text,uuid,bigint,uuid) to authenticated;
create function public.hag_sport_admin_campaign_review(p_action text,p_draft uuid,p_revision bigint,p_review uuid default null)
returns jsonb language sql volatile security invoker set search_path='' as $$ select hag_private.sport_admin_campaign_review(p_action,p_draft,p_revision,p_review) $$;
revoke all on function public.hag_sport_admin_campaign_review(text,uuid,bigint,uuid) from public,anon,authenticated,service_role;
grant execute on function public.hag_sport_admin_campaign_review(text,uuid,bigint,uuid) to authenticated;
commit;

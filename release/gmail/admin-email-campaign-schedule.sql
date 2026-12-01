begin;
-- Planning metadata only: deliberately not consumed by any sending worker.
-- Existing delivery queue, provider gates, authorization and quotas unchanged.
create table hag_private.email_campaign_schedule_intent (
 review_id uuid primary key references hag_private.sport_campaign_reviews(id),
 draft_id uuid not null references hag_private.sport_announcement_drafts(id),
 draft_revision bigint not null check(draft_revision>=1),
 planned_for timestamptz not null,
 state text not null check(state in ('planned','cancelled')),
 version bigint not null default 1 check(version>=1),
 updated_by uuid not null,
 updated_at timestamptz not null default clock_timestamp()
);
alter table hag_private.email_campaign_schedule_intent enable row level security;
revoke all on hag_private.email_campaign_schedule_intent from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_subscription_runtime,hag_campaign_email,hag_campaign_sms,hag_campaign_broker,hag_campaign_receipts;
create function hag_private.admin_email_campaign_schedule(p_action text,p_draft uuid,p_revision bigint,p_review uuid,p_planned_for timestamptz default null,p_plan_version bigint default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare proof jsonb; actor uuid; d hag_private.sport_announcement_drafts; r hag_private.sport_campaign_reviews;
 p hag_private.email_campaign_schedule_intent; audience jsonb; audience_current boolean:=false; result_state text; q jsonb; send_ready boolean;
begin
 if auth.uid() is null then raise exception 'Access denied' using errcode='42501';end if;
 proof:=hag_private.gmail_admin_proof();
 if proof is null then raise exception 'Fresh administrator verification required' using errcode='42501';end if;
 actor:=(proof->>'actor')::uuid;
 if p_action is null or p_action not in ('status','plan','cancel') or p_draft is null or p_revision is null or p_revision<1 or p_review is null then raise exception 'Invalid schedule request' using errcode='22023';end if;
 if p_action='status' and (p_planned_for is not null or p_plan_version is not null) or p_action='cancel' and p_planned_for is not null then raise exception 'Invalid schedule fields' using errcode='22023';end if;
 -- Same lock order as review/approval: draft, review, then schedule intent.
 select * into d from hag_private.sport_announcement_drafts where id=p_draft for update;
 if d.id is null or d.channel<>'email' or d.revision<>p_revision then return jsonb_build_object('ok',false,'reason','draft-changed');end if;
 select * into r from hag_private.sport_campaign_reviews where id=p_review and draft_id=d.id and draft_revision=d.revision for update;
 if r.id is null then return jsonb_build_object('ok',false,'reason','review-changed');end if;
 select * into p from hag_private.email_campaign_schedule_intent where review_id=r.id for update;
 if r.state='approved' then
  audience:=hag_private.sport_admin_campaign_review('status',d.id,d.revision,r.id);
  audience_current:=(audience->>'ok' is not distinct from 'true' and audience->>'state' is not distinct from 'approved' and audience->>'reviewId' is not distinct from r.id::text and coalesce((audience->>'frozenCount')::bigint,0)>0 and audience->>'frozenCount' is not distinct from audience->>'currentCount' and audience->>'frozenCount' is not distinct from audience->>'matchingCount');
 end if;
 if p_action in ('plan','cancel') then
  if p_plan_version is null or p_plan_version<0 or p_plan_version<>coalesce(p.version,0) then return jsonb_build_object('ok',false,'reason','schedule-changed');end if;
  -- Never change planning metadata once a real send authorization exists.
  if exists(select 1 from hag_private.campaign_send_authorization a where a.review_id=r.id) then return jsonb_build_object('ok',false,'reason','delivery-review-required');end if;
  if p_action='plan' then
   if r.state<>'approved' then return jsonb_build_object('ok',false,'reason','approval-required');end if;
   if not audience_current then return jsonb_build_object('ok',false,'reason','audience-changed-or-empty');end if;
   if p_planned_for is null or not isfinite(p_planned_for) or p_planned_for<clock_timestamp()+interval '5 minutes' or p_planned_for>clock_timestamp()+interval '90 days' then raise exception 'Choose a date between five minutes and 90 days ahead' using errcode='22023';end if;
   insert into hag_private.email_campaign_schedule_intent(review_id,draft_id,draft_revision,planned_for,state,updated_by)
    values(r.id,d.id,d.revision,p_planned_for,'planned',actor)
    on conflict(review_id) do update set planned_for=excluded.planned_for,state='planned',version=hag_private.email_campaign_schedule_intent.version+1,updated_by=actor,updated_at=clock_timestamp()
    returning * into p;
  else
   if p.review_id is null or p.state<>'planned' then return jsonb_build_object('ok',false,'reason','no-active-plan');end if;
   update hag_private.email_campaign_schedule_intent set state='cancelled',version=version+1,updated_by=actor,updated_at=clock_timestamp() where review_id=r.id returning * into p;
  end if;
 end if;
 result_state:=case when p.review_id is null then 'none' when p.state='cancelled' then 'cancelled' when r.state<>'approved' or not audience_current then 'stale' when p.planned_for<=clock_timestamp() then 'past-due' else 'planned' end;
 select jsonb_build_object('queued',count(*) filter(where state='queued'),'reserved',count(*) filter(where state='reserved'),'started',count(*) filter(where state='started'),'accepted',count(*) filter(where state='accepted'),'cancelled',count(*) filter(where state='cancelled'),'held',count(*) filter(where state='held'),'reviewRequired',count(*) filter(where review_required))
 into q from hag_private.campaign_delivery_queue where review_id=r.id and channel='email';
 select coalesce((select authorized and expires_at>clock_timestamp() and max_units>0 from hag_private.campaign_send_authorization where review_id=r.id and channel='email'),false) and hag_private.campaign_channel_ready('email') into send_ready;
 return jsonb_build_object('ok',true,'reviewId',r.id,'revision',d.revision,'planVersion',coalesce(p.version,0),'plannedFor',p.planned_for,'planState',result_state,'deliveryAuthorized',send_ready,'audienceCurrent',audience_current,'counts',q,'planningOnly',true);
end $$;
revoke all on function hag_private.admin_email_campaign_schedule(text,uuid,bigint,uuid,timestamptz,bigint) from public,anon,authenticated,service_role;
grant execute on function hag_private.admin_email_campaign_schedule(text,uuid,bigint,uuid,timestamptz,bigint) to authenticated;
create function public.hag_admin_email_campaign_schedule(p_action text,p_draft uuid,p_revision bigint,p_review uuid,p_planned_for timestamptz default null,p_plan_version bigint default null)
returns jsonb language sql security invoker set search_path='' as $$
 select hag_private.admin_email_campaign_schedule(p_action,p_draft,p_revision,p_review,p_planned_for,p_plan_version)
$$;
revoke all on function public.hag_admin_email_campaign_schedule(text,uuid,bigint,uuid,timestamptz,bigint) from public,anon,authenticated,service_role;
grant execute on function public.hag_admin_email_campaign_schedule(text,uuid,bigint,uuid,timestamptz,bigint) to authenticated;
commit;

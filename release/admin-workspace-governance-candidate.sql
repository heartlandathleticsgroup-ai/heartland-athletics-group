-- Unpublished third workspace candidate. Requires both earlier candidates.
begin;
create table hag_private.admin_task_handoffs(
 id uuid primary key,task_id uuid not null references hag_private.admin_tasks(id) on delete restrict,
 source_id uuid not null,target_id uuid not null,task_revision bigint not null check(task_revision>0),
 category text not null,due_on date not null,priority text not null,
 state text not null default 'offered' check(state in ('offered','accepted','declined','cancelled')),
 created_at timestamptz not null default clock_timestamp(),decided_at timestamptz,
 check(source_id<>target_id),check((state='offered')=(decided_at is null))
);
create table hag_private.admin_privacy_cases(
 id uuid primary key,contact_id uuid not null references hag_private.hag_contacts(id) on delete restrict,
 owner_id uuid not null,category text not null check(category in ('access','correction','erasure','retention','other')),
 state text not null default 'received' check(state in ('received','identity-reviewed','in-review','closed')),
 outcome text check(outcome in ('handled-externally','withdrawn','unable-to-verify')),
 revision bigint not null default 1 check(revision>0),created_at timestamptz not null default clock_timestamp(),
 updated_at timestamptz not null default clock_timestamp(),check((state='closed')=(outcome is not null))
);
create table hag_private.admin_privacy_case_audit(
 case_id uuid not null references hag_private.admin_privacy_cases(id) on delete restrict,
 revision bigint not null,actor uuid not null,state text not null,outcome text,recorded_at timestamptz not null default clock_timestamp(),
 primary key(case_id,revision)
);
create table hag_private.admin_case_handoffs(
 id uuid primary key,case_id uuid not null references hag_private.admin_privacy_cases(id) on delete restrict,
 source_id uuid not null,target_id uuid not null,case_revision bigint not null check(case_revision>0),
 state text not null default 'offered' check(state in ('offered','accepted','declined','cancelled')),
 created_at timestamptz not null default clock_timestamp(),decided_at timestamptz,
 check(source_id<>target_id),check((state='offered')=(decided_at is null))
);
create unique index admin_case_one_offer on hag_private.admin_case_handoffs(case_id) where state='offered';
create index on hag_private.admin_case_handoffs(target_id,state,created_at);
create index on hag_private.admin_case_handoffs(source_id,state,created_at);
do $$declare t text;begin
 foreach t in array array['admin_task_handoffs','admin_privacy_cases','admin_privacy_case_audit','admin_case_handoffs'] loop
 execute format('alter table hag_private.%I enable row level security',t);
 execute format('alter table hag_private.%I force row level security',t);
 execute format('revoke all on hag_private.%I from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_subscription_runtime,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts',t);
 end loop;
end$$;
create unique index admin_task_one_offer on hag_private.admin_task_handoffs(task_id) where state='offered';
create index on hag_private.admin_task_handoffs(target_id,state,created_at);
create index on hag_private.admin_privacy_cases(owner_id,state,created_at);
-- Same staff and verified identity prerequisites used by admin_session_state.
-- Recipient must still pass their own full fresh-session proof to accept.
create function hag_private.workspace_eligible_admin(p_user uuid) returns boolean
language sql stable security invoker set search_path='' as $$
 select exists(select 1 from hag_private.hag_staff s join auth.users u on u.id=s.user_id
 where s.user_id=p_user and s.active and s.role='admin' and u.email_confirmed_at is not null
 and not coalesce(u.is_anonymous,false) and (u.banned_until is null or u.banned_until<=now())
 and exists(select 1 from auth.mfa_factors f where f.user_id=u.id and f.factor_type::text='totp' and f.status::text='verified'))
$$;
revoke all on function hag_private.workspace_eligible_admin(uuid) from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_subscription_runtime,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts;
create function hag_private.workspace_governance_read(p_view text,p_offset integer,p_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid:=auth.uid();proof jsonb;rows jsonb;
begin
 proof:=hag_private.gmail_admin_proof();
 if me is null or proof is null or (proof->>'actor')::uuid is distinct from me then raise exception 'Access denied' using errcode='42501';end if;
 perform hag_private.workspace_assert_admission();
 if p_offset is null or p_offset<0 or p_offset>100000 or p_offset%50<>0 then raise exception 'Invalid page' using errcode='22023';end if;
 if p_view='administrators' and p_id is null then
 select coalesce(jsonb_agg(to_jsonb(v) order by v.id),'[]'::jsonb) into rows from (
  select s.user_id as id,coalesce(nullif(u.email,''),'Account '||s.user_id::text) as account_label from hag_private.hag_staff s join auth.users u on u.id=s.user_id where s.user_id<>me and hag_private.workspace_eligible_admin(s.user_id)
  order by s.user_id limit 51 offset p_offset) v;
 elsif p_view='handoffs' and p_id is null then
 select coalesce(jsonb_agg(to_jsonb(v) order by v.created_at desc,v.id),'[]'::jsonb) into rows from (
  select h.id,h.task_id,h.task_revision,h.state,h.created_at,h.decided_at,h.category,h.due_on,h.priority,
  case when h.source_id=me then 'outgoing' else 'incoming' end as direction,
  (h.state='offered' and t.owner_id=h.source_id and t.revision=h.task_revision and t.state='open' and hag_private.workspace_eligible_admin(h.target_id) and hag_private.workspace_eligible_admin(h.source_id) and h.created_at>now()-interval '7 days') as current
  from hag_private.admin_task_handoffs h join hag_private.admin_tasks t on t.id=h.task_id
  where h.source_id=me or h.target_id=me order by h.created_at desc,h.id limit 51 offset p_offset) v;
 elsif p_view='case-handoffs' and p_id is null then
 select coalesce(jsonb_agg(to_jsonb(v) order by v.created_at desc,v.id),'[]'::jsonb) into rows from (
  select h.id,h.case_revision,h.state,h.created_at,h.decided_at,
  case when h.source_id=me then 'outgoing' else 'incoming' end as direction,
  (h.state='offered' and c.owner_id=h.source_id and c.revision=h.case_revision and c.state<>'closed' and hag_private.workspace_eligible_admin(h.target_id) and hag_private.workspace_eligible_admin(h.source_id) and h.created_at>now()-interval '7 days') as current
  from hag_private.admin_case_handoffs h join hag_private.admin_privacy_cases c on c.id=h.case_id
  where h.source_id=me or h.target_id=me order by h.created_at desc,h.id limit 51 offset p_offset) v;
 elsif p_view='cases' and p_id is null then
 select coalesce(jsonb_agg(to_jsonb(v) order by v.created_at desc,v.id),'[]'::jsonb) into rows from (
  select c.id,c.contact_id,c.category,c.state,c.outcome,c.revision,c.created_at,c.updated_at from hag_private.admin_privacy_cases c
  where c.owner_id=me order by c.created_at desc,c.id limit 51 offset p_offset) v;
 elsif p_view='case-history' and p_id is not null then
 select coalesce(jsonb_agg(to_jsonb(v) order by v.revision desc),'[]'::jsonb) into rows from (
  select a.revision,a.actor,a.state,a.outcome,a.recorded_at from hag_private.admin_privacy_case_audit a join hag_private.admin_privacy_cases c on c.id=a.case_id
  where c.owner_id=me and c.id=p_id order by a.revision desc limit 51 offset p_offset) v;
 elsif p_view='summary' and p_id is null and p_offset=0 then
 return jsonb_build_object('version',1,'view',p_view,'summary',jsonb_build_object(
 'incomingOffers',(select count(*) from hag_private.admin_task_handoffs h join hag_private.admin_tasks t on t.id=h.task_id where h.target_id=me and h.state='offered' and t.state='open' and t.owner_id=h.source_id and t.revision=h.task_revision and hag_private.workspace_eligible_admin(h.source_id) and h.created_at>now()-interval '7 days'),
 'outgoingOffers',(select count(*) from hag_private.admin_task_handoffs where source_id=me and state='offered'),
 'openPrivacyCases',(select count(*) from hag_private.admin_privacy_cases where owner_id=me and state<>'closed'),
 'myOpenTasks',(select count(*) from hag_private.admin_tasks where owner_id=me and state='open'),
 'myAssignedInquiries',(select count(*) from hag_private.admin_inquiry_assignment a join hag_private.hag_inquiries i on i.id=a.inquiry_id where a.assignee=me and i.status in ('new','reviewing','contacted')),
 'inactiveOwnerTasks',(select count(*) from hag_private.admin_tasks where state='open' and not hag_private.workspace_eligible_admin(owner_id)),
 'inactiveOwnerCases',(select count(*) from hag_private.admin_privacy_cases where state<>'closed' and not hag_private.workspace_eligible_admin(owner_id)),
 'inactiveOwnerInquiries',(select count(*) from hag_private.admin_inquiry_assignment a join hag_private.hag_inquiries i on i.id=a.inquiry_id where a.assignee is not null and i.status in ('new','reviewing','contacted') and not hag_private.workspace_eligible_admin(a.assignee)),
 'incomingCaseOffers',(select count(*) from hag_private.admin_case_handoffs h join hag_private.admin_privacy_cases c on c.id=h.case_id where h.target_id=me and h.state='offered' and c.state<>'closed' and c.owner_id=h.source_id and c.revision=h.case_revision and hag_private.workspace_eligible_admin(h.source_id) and hag_private.workspace_eligible_admin(h.target_id) and h.created_at>now()-interval '7 days'),
 'outgoingCaseOffers',(select count(*) from hag_private.admin_case_handoffs where source_id=me and state='offered'),
 'staleOutgoingOffers',(select count(*) from hag_private.admin_task_handoffs h join hag_private.admin_tasks t on t.id=h.task_id where h.source_id=me and h.state='offered' and (t.state<>'open' or t.revision<>h.task_revision or t.owner_id<>me or h.created_at<=now()-interval '7 days' or not hag_private.workspace_eligible_admin(h.target_id)))+
 (select count(*) from hag_private.admin_case_handoffs h join hag_private.admin_privacy_cases c on c.id=h.case_id where h.source_id=me and h.state='offered' and (c.state='closed' or c.revision<>h.case_revision or c.owner_id<>me or h.created_at<=now()-interval '7 days' or not hag_private.workspace_eligible_admin(h.target_id)))));
 else raise exception 'Invalid view' using errcode='22023';end if;
 return jsonb_build_object('version',1,'view',p_view,'rows',rows);
end$$;
create function hag_private.workspace_handoff_write(p_action text,p_id uuid,p_task uuid,p_revision bigint,p_target uuid,p_confirm boolean)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='2s' as $$
declare me uuid:=auth.uid();proof jsonb;h hag_private.admin_task_handoffs;t hag_private.admin_tasks;
begin
 proof:=hag_private.gmail_admin_proof();
 if me is null or proof is null or (proof->>'actor')::uuid is distinct from me then raise exception 'Access denied' using errcode='42501';end if;
 perform hag_private.workspace_assert_admission();
 if p_id is null or p_confirm is distinct from true or p_revision is null or p_revision<1 then raise exception 'Invalid confirmation' using errcode='22023';end if;
 if p_action='offer' then
  if p_task is null or p_target is null or p_target=me then raise exception 'Invalid offer' using errcode='22023';end if;
  if not hag_private.workspace_eligible_admin(p_target) then return jsonb_build_object('ok',false);end if;
  select * into t from hag_private.admin_tasks where id=p_task and owner_id=me and revision=p_revision and state='open' for update;
  if not found then return jsonb_build_object('ok',false);end if;
  insert into hag_private.admin_task_handoffs(id,task_id,source_id,target_id,task_revision,category,due_on,priority) values(p_id,p_task,me,p_target,p_revision,t.category,t.due_on,t.priority) on conflict do nothing returning * into h;
  if not found then select * into h from hag_private.admin_task_handoffs where id=p_id and source_id=me and task_id=p_task and task_revision=p_revision and target_id=p_target and state='offered';end if;
  if h.id is null then return jsonb_build_object('ok',false);end if;
 elsif p_action in ('accept','decline','cancel') then
  if p_task is not null or p_target is not null then raise exception 'Invalid decision' using errcode='22023';end if;
  -- Lock the task before the offer, matching offer creation lock order.
  select * into h from hag_private.admin_task_handoffs where id=p_id and task_revision=p_revision and state='offered' and (p_action='cancel' and source_id=me or p_action in ('accept','decline') and target_id=me);
  if not found then return jsonb_build_object('ok',false);end if;
  select * into t from hag_private.admin_tasks where id=h.task_id for update;
  select * into h from hag_private.admin_task_handoffs where id=p_id and task_revision=p_revision and state='offered' and (p_action='cancel' and source_id=me or p_action in ('accept','decline') and target_id=me) for update;
  if not found then return jsonb_build_object('ok',false);end if;
  if p_action='accept' then
   if t.owner_id<>h.source_id or t.revision<>h.task_revision or t.state<>'open' or h.created_at<=now()-interval '7 days' or not hag_private.workspace_eligible_admin(me) or not hag_private.workspace_eligible_admin(h.source_id) then return jsonb_build_object('ok',false);end if;
   begin
    update hag_private.admin_tasks set owner_id=me,revision=revision+1,updated_at=clock_timestamp() where id=t.id returning * into t;
   exception when unique_violation then return jsonb_build_object('ok',false);end;
   insert into hag_private.admin_task_audit(task_id,revision,actor,state,due_on,priority) values(t.id,t.revision,me,t.state,t.due_on,t.priority);
  end if;
  update hag_private.admin_task_handoffs set state=case p_action when 'accept' then 'accepted' when 'decline' then 'declined' else 'cancelled' end,decided_at=clock_timestamp() where id=p_id returning * into h;
 else raise exception 'Invalid action' using errcode='22023';end if;
 return jsonb_build_object('ok',true,'id',h.id,'state',h.state);
end$$;
create function hag_private.workspace_case_write(p_action text,p_id uuid,p_contact uuid,p_category text,p_revision bigint,p_state text,p_outcome text,p_confirm boolean)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='2s' as $$
declare me uuid:=auth.uid();proof jsonb;c hag_private.admin_privacy_cases;
begin
 proof:=hag_private.gmail_admin_proof();
 if me is null or proof is null or (proof->>'actor')::uuid is distinct from me then raise exception 'Access denied' using errcode='42501';end if;
 perform hag_private.workspace_assert_admission();
 if p_id is null or p_revision is null or p_revision<0 or p_confirm is distinct from true then raise exception 'Invalid confirmation' using errcode='22023';end if;
 if p_action='create' then
  if p_contact is null or p_category is null or p_category not in ('access','correction','erasure','retention','other') or p_revision<>0 or p_state is distinct from 'received' or p_outcome is not null then raise exception 'Invalid case' using errcode='22023';end if;
  if not exists(select 1 from hag_private.hag_contacts where id=p_contact) then return jsonb_build_object('ok',false);end if;
  insert into hag_private.admin_privacy_cases(id,contact_id,owner_id,category) values(p_id,p_contact,me,p_category) on conflict do nothing returning * into c;
  if not found then
   select * into c from hag_private.admin_privacy_cases where id=p_id and owner_id=me and contact_id=p_contact and category=p_category and revision=1;
   if c.id is null then return jsonb_build_object('ok',false);end if;
   return jsonb_build_object('ok',true,'id',c.id,'revision',c.revision);
  end if;
 elsif p_action='advance' then
  if p_contact is not null or p_category is not null or p_state is null or p_state not in ('identity-reviewed','in-review','closed') or (p_state='closed')<>(p_outcome is not null) or (p_outcome is not null and p_outcome not in ('handled-externally','withdrawn','unable-to-verify')) then raise exception 'Invalid transition' using errcode='22023';end if;
  update hag_private.admin_privacy_cases set state=p_state,outcome=p_outcome,revision=revision+1,updated_at=clock_timestamp()
  where id=p_id and owner_id=me and revision=p_revision and (
   state='received' and p_state='identity-reviewed' or state='identity-reviewed' and p_state='in-review' or
   state<>'closed' and p_state='closed' and (p_outcome='withdrawn' or p_outcome='unable-to-verify' or state='in-review' and p_outcome='handled-externally'))
  returning * into c;
  if not found then return jsonb_build_object('ok',false);end if;
 else raise exception 'Invalid action' using errcode='22023';end if;
 insert into hag_private.admin_privacy_case_audit(case_id,revision,actor,state,outcome) values(c.id,c.revision,me,c.state,c.outcome);
 return jsonb_build_object('ok',true,'id',c.id,'revision',c.revision);
end$$;
-- Offer metadata deliberately omits contact ID, request category and case contents.
create function hag_private.workspace_case_handoff_write(p_action text,p_id uuid,p_case uuid,p_revision bigint,p_target uuid,p_confirm boolean)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='2s' as $$
declare me uuid:=auth.uid();proof jsonb;h hag_private.admin_case_handoffs;c hag_private.admin_privacy_cases;
begin
 proof:=hag_private.gmail_admin_proof();
 if me is null or proof is null or (proof->>'actor')::uuid is distinct from me then raise exception 'Access denied' using errcode='42501';end if;
 perform hag_private.workspace_assert_admission();
 if p_id is null or p_confirm is distinct from true or p_revision is null or p_revision<1 then raise exception 'Invalid confirmation' using errcode='22023';end if;
 if p_action='offer' then
  if p_case is null or p_target is null or p_target=me then raise exception 'Invalid offer' using errcode='22023';end if;
  if not hag_private.workspace_eligible_admin(p_target) then return jsonb_build_object('ok',false);end if;
  select * into c from hag_private.admin_privacy_cases where id=p_case and owner_id=me and revision=p_revision and state<>'closed' for update;
  if not found then return jsonb_build_object('ok',false);end if;
  insert into hag_private.admin_case_handoffs(id,case_id,source_id,target_id,case_revision) values(p_id,p_case,me,p_target,p_revision) on conflict do nothing returning * into h;
  if not found then select * into h from hag_private.admin_case_handoffs where id=p_id and source_id=me and case_id=p_case and case_revision=p_revision and target_id=p_target and state='offered';end if;
  if h.id is null then return jsonb_build_object('ok',false);end if;
 elsif p_action in ('accept','decline','cancel') then
  if p_case is not null or p_target is not null then raise exception 'Invalid decision' using errcode='22023';end if;
  select * into h from hag_private.admin_case_handoffs where id=p_id and case_revision=p_revision and state='offered' and (p_action='cancel' and source_id=me or p_action in ('accept','decline') and target_id=me);
  if not found then return jsonb_build_object('ok',false);end if;
  select * into c from hag_private.admin_privacy_cases where id=h.case_id for update;
  select * into h from hag_private.admin_case_handoffs where id=p_id and case_revision=p_revision and state='offered' and (p_action='cancel' and source_id=me or p_action in ('accept','decline') and target_id=me) for update;
  if not found then return jsonb_build_object('ok',false);end if;
  if p_action='accept' then
   if c.owner_id<>h.source_id or c.revision<>h.case_revision or c.state='closed' or h.created_at<=now()-interval '7 days' or not hag_private.workspace_eligible_admin(me) or not hag_private.workspace_eligible_admin(h.source_id) then return jsonb_build_object('ok',false);end if;
   -- Identity review is not inherited: new owner must record their own review.
   update hag_private.admin_privacy_cases set owner_id=me,state='received',revision=revision+1,updated_at=clock_timestamp() where id=c.id returning * into c;
   insert into hag_private.admin_privacy_case_audit(case_id,revision,actor,state,outcome) values(c.id,c.revision,me,c.state,c.outcome);
  end if;
  update hag_private.admin_case_handoffs set state=case p_action when 'accept' then 'accepted' when 'decline' then 'declined' else 'cancelled' end,decided_at=clock_timestamp() where id=p_id returning * into h;
 else raise exception 'Invalid action' using errcode='22023';end if;
 return jsonb_build_object('ok',true,'id',h.id,'state',h.state);
end$$;
create function public.hag_workspace_case_handoff_write(p_action text,p_id uuid,p_case uuid,p_revision bigint,p_target uuid,p_confirm boolean) returns jsonb
language sql security invoker set search_path='' as $$select hag_private.workspace_case_handoff_write(p_action,p_id,p_case,p_revision,p_target,p_confirm)$$;
create function public.hag_workspace_governance_read(p_view text,p_offset integer default 0,p_id uuid default null) returns jsonb
language sql security invoker set search_path='' as $$select hag_private.workspace_governance_read(p_view,p_offset,p_id)$$;
create function public.hag_workspace_handoff_write(p_action text,p_id uuid,p_task uuid,p_revision bigint,p_target uuid,p_confirm boolean) returns jsonb
language sql security invoker set search_path='' as $$select hag_private.workspace_handoff_write(p_action,p_id,p_task,p_revision,p_target,p_confirm)$$;
create function public.hag_workspace_case_write(p_action text,p_id uuid,p_contact uuid,p_category text,p_revision bigint,p_state text,p_outcome text,p_confirm boolean) returns jsonb
language sql security invoker set search_path='' as $$select hag_private.workspace_case_write(p_action,p_id,p_contact,p_category,p_revision,p_state,p_outcome,p_confirm)$$;
do $$declare f text;begin
 foreach f in array array['hag_private.workspace_case_handoff_write(text,uuid,uuid,bigint,uuid,boolean)','public.hag_workspace_case_handoff_write(text,uuid,uuid,bigint,uuid,boolean)','hag_private.workspace_governance_read(text,integer,uuid)','public.hag_workspace_governance_read(text,integer,uuid)','hag_private.workspace_handoff_write(text,uuid,uuid,bigint,uuid,boolean)','public.hag_workspace_handoff_write(text,uuid,uuid,bigint,uuid,boolean)','hag_private.workspace_case_write(text,uuid,uuid,text,bigint,text,text,boolean)','public.hag_workspace_case_write(text,uuid,uuid,text,bigint,text,text,boolean)'] loop
 execute 'revoke all on function '||f||' from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_subscription_runtime,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts';
 execute 'grant execute on function '||f||' to authenticated';
 end loop;
end$$;
commit;

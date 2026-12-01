-- Unpublished extension; requires admin-workspace-candidate.sql.
begin;
create table hag_private.admin_tasks(
 id uuid primary key, owner_id uuid not null, inquiry_id uuid references hag_private.hag_inquiries(id) on delete restrict,
 category text not null check(category in ('inquiry-followup','contact-review','operations-review','privacy-review')),
 due_on date not null, priority text not null check(priority in ('normal','high')),
 state text not null default 'open' check(state in ('open','completed','cancelled')),
 revision bigint not null default 1 check(revision>0), created_at timestamptz not null default clock_timestamp(),
 updated_at timestamptz not null default clock_timestamp()
);
create table hag_private.admin_task_audit(
 task_id uuid not null references hag_private.admin_tasks(id) on delete restrict,
 revision bigint not null, actor uuid not null, state text not null, due_on date not null, priority text not null,
 recorded_at timestamptz not null default clock_timestamp(),primary key(task_id,revision)
);
create table hag_private.admin_contact_reviews(
 contact_id uuid primary key references hag_private.hag_contacts(id) on delete restrict,
 state text not null check(state in ('none','identity-review','privacy-review')), revision bigint not null check(revision>0), updated_at timestamptz not null default clock_timestamp()
);
create table hag_private.admin_contact_review_audit(
 contact_id uuid not null references hag_private.hag_contacts(id) on delete restrict,
 revision bigint not null,actor uuid not null,state text not null,recorded_at timestamptz not null default clock_timestamp(),primary key(contact_id,revision)
);
do $$declare t text;begin
 foreach t in array array['admin_tasks','admin_task_audit','admin_contact_reviews','admin_contact_review_audit'] loop
 execute format('alter table hag_private.%I enable row level security',t);
 execute format('alter table hag_private.%I force row level security',t);
 execute format('revoke all on hag_private.%I from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_subscription_runtime,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts',t);
 end loop;
end$$;
create index on hag_private.admin_tasks(owner_id,state,due_on,id);
create index on hag_private.admin_tasks(inquiry_id);
-- A single open follow-up per owner and inquiry, even after an uncertain response or concurrent clicks.
create unique index admin_tasks_open_followup_unique on hag_private.admin_tasks(owner_id,inquiry_id) where category='inquiry-followup' and state='open';
create function hag_private.admin_workspace_queue(p_view text,p_query text,p_state text,p_assignment text,p_from date,p_to date,p_offset integer,p_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare proof jsonb; actor uuid; q text; rows jsonb; today date:=(now() at time zone 'America/Chicago')::date;
begin
 proof:=hag_private.gmail_admin_proof();actor:=auth.uid();
 if actor is null or proof is null or (proof->>'actor')::uuid is distinct from actor then raise exception 'Access denied' using errcode='42501';end if;
 perform hag_private.workspace_assert_admission();
 if p_query is null or length(p_query)>150 or p_query ~ '[[:cntrl:]]' or p_offset is null or p_offset<0 or p_offset>100000 or p_offset%50<>0 or (p_from is null)<>(p_to is null) or (p_from is not null and (not isfinite(p_from) or not isfinite(p_to) or p_from>p_to or p_to-p_from>365)) then raise exception 'Invalid filter' using errcode='22023';end if;
 q:=lower(btrim(p_query));
 if p_view='inquiries' then
  if p_id is not null or p_state is null or p_state not in ('all','open','new','reviewing','contacted','resolved','archived') or p_assignment is null or p_assignment not in ('all','mine','unassigned','another-admin') then raise exception 'Invalid inquiry filter' using errcode='22023';end if;
  select coalesce(jsonb_agg(to_jsonb(v) order by v.created_at desc,v.id),'[]'::jsonb) into rows from (
   select i.id,i.contact_name,i.topic_code,i.status,i.created_at,case when a.assignee is null then 'unassigned' when a.assignee=actor then 'mine' else 'another-admin' end as assignment
   from hag_private.hag_inquiries i left join hag_private.admin_inquiry_assignment a on a.inquiry_id=i.id
   where (q='' or strpos(lower(i.contact_name),q)>0 or strpos(lower(i.contact_email),q)>0 or strpos(lower(coalesce(i.contact_phone,'')),q)>0 or strpos(lower(i.topic_code),q)>0)
   and (p_state='all' or i.status=p_state or p_state='open' and i.status in ('new','reviewing','contacted'))
   and (p_assignment='all' or p_assignment='mine' and a.assignee=actor or p_assignment='unassigned' and a.assignee is null or p_assignment='another-admin' and a.assignee<>actor)
   and (p_from is null or i.created_at>=p_from::timestamp at time zone 'America/Chicago' and i.created_at<(p_to+1)::timestamp at time zone 'America/Chicago')
   order by i.created_at desc,i.id limit 51 offset p_offset) v;
 elsif p_view='tasks' then
  if q<>'' or p_assignment is not null or p_id is not null or p_state is null or p_state not in ('all','open','completed','cancelled','overdue') then raise exception 'Invalid task filter' using errcode='22023';end if;
  select coalesce(jsonb_agg(to_jsonb(v) order by v.due_on,v.id),'[]'::jsonb) into rows from (
   select t.id,t.inquiry_id,t.category,t.due_on,t.priority,t.state,t.revision,(t.state='open' and t.due_on<today) as overdue,i.topic_code as inquiry_topic,i.status as inquiry_status
   from hag_private.admin_tasks t left join hag_private.hag_inquiries i on i.id=t.inquiry_id where t.owner_id=actor and (p_state='all' or t.state=p_state or p_state='overdue' and t.state='open' and t.due_on<today)
   and (p_from is null or t.due_on between p_from and p_to) order by t.due_on,t.id limit 51 offset p_offset) v;
 elsif p_view='task-history' then
  if q<>'' or p_assignment is not null or p_state is not null or p_from is not null or p_id is null then raise exception 'Invalid history' using errcode='22023';end if;
  select coalesce(jsonb_agg(to_jsonb(v) order by v.revision desc),'[]'::jsonb) into rows from (
   select a.revision,a.state,a.due_on,a.priority,a.recorded_at from hag_private.admin_task_audit a join hag_private.admin_tasks t on t.id=a.task_id
   where a.task_id=p_id and t.owner_id=auth.uid() order by a.revision desc limit 51 offset p_offset) v;
 elsif p_view='contacts' then
  if p_assignment is not null or p_id is not null or p_from is not null or p_state is null or p_state not in ('all','none','identity-review','privacy-review') or length(q)<2 then raise exception 'Invalid contact filter' using errcode='22023';end if;
  select coalesce(jsonb_agg(to_jsonb(v) order by v.created_at desc,v.id),'[]'::jsonb) into rows from (
   select c.id,c.display_name,coalesce(r.state,'none') as state,coalesce(r.revision,0) as revision,c.created_at,
   (select count(*) from hag_private.hag_contact_methods m where m.contact_id=c.id) as methods,
   (select count(*) from hag_private.hag_contact_methods m where m.contact_id=c.id and exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.active)) as suppressed_methods
   from hag_private.hag_contacts c left join hag_private.admin_contact_reviews r on r.contact_id=c.id
   where (p_state='all' or coalesce(r.state,'none')=p_state) and (strpos(lower(c.display_name),q)>0 or exists(select 1 from hag_private.hag_contact_methods m where m.contact_id=c.id and strpos(lower(m.destination),q)>0))
   order by c.created_at desc,c.id limit 51 offset p_offset) v;
 elsif p_view='contact-history' then
  if q<>'' or p_assignment is not null or p_state is not null or p_from is not null or p_id is null then raise exception 'Invalid history' using errcode='22023';end if;
  select coalesce(jsonb_agg(to_jsonb(v) order by v.revision desc),'[]'::jsonb) into rows from (
   select a.revision,a.state,a.actor,a.recorded_at from hag_private.admin_contact_review_audit a where a.contact_id=p_id order by a.revision desc limit 51 offset p_offset) v;
 elsif p_view='summary' then
  if q<>'' or p_assignment is not null or p_state is not null or p_from is not null or p_id is not null or p_offset<>0 then raise exception 'Invalid summary' using errcode='22023';end if;
  return jsonb_build_object('version',1,'view',p_view,'summary',jsonb_build_object(
   'myOpenTasks',(select count(*) from hag_private.admin_tasks where owner_id=actor and state='open'),
   'myOverdueTasks',(select count(*) from hag_private.admin_tasks where owner_id=actor and state='open' and due_on<today),
   'myDueToday',(select count(*) from hag_private.admin_tasks where owner_id=actor and state='open' and due_on=today),
   'myAssignedOpenInquiries',(select count(*) from hag_private.admin_inquiry_assignment a join hag_private.hag_inquiries i on i.id=a.inquiry_id where a.assignee=actor and i.status in ('new','reviewing','contacted')),
   'identityReviews',(select count(*) from hag_private.admin_contact_reviews where state='identity-review'),
   'privacyReviews',(select count(*) from hag_private.admin_contact_reviews where state='privacy-review'),
   'restrictedNotes',(select count(*) from hag_private.admin_inquiry_note_restrictions),
   'welcomeByState',(select coalesce(jsonb_object_agg(state,n),'{}'::jsonb) from (select state,count(*) n from hag_private.subscription_email_outbox group by state) s),
   'campaignByState',(select coalesce(jsonb_object_agg(channel||':'||state,n),'{}'::jsonb) from (select channel,state,count(*) n from hag_private.campaign_delivery_queue group by channel,state) s)));
 else raise exception 'Invalid view' using errcode='22023';end if;
 return jsonb_build_object('version',1,'view',p_view,'rows',rows);
end$$;
create function hag_private.admin_workspace_task_write(p_action text,p_id uuid,p_revision bigint,p_category text,p_due date,p_priority text,p_inquiry uuid,p_state text,p_confirm boolean)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='2s' as $$
declare actor uuid:=auth.uid();proof jsonb;t hag_private.admin_tasks;today date:=(now() at time zone 'America/Chicago')::date;
begin
 proof:=hag_private.gmail_admin_proof();
 if actor is null or proof is null or (proof->>'actor')::uuid is distinct from actor then raise exception 'Access denied' using errcode='42501';end if;
 perform hag_private.workspace_assert_admission();
 if p_confirm is distinct from true or p_id is null or p_revision is null or p_revision<0 then raise exception 'Invalid confirmed write' using errcode='22023';end if;
 if p_action='create' then
  if p_revision<>0 or p_category is null or p_category not in ('inquiry-followup','contact-review','operations-review','privacy-review') or p_priority is null or p_priority not in ('normal','high') or p_due is null or not isfinite(p_due) or p_due<today or p_due>today+365 or p_state is distinct from 'open' or (p_category='inquiry-followup')<>(p_inquiry is not null) then raise exception 'Invalid task' using errcode='22023';end if;
  if p_inquiry is not null then
   perform 1 from hag_private.hag_inquiries where id=p_inquiry and status in ('new','reviewing','contacted') for update;
   if not found then return jsonb_build_object('ok',false);end if;
  end if;
  insert into hag_private.admin_tasks(id,owner_id,inquiry_id,category,due_on,priority) values(p_id,actor,p_inquiry,p_category,p_due,p_priority) on conflict do nothing returning * into t;
  if not found then
   select * into t from hag_private.admin_tasks where id=p_id and owner_id=actor;
   if t.id is null or t.revision<>1 or t.category is distinct from p_category or t.inquiry_id is distinct from p_inquiry or t.due_on is distinct from p_due or t.priority is distinct from p_priority then return jsonb_build_object('ok',false);end if;
   return jsonb_build_object('ok',true,'id',t.id,'revision',t.revision);
  end if;
 elsif p_action='update' then
  if p_category is not null or p_inquiry is not null or p_state is null or p_state not in ('open','completed','cancelled') or p_due is null or not isfinite(p_due) or p_due>today+365 or p_priority is null or p_priority not in ('normal','high') then raise exception 'Invalid task update' using errcode='22023';end if;
  update hag_private.admin_tasks set state=p_state,due_on=p_due,priority=p_priority,revision=revision+1,updated_at=clock_timestamp()
   where id=p_id and owner_id=actor and revision=p_revision and state='open' and (p_due>=today or due_on=p_due) and (state,due_on,priority) is distinct from (p_state,p_due,p_priority) returning * into t;
  if not found then return jsonb_build_object('ok',false);end if;
 else raise exception 'Invalid task action' using errcode='22023';end if;
 insert into hag_private.admin_task_audit(task_id,revision,actor,state,due_on,priority) values(t.id,t.revision,actor,t.state,t.due_on,t.priority);
 return jsonb_build_object('ok',true,'id',t.id,'revision',t.revision);
end$$;
create function hag_private.admin_workspace_privacy_write(p_action text,p_id uuid,p_revision bigint,p_state text,p_confirm boolean)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='2s' as $$
declare actor uuid:=auth.uid();proof jsonb;r hag_private.admin_contact_reviews;
begin
 proof:=hag_private.gmail_admin_proof();
 if actor is null or proof is null or (proof->>'actor')::uuid is distinct from actor then raise exception 'Access denied' using errcode='42501';end if;
 perform hag_private.workspace_assert_admission();
 if p_confirm is distinct from true or p_id is null or p_revision is null or p_revision<0 then raise exception 'Invalid confirmed write' using errcode='22023';end if;
 if p_action='restrict-note' then
  if p_revision<>0 or p_state is null or p_state not in ('privacy','incorrect','unnecessary') then raise exception 'Invalid reason' using errcode='22023';end if;
  if not exists(select 1 from hag_private.admin_inquiry_notes where id=p_id) then return jsonb_build_object('ok',false);end if;
  insert into hag_private.admin_inquiry_note_restrictions(note_id,actor,reason) values(p_id,actor,p_state) on conflict do nothing;
  if not found then return jsonb_build_object('ok',false);end if;
  return jsonb_build_object('ok',true,'id',p_id,'revision',1);
 elsif p_action='contact-review' then
  if p_state is null or p_state not in ('none','identity-review','privacy-review') then raise exception 'Invalid review state' using errcode='22023';end if;
  perform 1 from hag_private.hag_contacts where id=p_id for update;
  if not found then return jsonb_build_object('ok',false);end if;
  select * into r from hag_private.admin_contact_reviews where contact_id=p_id;
  if coalesce(r.revision,0)<>p_revision or coalesce(r.state,'none')=p_state then return jsonb_build_object('ok',false);end if;
  insert into hag_private.admin_contact_reviews(contact_id,state,revision) values(p_id,p_state,p_revision+1) on conflict(contact_id) do update set state=excluded.state,revision=excluded.revision,updated_at=clock_timestamp() returning * into r;
  insert into hag_private.admin_contact_review_audit(contact_id,revision,actor,state) values(p_id,r.revision,actor,r.state);
  return jsonb_build_object('ok',true,'id',p_id,'revision',r.revision);
 end if;
 raise exception 'Invalid privacy action' using errcode='22023';
end$$;
create function public.hag_admin_workspace_queue(p_view text,p_query text default '',p_state text default null,p_assignment text default null,p_from date default null,p_to date default null,p_offset integer default 0,p_id uuid default null)
returns jsonb language sql security invoker set search_path='' as $$select hag_private.admin_workspace_queue(p_view,p_query,p_state,p_assignment,p_from,p_to,p_offset,p_id)$$;
create function public.hag_admin_workspace_task_write(p_action text,p_id uuid,p_revision bigint,p_category text,p_due date,p_priority text,p_inquiry uuid,p_state text,p_confirm boolean)
returns jsonb language sql security invoker set search_path='' as $$select hag_private.admin_workspace_task_write(p_action,p_id,p_revision,p_category,p_due,p_priority,p_inquiry,p_state,p_confirm)$$;
create function public.hag_admin_workspace_privacy_write(p_action text,p_id uuid,p_revision bigint,p_state text,p_confirm boolean)
returns jsonb language sql security invoker set search_path='' as $$select hag_private.admin_workspace_privacy_write(p_action,p_id,p_revision,p_state,p_confirm)$$;
do $$declare f text;begin
 foreach f in array array['hag_private.admin_workspace_queue(text,text,text,text,date,date,integer,uuid)','public.hag_admin_workspace_queue(text,text,text,text,date,date,integer,uuid)','hag_private.admin_workspace_task_write(text,uuid,bigint,text,date,text,uuid,text,boolean)','public.hag_admin_workspace_task_write(text,uuid,bigint,text,date,text,uuid,text,boolean)','hag_private.admin_workspace_privacy_write(text,uuid,bigint,text,boolean)','public.hag_admin_workspace_privacy_write(text,uuid,bigint,text,boolean)'] loop
 execute 'revoke all on function '||f||' from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_subscription_runtime,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts';
 execute 'grant execute on function '||f||' to authenticated';
 end loop;
end$$;
commit;

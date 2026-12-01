-- Unpublished follow-up to deployed admin-record-operations and admin-sport-catalog.
-- No provider calls, no consent/destination changes, no campaign or scheduler mutations.
begin;
-- Server-side admission remains closed even if a client bypasses its release flag.
create table hag_private.admin_workspace_admission(
 singleton boolean primary key default true check(singleton),
 enabled boolean not null default false
);
insert into hag_private.admin_workspace_admission(singleton,enabled) values(true,false);
alter table hag_private.admin_workspace_admission enable row level security;
alter table hag_private.admin_workspace_admission force row level security;
revoke all on hag_private.admin_workspace_admission from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_subscription_runtime,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts;
create function hag_private.workspace_assert_admission() returns void
language plpgsql security invoker set search_path='' as $gate$
begin
 if not exists(select 1 from hag_private.admin_workspace_admission where singleton and enabled) then
  raise exception 'Workspace unavailable' using errcode='42501';
 end if;
end $gate$;
revoke all on function hag_private.workspace_assert_admission() from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_subscription_runtime,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts;
create table hag_private.admin_inquiry_assignment(
 inquiry_id uuid primary key references hag_private.hag_inquiries(id) on delete restrict,
 assignee uuid, revision bigint not null check(revision>0), updated_at timestamptz not null default clock_timestamp()
);
create table hag_private.admin_inquiry_assignment_audit(
 id uuid primary key default gen_random_uuid(), inquiry_id uuid not null references hag_private.hag_inquiries(id) on delete restrict,
 actor uuid not null, assignee uuid, revision bigint not null, recorded_at timestamptz not null default clock_timestamp(),
 unique(inquiry_id,revision)
);
create table hag_private.admin_inquiry_notes(
 id uuid primary key, inquiry_id uuid not null references hag_private.hag_inquiries(id) on delete restrict,
 actor uuid not null, note text not null check(length(btrim(note)) between 1 and 1000), recorded_at timestamptz not null default clock_timestamp()
);
-- A visibility restriction is not deletion; retained evidence stays private.
create table hag_private.admin_inquiry_note_restrictions(
 note_id uuid primary key references hag_private.admin_inquiry_notes(id) on delete restrict,
 actor uuid not null, reason text not null check(reason in ('privacy','incorrect','unnecessary')),
 recorded_at timestamptz not null default clock_timestamp()
);
create table hag_private.admin_contact_labels(
 contact_id uuid primary key references hag_private.hag_contacts(id) on delete restrict,
 label text not null check(length(label)<=120), revision bigint not null check(revision>0), updated_at timestamptz not null default clock_timestamp()
);
create table hag_private.admin_contact_label_audit(
 id uuid primary key default gen_random_uuid(), contact_id uuid not null references hag_private.hag_contacts(id) on delete restrict,
 actor uuid not null, label text not null, revision bigint not null, recorded_at timestamptz not null default clock_timestamp(),
 unique(contact_id,revision)
);
do $$declare t text;begin
 foreach t in array array['admin_inquiry_assignment','admin_inquiry_assignment_audit','admin_inquiry_notes','admin_inquiry_note_restrictions','admin_contact_labels','admin_contact_label_audit'] loop
  execute format('alter table hag_private.%I enable row level security',t);
  execute format('alter table hag_private.%I force row level security',t);
  execute format('revoke all on hag_private.%I from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_subscription_runtime,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts',t);
 end loop;
end$$;
create index on hag_private.admin_inquiry_notes(inquiry_id,recorded_at desc,id);
create index on hag_private.admin_inquiry_assignment_audit(inquiry_id,revision desc);
create index on hag_private.admin_contact_label_audit(contact_id,revision desc);
-- A single fixed projection RPC: no arbitrary SQL, identifiers or raw exports.
create function hag_private.admin_workspace_read(p_view text,p_query text,p_channel text,p_offset integer,p_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare proof jsonb; actor uuid; q text; rows jsonb;
begin
 proof:=hag_private.gmail_admin_proof();
 if auth.uid() is null or proof is null or (proof->>'actor')::uuid is distinct from auth.uid() then raise exception 'Access denied' using errcode='42501';end if;
 actor:=auth.uid();
 perform hag_private.workspace_assert_admission();
 if p_view is null or p_query is null or length(p_query)>150 or p_query ~ '[[:cntrl:]]' or p_offset is null or p_offset<0 or p_offset>100000 or p_offset%50<>0 or (p_channel is not null and p_channel not in ('email','sms')) then raise exception 'Invalid filter' using errcode='22023';end if;
 q:=lower(btrim(p_query));
 if p_view in ('consent','suppressions','contacts','inquiries') then
  if length(q)<2 or p_id is not null or (p_view in ('contacts','inquiries') and p_channel is not null) then raise exception 'Invalid search' using errcode='22023';end if;
 elsif p_view in ('inquiry-history','contact-history') then
  if p_id is null or q<>'' or p_channel is not null then raise exception 'Invalid history request' using errcode='22023';end if;
 elsif p_view in ('report','health') then
  if p_id is not null or q<>'' or p_channel is not null or p_offset<>0 then raise exception 'Invalid aggregate request' using errcode='22023';end if;
 else raise exception 'Invalid view' using errcode='22023';end if;
 case p_view
 when 'consent' then
  select coalesce(jsonb_agg(to_jsonb(v) order by v.recorded_at desc,v.kind,v.id),'[]'::jsonb) into rows from (
   select e.id,'legacy-topic'::text as kind,c.display_name,m.destination,e.channel,e.event_kind,e.consent_version as version,e.consent_text as wording,array[s.topic_code] as selections,e.source,e.occurred_at as recorded_at
   from hag_private.hag_consent_events e join hag_private.hag_subscriptions s on s.id=e.subscription_id join hag_private.hag_contact_methods m on m.id=s.contact_method_id join hag_private.hag_contacts c on c.id=m.contact_id
   where (p_channel is null or e.channel=p_channel) and (strpos(lower(c.display_name),q)>0 or strpos(lower(m.destination),q)>0 or strpos(e.event_kind,q)>0 or strpos(lower(e.consent_version),q)>0 or strpos(lower(s.topic_code),q)>0)
   union all
   select e.id,'sport',c.display_name,m.destination,e.channel,e.event_kind,e.version,e.wording,e.sports||e.update_types,'sport-ledger',e.occurred_at
   from hag_private.sport_consent_events e join hag_private.hag_contact_methods m on m.id=e.method_id join hag_private.hag_contacts c on c.id=m.contact_id
   where (p_channel is null or e.channel=p_channel) and (strpos(lower(c.display_name),q)>0 or strpos(lower(m.destination),q)>0 or strpos(e.event_kind,q)>0 or strpos(lower(e.version),q)>0 or strpos(lower(array_to_string(e.sports||e.update_types,' ')),q)>0)
   order by recorded_at desc,kind,id limit 51 offset p_offset) v;
 when 'suppressions' then
  select coalesce(jsonb_agg(to_jsonb(v) order by v.created_at desc,v.id),'[]'::jsonb) into rows from (
   select s.id,c.display_name,m.destination,m.channel,s.reason,s.active,s.created_at from hag_private.hag_suppressions s join hag_private.hag_contact_methods m on m.id=s.contact_method_id join hag_private.hag_contacts c on c.id=m.contact_id
   where (p_channel is null or m.channel=p_channel) and (strpos(lower(c.display_name),q)>0 or strpos(lower(m.destination),q)>0 or strpos(lower(s.reason),q)>0)
   order by s.created_at desc,s.id limit 51 offset p_offset) v;
 when 'contacts' then
  select coalesce(jsonb_agg(to_jsonb(v) order by v.created_at desc,v.id),'[]'::jsonb) into rows from (
   select c.id,c.display_name,coalesce(l.label,'') as internal_label,coalesce(l.revision,0) as revision,c.created_at
   from hag_private.hag_contacts c left join hag_private.admin_contact_labels l on l.contact_id=c.id
   where strpos(lower(c.display_name),q)>0 or strpos(lower(coalesce(l.label,'')),q)>0 or exists(select 1 from hag_private.hag_contact_methods m where m.contact_id=c.id and strpos(lower(m.destination),q)>0)
   order by c.created_at desc,c.id limit 51 offset p_offset) v;
 when 'inquiries' then
  select coalesce(jsonb_agg(to_jsonb(v) order by v.created_at desc,v.id),'[]'::jsonb) into rows from (
   select i.id,i.contact_name,i.topic_code,i.status,i.created_at,case when a.assignee is null then 'unassigned' when a.assignee=actor then 'mine' else 'another-admin' end as assignment,coalesce(a.revision,0) as revision
   from hag_private.hag_inquiries i left join hag_private.admin_inquiry_assignment a on a.inquiry_id=i.id
   where strpos(lower(i.contact_name),q)>0 or strpos(lower(i.contact_email),q)>0 or strpos(lower(i.status),q)>0 or strpos(lower(i.topic_code),q)>0
   order by i.created_at desc,i.id limit 51 offset p_offset) v;
 when 'inquiry-history' then
  select coalesce(jsonb_agg(to_jsonb(v) order by v.recorded_at desc,v.kind,v.event_id),'[]'::jsonb) into rows from (
   select 'status'::text as kind,id::text as event_id,a.actor,old_status||' → '||new_status as detail,recorded_at from hag_private.admin_inquiry_status_audit a where inquiry_id=p_id
   union all select 'assignment',id::text,a.actor,case when assignee is null then 'Released' else 'Claimed by actor' end,recorded_at from hag_private.admin_inquiry_assignment_audit a where inquiry_id=p_id
   union all select 'note',a.id::text,a.actor,case when r.note_id is null then a.note else '[Restricted from routine review]' end,a.recorded_at from hag_private.admin_inquiry_notes a left join hag_private.admin_inquiry_note_restrictions r on r.note_id=a.id where a.inquiry_id=p_id
   union all select 'note-restriction',r.note_id::text,r.actor,r.reason,r.recorded_at from hag_private.admin_inquiry_note_restrictions r join hag_private.admin_inquiry_notes n on n.id=r.note_id where n.inquiry_id=p_id
   order by recorded_at desc,kind,event_id limit 51 offset p_offset) v;
 when 'contact-history' then
  select coalesce(jsonb_agg(to_jsonb(v) order by v.recorded_at desc,v.event_id),'[]'::jsonb) into rows from (
   select 'internal-label'::text as kind,id::text as event_id,a.actor,label as detail,recorded_at from hag_private.admin_contact_label_audit a where contact_id=p_id order by recorded_at desc,id limit 51 offset p_offset) v;
 when 'report' then
  -- Chicago-local calendar days; no grouping of people or destinations.
  select coalesce(jsonb_agg(to_jsonb(v) order by v.day),'[]'::jsonb) into rows from (
   select to_char(d,'YYYY-MM-DD') as day,
    (select count(*) from hag_private.hag_inquiries i where i.created_at>=d::timestamp at time zone 'America/Chicago' and i.created_at<(d+1)::timestamp at time zone 'America/Chicago') as inquiries,
    (select count(*) from hag_private.sport_consent_events e where e.occurred_at>=d::timestamp at time zone 'America/Chicago' and e.occurred_at<(d+1)::timestamp at time zone 'America/Chicago') as sport_events
   from (select (now() at time zone 'America/Chicago')::date-g as d from generate_series(0,29) g) days) v;
 when 'health' then
  return jsonb_build_object('version',1,'view',p_view,'health',jsonb_build_object(
   'gmailEnabled',exists(select 1 from hag_private.gmail_connection where enabled),
   'welcomeRecords',(select count(*) from hag_private.subscription_email_outbox),
   'campaignRecords',(select count(*) from hag_private.campaign_delivery_queue),
   'campaignReviewRequired',(select count(*) from hag_private.campaign_delivery_queue where review_required),
   'activeEmailMethods',(select count(*) from hag_private.sport_preferences p where p.channel='email' and p.status='active' and not exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=p.method_id and s.active)),
   'activeSmsMethods',(select count(*) from hag_private.sport_preferences p where p.channel='sms' and p.status='active' and not exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=p.method_id and s.active)),
   'unassignedOpenInquiries',(select count(*) from hag_private.hag_inquiries i left join hag_private.admin_inquiry_assignment a on a.inquiry_id=i.id where i.status in ('new','reviewing','contacted') and a.assignee is null)));
 end case;
 return jsonb_build_object('version',1,'view',p_view,'rows',rows);
end$$;
create function hag_private.admin_workspace_write(p_action text,p_id uuid,p_revision bigint,p_text text,p_request uuid,p_confirm boolean)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='2s' as $$
declare proof jsonb; actor uuid; a hag_private.admin_inquiry_assignment; l hag_private.admin_contact_labels; n hag_private.admin_inquiry_notes;
begin
 proof:=hag_private.gmail_admin_proof();
 if auth.uid() is null or proof is null or (proof->>'actor')::uuid is distinct from auth.uid() then raise exception 'Access denied' using errcode='42501';end if;
 actor:=auth.uid();
 perform hag_private.workspace_assert_admission();
 if p_confirm is distinct from true or p_id is null or p_revision is null or p_revision<0 or p_text is null or p_text ~ '[[:cntrl:]]' then raise exception 'Invalid confirmed request' using errcode='22023';end if;
 if p_action in ('claim','release') then
  if p_text<>'' or p_request is not null then raise exception 'Invalid assignment' using errcode='22023';end if;
  perform 1 from hag_private.hag_inquiries where id=p_id and (p_action='release' or status in ('new','reviewing','contacted')) for update;
  if not found then return jsonb_build_object('ok',false);end if;
  select * into a from hag_private.admin_inquiry_assignment where inquiry_id=p_id;
  if coalesce(a.revision,0)<>p_revision or (p_action='claim' and a.assignee is not null) or (p_action='release' and a.assignee is distinct from actor) then return jsonb_build_object('ok',false);end if;
  insert into hag_private.admin_inquiry_assignment(inquiry_id,assignee,revision) values(p_id,case when p_action='claim' then actor end,p_revision+1)
   on conflict(inquiry_id) do update set assignee=excluded.assignee,revision=excluded.revision,updated_at=clock_timestamp() returning * into a;
  insert into hag_private.admin_inquiry_assignment_audit(inquiry_id,actor,assignee,revision) values(p_id,actor,a.assignee,a.revision);
  return jsonb_build_object('ok',true,'id',p_id,'revision',a.revision);
 elsif p_action='note' then
  if p_revision<>0 or p_request is null or length(btrim(p_text)) not between 1 and 1000 then raise exception 'Invalid note' using errcode='22023';end if;
  if not exists(select 1 from hag_private.hag_inquiries where id=p_id) then return jsonb_build_object('ok',false);end if;
  insert into hag_private.admin_inquiry_notes(id,inquiry_id,actor,note) values(p_request,p_id,actor,btrim(p_text)) on conflict do nothing;
  select * into n from hag_private.admin_inquiry_notes where id=p_request;
  if n.inquiry_id is distinct from p_id or n.actor is distinct from actor or n.note is distinct from btrim(p_text) then return jsonb_build_object('ok',false);end if;
  return jsonb_build_object('ok',true,'id',p_id,'request',p_request);
 elsif p_action='label' then
  if p_request is not null or length(btrim(p_text))>120 then raise exception 'Invalid label' using errcode='22023';end if;
  perform 1 from hag_private.hag_contacts where id=p_id for update;
  if not found then return jsonb_build_object('ok',false);end if;
  select * into l from hag_private.admin_contact_labels where contact_id=p_id;
  if coalesce(l.revision,0)<>p_revision or coalesce(l.label,'')=btrim(p_text) then return jsonb_build_object('ok',false);end if;
  insert into hag_private.admin_contact_labels(contact_id,label,revision) values(p_id,btrim(p_text),p_revision+1)
   on conflict(contact_id) do update set label=excluded.label,revision=excluded.revision,updated_at=clock_timestamp() returning * into l;
  insert into hag_private.admin_contact_label_audit(contact_id,actor,label,revision) values(p_id,actor,l.label,l.revision);
  return jsonb_build_object('ok',true,'id',p_id,'revision',l.revision);
 end if;
 raise exception 'Invalid action' using errcode='22023';
end$$;
create function public.hag_admin_workspace_read(p_view text,p_query text default '',p_channel text default null,p_offset integer default 0,p_id uuid default null)
returns jsonb language sql security invoker set search_path='' as $$select hag_private.admin_workspace_read(p_view,p_query,p_channel,p_offset,p_id)$$;
create function public.hag_admin_workspace_write(p_action text,p_id uuid,p_revision bigint,p_text text,p_request uuid,p_confirm boolean)
returns jsonb language sql security invoker set search_path='' as $$select hag_private.admin_workspace_write(p_action,p_id,p_revision,p_text,p_request,p_confirm)$$;
revoke all on function hag_private.admin_workspace_read(text,text,text,integer,uuid),hag_private.admin_workspace_write(text,uuid,bigint,text,uuid,boolean),public.hag_admin_workspace_read(text,text,text,integer,uuid),public.hag_admin_workspace_write(text,uuid,bigint,text,uuid,boolean) from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_subscription_runtime,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts;
grant execute on function hag_private.admin_workspace_read(text,text,text,integer,uuid),hag_private.admin_workspace_write(text,uuid,bigint,text,uuid,boolean),public.hag_admin_workspace_read(text,text,text,integer,uuid),public.hag_admin_workspace_write(text,uuid,bigint,text,uuid,boolean) to authenticated;
commit;

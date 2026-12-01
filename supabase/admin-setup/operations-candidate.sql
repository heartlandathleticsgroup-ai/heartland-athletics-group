-- UNPUBLISHED CANDIDATE. Apply only after isolated SQL and privilege acceptance.
-- Independent of campaign identity/gateway. No provider calls or delivery changes.
begin;
create table hag_private.admin_inquiry_triage (
 inquiry_id uuid primary key references hag_private.hag_inquiries(id) on delete restrict,
 state text not null check(state in ('new','in-progress','resolved')),
 revision bigint not null check(revision>0),
 updated_at timestamptz not null default clock_timestamp(),
 updated_by uuid not null
);
create table hag_private.admin_inquiry_triage_events (
 id uuid primary key default gen_random_uuid(),
 inquiry_id uuid not null references hag_private.admin_inquiry_triage(inquiry_id) on delete restrict,
 revision bigint not null,
 state text not null check(state in ('new','in-progress','resolved')),
 actor uuid not null,
 occurred_at timestamptz not null default clock_timestamp(),
 unique(inquiry_id,revision)
);
alter table hag_private.admin_inquiry_triage enable row level security;
alter table hag_private.admin_inquiry_triage force row level security;
alter table hag_private.admin_inquiry_triage_events enable row level security;
alter table hag_private.admin_inquiry_triage_events force row level security;
revoke all on hag_private.admin_inquiry_triage,hag_private.admin_inquiry_triage_events from public,anon,authenticated,service_role;
-- Use the same established proof as sport administration, including its session restrictions.
-- Only explicit projections; no arbitrary SQL, raw access grants, credentials or exports.
create function hag_private.operations_read(p_view text,p_query text default '',p_channel text default null,p_offset integer default 0)
returns jsonb language plpgsql volatile security definer set search_path='' as $fn$
declare q text; rows jsonb;
begin
 if auth.uid() is null or hag_private.gmail_admin_proof() is null then raise exception 'Access unavailable' using errcode='42501'; end if;
 if p_query is null or length(p_query)>80 or p_query ~ '[[:cntrl:]]' or p_offset is null or p_offset<0 or p_offset>100000 or p_offset%50<>0 or (p_channel is not null and (p_view not in ('subscribers','sports') or p_channel not in ('email','sms'))) then raise exception 'Invalid filter' using errcode='22023'; end if;
 q:=lower(btrim(p_query));
 case p_view
 when 'contacts' then
 select coalesce(jsonb_agg(to_jsonb(v) order by v.created_at desc,v.id,v.method_id),'[]'::jsonb) into rows from (
 select c.id,m.id as method_id,c.display_name,c.adult_confirmed,c.created_at,m.channel,m.destination,m.verified_at
 from hag_private.hag_contacts c left join hag_private.hag_contact_methods m on m.contact_id=c.id
 where q='' or strpos(lower(coalesce(c.display_name,'')),q)>0 or strpos(lower(coalesce(m.destination,'')),q)>0
 order by c.created_at desc,c.id,m.id limit 51 offset p_offset) v;
 when 'inquiries' then
 select coalesce(jsonb_agg(to_jsonb(v) order by v.created_at desc,v.id),'[]'::jsonb) into rows from (
 select i.id,i.contact_name,i.contact_email,i.contact_phone,t.label as topic,i.message,i.status,i.source,i.created_at,
 coalesce(a.state,'new') as triage_state,coalesce(a.revision,0) as triage_revision,a.updated_at as triage_updated_at
 from hag_private.hag_inquiries i join hag_private.hag_topics t on t.code=i.topic_code and t.purpose=i.topic_purpose
 left join hag_private.admin_inquiry_triage a on a.inquiry_id=i.id
 where q='' or strpos(lower(coalesce(i.contact_name,'')),q)>0 or strpos(lower(coalesce(i.contact_email,'')),q)>0 or strpos(lower(coalesce(i.contact_phone,'')),q)>0 or strpos(lower(t.label),q)>0 or strpos(coalesce(a.state,'new'),q)>0
 order by i.created_at desc,i.id limit 51 offset p_offset) v;
 when 'subscribers' then
 select coalesce(jsonb_agg(to_jsonb(v) order by v.created_at desc,v.id),'[]'::jsonb) into rows from (
 select s.id,c.display_name,m.destination,s.channel,t.label as topic,s.status,(s.confirmation_event_id is not null) as has_confirmation,
 exists(select 1 from hag_private.hag_suppressions x where x.contact_method_id=m.id and x.active) as suppressed,s.created_at
 from hag_private.hag_subscriptions s join hag_private.hag_contact_methods m on m.id=s.contact_method_id join hag_private.hag_contacts c on c.id=m.contact_id join hag_private.hag_topics t on t.code=s.topic_code and t.purpose=s.topic_purpose
 where (p_channel is null or s.channel=p_channel) and (q='' or strpos(lower(coalesce(c.display_name,'')),q)>0 or strpos(lower(m.destination),q)>0 or strpos(lower(t.label),q)>0 or strpos(s.status,q)>0)
 order by s.created_at desc,s.id limit 51 offset p_offset) v;
 when 'sports' then
 select coalesce(jsonb_agg(to_jsonb(v) order by v.updated_at desc,v.method_id),'[]'::jsonb) into rows from (
 select p.method_id,c.display_name,m.destination,p.channel,p.sports,p.update_types,p.status,p.revision,p.updated_at,
 exists(select 1 from hag_private.hag_suppressions x where x.contact_method_id=m.id and x.active) as suppressed
 from hag_private.sport_preferences p join hag_private.hag_contact_methods m on m.id=p.method_id join hag_private.hag_contacts c on c.id=m.contact_id
 where (p_channel is null or p.channel=p_channel) and (q='' or strpos(lower(coalesce(c.display_name,'')),q)>0 or strpos(lower(m.destination),q)>0 or strpos(array_to_string(p.sports,' '),q)>0 or strpos(array_to_string(p.update_types,' '),q)>0 or strpos(p.status,q)>0)
 order by p.updated_at desc,p.method_id limit 51 offset p_offset) v;
 when 'report' then
 if q<>'' or p_offset<>0 or p_channel is not null then raise exception 'Invalid report filter' using errcode='22023';end if;
 return jsonb_build_object('version',1,'report',jsonb_build_object(
 'contacts',(select count(*) from hag_private.hag_contacts),
 'contact_methods',(select count(*) from hag_private.hag_contact_methods),
 'inquiries',(select count(*) from hag_private.hag_inquiries),
 'inquiries_new',(select count(*) from hag_private.hag_inquiries i left join hag_private.admin_inquiry_triage a on a.inquiry_id=i.id where coalesce(a.state,'new')='new'),
 'inquiries_in_progress',(select count(*) from hag_private.admin_inquiry_triage where state='in-progress'),
 'inquiries_resolved',(select count(*) from hag_private.admin_inquiry_triage where state='resolved'),
 'legacy_topic_opt_ins',(select count(*) from hag_private.hag_subscriptions),
 'sport_email_active_unsuppressed',(select count(*) from hag_private.sport_preferences p where p.channel='email' and p.status='active' and not exists(select 1 from hag_private.hag_suppressions x where x.contact_method_id=p.method_id and x.active)),
 'sport_sms_active_unsuppressed',(select count(*) from hag_private.sport_preferences p where p.channel='sms' and p.status='active' and not exists(select 1 from hag_private.hag_suppressions x where x.contact_method_id=p.method_id and x.active)),
 'sport_pending',(select count(*) from hag_private.sport_preferences where status='pending'),
 'sport_withdrawn',(select count(*) from hag_private.sport_preferences where status='withdrawn'),
 'active_suppression_records',(select count(*) from hag_private.hag_suppressions where active)));
 else raise exception 'Invalid view' using errcode='22023';
 end case;
 return jsonb_build_object('version',1,'rows',rows);
end $fn$;
create function hag_private.operations_triage(p_id uuid,p_revision bigint,p_state text)
returns jsonb language plpgsql volatile security definer set search_path='' as $fn$
declare proof jsonb; actor uuid; a hag_private.admin_inquiry_triage;
begin
 proof:=hag_private.gmail_admin_proof();
 if auth.uid() is null or proof is null then raise exception 'Access unavailable' using errcode='42501';end if;
 actor:=(proof->>'actor')::uuid;
 if actor is null or p_id is null or p_revision is null or p_revision<0 or p_state is null or p_state not in ('new','in-progress','resolved') then raise exception 'Invalid triage request' using errcode='22023';end if;
 if not exists(select 1 from hag_private.hag_inquiries where id=p_id) then return jsonb_build_object('ok',false);end if;
 if p_revision=0 then
 insert into hag_private.admin_inquiry_triage(inquiry_id,state,revision,updated_by) values(p_id,p_state,1,actor) on conflict do nothing returning * into a;
 else
 update hag_private.admin_inquiry_triage set state=p_state,revision=revision+1,updated_by=actor,updated_at=clock_timestamp() where inquiry_id=p_id and revision=p_revision and state<>p_state returning * into a;
 end if;
 if a.inquiry_id is null then return jsonb_build_object('ok',false);end if;
 insert into hag_private.admin_inquiry_triage_events(inquiry_id,revision,state,actor) values(a.inquiry_id,a.revision,a.state,actor);
 return jsonb_build_object('ok',true,'id',a.inquiry_id,'state',a.state,'revision',a.revision);
end $fn$;
-- Exposed RPCs are invoker wrappers; privileged implementations remain in the private schema.
revoke all on function hag_private.operations_read(text,text,text,integer),hag_private.operations_triage(uuid,bigint,text) from public,anon,authenticated,service_role;
grant execute on function hag_private.operations_read(text,text,text,integer),hag_private.operations_triage(uuid,bigint,text) to authenticated;
create function public.hag_operations_read(p_view text,p_query text default '',p_channel text default null,p_offset integer default 0)
returns jsonb language sql volatile security invoker set search_path='' as $wrap$
 select hag_private.operations_read(p_view,p_query,p_channel,p_offset)
$wrap$;
create function public.hag_operations_triage(p_id uuid,p_revision bigint,p_state text)
returns jsonb language sql volatile security invoker set search_path='' as $wrap$
 select hag_private.operations_triage(p_id,p_revision,p_state)
$wrap$;
revoke all on function public.hag_operations_read(text,text,text,integer),public.hag_operations_triage(uuid,bigint,text) from public,anon,authenticated,service_role;
grant execute on function public.hag_operations_read(text,text,text,integer),public.hag_operations_triage(uuid,bigint,text) to authenticated;
commit;

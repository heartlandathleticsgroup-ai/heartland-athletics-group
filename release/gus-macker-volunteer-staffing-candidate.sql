begin;
-- Private shift capacity and attendance, independent of public intake and messaging.
alter table hag_private.gm_volunteers add constraint gm_volunteer_event_id_unique unique(event_id,id);
create table hag_private.gm_volunteer_shifts(
 id uuid primary key,event_id uuid not null references hag_private.gm_volunteer_campaigns(event_id),label text not null check(length(btrim(label)) between 1 and 100),
 role_code text not null check(role_code in ('registration','scorekeeping','court','setup','hospitality','information','cleanup','any')),
 station text not null check(length(station)<=120),shift_day date not null,start_time time not null,end_time time not null check(end_time>start_time and end_time<time '24:00'),
 capacity integer not null check(capacity between 1 and 250),revision bigint not null default 1,unique(event_id,id));
create table hag_private.gm_volunteer_allocations(
 id uuid primary key,event_id uuid not null,shift_id uuid not null,volunteer_id uuid not null,headcount integer not null check(headcount between 1 and 25),
 state text not null default 'assigned' check(state in ('assigned','cancelled','completed')),
 attended integer not null default 0 check(attended between 0 and headcount),person_hours numeric(7,2) not null default 0 check(person_hours>=0 and person_hours<=attended*24),
 revision bigint not null default 1,foreign key(event_id,shift_id) references hag_private.gm_volunteer_shifts(event_id,id),foreign key(event_id,volunteer_id) references hag_private.gm_volunteers(event_id,id),
 check(state='completed' or (attended=0 and person_hours=0)));
create unique index gm_volunteer_one_active_shift on hag_private.gm_volunteer_allocations(event_id,shift_id,volunteer_id) where state<>'cancelled';
create index gm_volunteer_allocation_contact on hag_private.gm_volunteer_allocations(event_id,volunteer_id);
create table hag_private.gm_staffing_audit(
 id bigint generated always as identity primary key,event_id uuid not null references hag_private.gm_events(id),actor uuid not null,action text not null,record_id uuid not null,before_record jsonb,after_record jsonb not null,recorded_at timestamptz not null default clock_timestamp());
do $$declare t text;r record;begin
 foreach t in array array['gm_volunteer_shifts','gm_volunteer_allocations','gm_staffing_audit'] loop
  execute format('alter table hag_private.%I enable row level security',t);execute format('alter table hag_private.%I force row level security',t);
  execute format('revoke all on hag_private.%I from public,anon,authenticated,service_role',t);
  for r in select rolname from pg_catalog.pg_roles where left(rolname,4)='hag_' loop execute format('revoke all on hag_private.%I from %I',t,r.rolname);end loop;
 end loop;
end$$;
revoke all on sequence hag_private.gm_staffing_audit_id_seq from public,anon,authenticated,service_role;
-- Existing volunteer review holds the same campaign row lock. Require explicit
-- cancellation before withdrawal; completed historical attendance is retained.
create function hag_private.gm_staffing_review_guard() returns trigger language plpgsql security invoker set search_path='' as $$
begin
 if new.status<>'confirmed' and exists(select 1 from hag_private.gm_volunteer_allocations a where a.event_id=old.event_id and a.volunteer_id=old.id and a.state='assigned') then
  raise exception 'Cancel active shift assignments before changing volunteer status' using errcode='22023';
 end if;
 return new;
end$$;
revoke all on function hag_private.gm_staffing_review_guard() from public,anon,authenticated,service_role;
create trigger gm_staffing_review_guard before update of status on hag_private.gm_volunteers for each row execute function hag_private.gm_staffing_review_guard();
create function hag_private.gm_staffing_admin(p_action text,p_event uuid,p_data jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path='' set lock_timeout='2s' as $$
declare proof jsonb:=hag_private.gmail_admin_proof();actor uuid:=auth.uid();rid uuid;rev bigint;oldrow jsonb;newrow jsonb;
 s hag_private.gm_volunteer_shifts%rowtype;a hag_private.gm_volunteer_allocations%rowtype;v hag_private.gm_volunteers%rowtype;
 d date;starts date;ends date;begin_at time;end_at time;cap integer;n integer;att integer;hrs numeric;sid uuid;vid uuid;
begin
 if actor is null or proof is null or (proof->>'actor')::uuid is distinct from actor then raise exception 'Fresh administrator verification required' using errcode='42501';end if;
 if p_action is null or p_action not in ('snapshot','save-shift','assign','cancel','attendance') or p_event is null or p_data is null or jsonb_typeof(p_data)<>'object' or octet_length(p_data::text)>5000 then raise exception 'Invalid request' using errcode='22023';end if;
 perform 1 from hag_private.gm_volunteer_campaigns where event_id=p_event for update;if not found then raise exception 'Event unavailable' using errcode='22023';end if;
 select starts_on,ends_on into starts,ends from hag_private.gm_events where id=p_event;
 if p_action='snapshot' then
  if p_data<>'{}'::jsonb then raise exception 'Unexpected arguments' using errcode='22023';end if;
  return jsonb_build_object('ok',true,'event',p_event,'startsOn',starts,'endsOn',ends,
   'shifts',(select coalesce(jsonb_agg(to_jsonb(x) order by x.shift_day,x.start_time,x.label),'[]') from hag_private.gm_volunteer_shifts x where event_id=p_event),
   'allocations',(select coalesce(jsonb_agg(to_jsonb(x) order by x.shift_id,x.id),'[]') from hag_private.gm_volunteer_allocations x where event_id=p_event));
 end if;
 if p_data->'confirm' is distinct from 'true'::jsonb then raise exception 'Confirmation required' using errcode='22023';end if;
 rid:=(p_data->>'id')::uuid;rev:=(p_data->>'revision')::bigint;
 if rid is null then raise exception 'Invalid ID' using errcode='22023';end if;
 if p_action='save-shift' then
  select * into s from hag_private.gm_volunteer_shifts where event_id=p_event and id=rid;
  if (not found and rev is distinct from 0) or (s.id is not null and rev is distinct from s.revision) then return jsonb_build_object('ok',false,'reason','changed');end if;
  d:=(p_data->>'shift_day')::date;begin_at:=(p_data->>'start_time')::time;end_at:=(p_data->>'end_time')::time;cap:=(p_data->>'capacity')::integer;
  -- Setup/teardown may occur one day before or after the event. Public admission cutoff remains unchanged.
  if d is null or d<starts-1 or d>ends+1 or begin_at is null or end_at is null or end_at<=begin_at or cap is null or cap<1 or cap>250 then raise exception 'Invalid shift' using errcode='22023';end if;
  if d not between starts and ends and p_data->>'role_code' is distinct from 'setup' then raise exception 'Only setup/teardown may be scheduled outside event days' using errcode='22023';end if;
  if s.id is null then
   if (select count(*) from hag_private.gm_volunteer_shifts where event_id=p_event)>=300 then raise exception 'Shift limit';end if;
   insert into hag_private.gm_volunteer_shifts(id,event_id,label,role_code,station,shift_day,start_time,end_time,capacity) values(rid,p_event,btrim(p_data->>'label'),p_data->>'role_code',coalesce(p_data->>'station',''),d,begin_at,end_at,cap);
  else
   oldrow:=to_jsonb(s);
   if exists(select 1 from hag_private.gm_volunteer_allocations x where event_id=p_event and shift_id=rid and state<>'cancelled') and (d<>s.shift_day or begin_at<>s.start_time or end_at<>s.end_time or p_data->>'role_code' is distinct from s.role_code or btrim(p_data->>'label') is distinct from s.label or coalesce(p_data->>'station','') is distinct from s.station) then raise exception 'Assigned shift details are locked' using errcode='22023';end if;
   if cap<(select coalesce(sum(headcount),0) from hag_private.gm_volunteer_allocations where event_id=p_event and shift_id=rid and state<>'cancelled') then raise exception 'Capacity below assigned people' using errcode='22023';end if;
   update hag_private.gm_volunteer_shifts set label=btrim(p_data->>'label'),role_code=p_data->>'role_code',station=coalesce(p_data->>'station',''),shift_day=d,start_time=begin_at,end_time=end_at,capacity=cap,revision=revision+1 where event_id=p_event and id=rid;
  end if;
  select to_jsonb(x) into newrow from hag_private.gm_volunteer_shifts x where event_id=p_event and id=rid;
 elsif p_action='assign' then
  sid:=(p_data->>'shift_id')::uuid;vid:=(p_data->>'volunteer_id')::uuid;n:=(p_data->>'headcount')::integer;
  select * into s from hag_private.gm_volunteer_shifts where event_id=p_event and id=sid;
  select * into v from hag_private.gm_volunteers where event_id=p_event and id=vid;
  if s.id is null or v.id is null or v.status<>'confirmed' or n is null or n<1 or n>v.group_size then raise exception 'Invalid assignment' using errcode='22023';end if;
  if s.shift_day not between starts and ends or (extract(isodow from s.shift_day)=6 and v.availability='sunday') or (extract(isodow from s.shift_day)=7 and v.availability='saturday') or extract(isodow from s.shift_day) not in (6,7) then raise exception 'Volunteer availability does not cover this shift' using errcode='22023';end if;
  if (select coalesce(sum(headcount),0) from hag_private.gm_volunteer_allocations where event_id=p_event and shift_id=sid and state<>'cancelled')+n>s.capacity then raise exception 'Shift capacity exceeded' using errcode='22023';end if;
  -- Conservative group scheduling: one registration cannot hold overlapping shifts.
  if exists(select 1 from hag_private.gm_volunteer_allocations x join hag_private.gm_volunteer_shifts y on y.event_id=x.event_id and y.id=x.shift_id where x.event_id=p_event and x.volunteer_id=vid and x.state<>'cancelled' and y.shift_day=s.shift_day and y.start_time<s.end_time and s.start_time<y.end_time) then raise exception 'Overlapping assignment' using errcode='22023';end if;
  if (select count(*) from hag_private.gm_volunteer_allocations where event_id=p_event)>=4000 then raise exception 'Assignment limit';end if;
  insert into hag_private.gm_volunteer_allocations(id,event_id,shift_id,volunteer_id,headcount) values(rid,p_event,sid,vid,n);
  select to_jsonb(x) into newrow from hag_private.gm_volunteer_allocations x where event_id=p_event and id=rid;
 else
  select * into a from hag_private.gm_volunteer_allocations where event_id=p_event and id=rid;
  if not found or rev is distinct from a.revision then return jsonb_build_object('ok',false,'reason','changed');end if;
  oldrow:=to_jsonb(a);
  if p_action='cancel' then
   if a.state<>'assigned' then raise exception 'Only active assignments may be cancelled' using errcode='22023';end if;
   update hag_private.gm_volunteer_allocations set state='cancelled',revision=revision+1 where event_id=p_event and id=rid;
  else
   select * into s from hag_private.gm_volunteer_shifts where event_id=p_event and id=a.shift_id;
   att:=(p_data->>'attended')::integer;hrs:=(p_data->>'person_hours')::numeric;
   if a.state='cancelled' or clock_timestamp()<((s.shift_day+s.end_time) at time zone 'America/Chicago') or att is null or att<0 or att>a.headcount or hrs is null or hrs<0 or hrs>att*extract(epoch from (s.end_time-s.start_time))/3600 or hrs<>round(hrs,2) then raise exception 'Invalid or premature attendance' using errcode='22023';end if;
   update hag_private.gm_volunteer_allocations set state='completed',attended=att,person_hours=hrs,revision=revision+1 where event_id=p_event and id=rid;
  end if;
  select to_jsonb(x) into newrow from hag_private.gm_volunteer_allocations x where event_id=p_event and id=rid;
 end if;
 insert into hag_private.gm_staffing_audit(event_id,actor,action,record_id,before_record,after_record) values(p_event,actor,p_action,rid,oldrow,newrow);
 return jsonb_build_object('ok',true);
end$$;
create function public.hag_admin_gm_staffing(p_action text,p_event uuid,p_data jsonb default '{}'::jsonb) returns jsonb language sql security invoker set search_path='' as $$select hag_private.gm_staffing_admin(p_action,p_event,p_data)$$;
revoke all on function hag_private.gm_staffing_admin(text,uuid,jsonb),public.hag_admin_gm_staffing(text,uuid,jsonb) from public,anon,authenticated,service_role;
do $$declare r record;begin for r in select rolname from pg_catalog.pg_roles where left(rolname,4)='hag_' loop
 execute format('revoke all on function hag_private.gm_staffing_admin(text,uuid,jsonb),public.hag_admin_gm_staffing(text,uuid,jsonb),hag_private.gm_staffing_review_guard() from %I',r.rolname);
 execute format('revoke all on sequence hag_private.gm_staffing_audit_id_seq from %I',r.rolname);
end loop;end$$;
grant execute on function hag_private.gm_staffing_admin(text,uuid,jsonb),public.hag_admin_gm_staffing(text,uuid,jsonb) to authenticated;
commit;

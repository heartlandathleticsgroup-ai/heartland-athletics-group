begin;
-- Separate from subscriber, inquiry, SMS and payment systems.
create table hag_private.gm_volunteer_campaigns(
 event_id uuid primary key references hag_private.gm_events(id),enabled boolean not null default false,opens_at timestamptz,closes_at timestamptz not null,
 agreement_version text not null check(length(agreement_version) between 1 and 80),revision bigint not null default 1,
 check(opens_at is null or opens_at<closes_at),check(not enabled or opens_at is not null));
insert into hag_private.gm_volunteer_campaigns(event_id,closes_at,agreement_version) values
 ('20270000-0000-4000-8000-000000000001','2027-05-31 00:00 America/Chicago','gm-2027-adult-contact-v1');
create table hag_private.gm_volunteers(
 id uuid primary key,event_id uuid not null references hag_private.gm_volunteer_campaigns(event_id),
 name text not null check(length(name) between 2 and 100),email text not null check(length(email)<=254),phone text not null check(length(phone) between 7 and 30),
 organization text not null check(length(organization)<=120),registrant text not null check(registrant in ('adult','guardian','group-lead')),
 group_size integer not null check(group_size between 1 and 25),
 role_preference text not null check(role_preference in ('registration','scorekeeping','court','setup','hospitality','information','cleanup','any')),
 availability text not null check(availability in ('saturday','sunday','both')),shift_preference text not null check(shift_preference in ('morning','afternoon','flexible')),
 comments text not null check(length(comments)<=500),agreement_version text not null,consented_at timestamptz not null default clock_timestamp(),
 status text not null default 'pending' check(status in ('pending','confirmed','declined','withdrawn')),
 assignment text not null default '' check(length(assignment)<=150),assigned_day text check(assigned_day in ('saturday','sunday','both')),
 assigned_shift text check(assigned_shift in ('morning','afternoon','flexible')),hours numeric(5,2) not null default 0 check(hours between 0 and 48),
 revision bigint not null default 1,created_at timestamptz not null default clock_timestamp(),
 check(registrant<>'adult' or group_size=1),check(assigned_day is null or availability='both' or assigned_day=availability),
 check(status='confirmed' or (assignment='' and assigned_day is null and assigned_shift is null and hours=0)),
 check((assignment='')=(assigned_day is null)),check((assigned_day is null)=(assigned_shift is null)));
create unique index gm_volunteer_contact on hag_private.gm_volunteers(event_id,lower(email));
create table hag_private.gm_volunteer_ingress_identity(user_id uuid primary key,enabled boolean not null default false);
create table hag_private.gm_volunteer_audit(id bigint generated always as identity primary key,event_id uuid not null references hag_private.gm_events(id),actor uuid not null,action text not null,record_id uuid not null,old_revision bigint,new_revision bigint not null,created_at timestamptz not null default clock_timestamp());
do $$declare t text;r record;begin
 foreach t in array array['gm_volunteer_campaigns','gm_volunteers','gm_volunteer_ingress_identity','gm_volunteer_audit'] loop
 execute format('alter table hag_private.%I enable row level security',t);
 execute format('alter table hag_private.%I force row level security',t);
 execute format('revoke all on hag_private.%I from public,anon,authenticated,service_role',t);
 for r in select rolname from pg_catalog.pg_roles where left(rolname,4)='hag_' loop execute format('revoke all on hag_private.%I from %I',t,r.rolname);end loop;
 end loop;
end$$;
revoke all on sequence hag_private.gm_volunteer_audit_id_seq from public,anon,authenticated,service_role;
create function hag_private.gm_volunteer_is_open(enabled boolean,opens_at timestamptz,closes_at timestamptz,event_end date,at_time timestamptz)
returns boolean language sql immutable security invoker set search_path='' as $$
 select coalesce(enabled and opens_at<=at_time and at_time<closes_at and at_time<((event_end+1)::timestamp at time zone 'America/Chicago'),false)
$$;
-- Machine identity is scoped exclusively to public campaign status and admission.
create function hag_private.gm_volunteer_machine(p_action text,p_event uuid,p_data jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path='' set lock_timeout='2s' as $$
declare c hag_private.gm_volunteer_campaigns%rowtype;event_end date;u uuid:=auth.uid();sid text:=auth.jwt()->>'session_id';rid uuid;email_value text;at_time timestamptz;
begin
 if u is null or sid is null or sid !~ '^[0-9a-fA-F-]{36}$' or not exists(select 1 from hag_private.gm_volunteer_ingress_identity where user_id=u and enabled)
 or not exists(select 1 from auth.users x join auth.sessions s on s.user_id=x.id where x.id=u and x.email_confirmed_at is not null and not coalesce(x.is_anonymous,false) and (x.banned_until is null or x.banned_until<=now()) and s.id=sid::uuid and (s.not_after is null or s.not_after>now()))
 or exists(select 1 from hag_private.hag_staff where user_id=u) then raise exception 'Access denied' using errcode='42501';end if;
 if p_action is null or p_action not in ('status','admit') or p_event is null or p_data is null or jsonb_typeof(p_data)<>'object' or octet_length(p_data::text)>5000 then raise exception 'Invalid request' using errcode='22023';end if;
 select * into c from hag_private.gm_volunteer_campaigns where event_id=p_event for update;
 select ends_on into event_end from hag_private.gm_events where id=p_event;
 at_time:=clock_timestamp();
 if not hag_private.gm_volunteer_is_open(c.enabled,c.opens_at,c.closes_at,event_end,at_time) then return jsonb_build_object('ok',true,'open',false);end if;
 if p_action='status' then
  if p_data<>'{}'::jsonb then raise exception 'Invalid request' using errcode='22023';end if;
  return jsonb_build_object('ok',true,'open',true,'closesAt',least(c.closes_at,((event_end+1)::timestamp at time zone 'America/Chicago')),'agreementVersion',c.agreement_version);
 end if;
 if p_data->'agree' is distinct from 'true'::jsonb or p_data->>'agreement_version' is distinct from c.agreement_version or p_data->>'registrant' not in ('adult','guardian','group-lead') then raise exception 'Adult agreement required' using errcode='22023';end if;
 rid:=(p_data->>'id')::uuid;email_value:=lower(btrim(p_data->>'email'));
 if (p_data->>'registrant'='adult' and p_data->>'group_size' is distinct from '1')
 or length(regexp_replace(coalesce(p_data->>'phone',''),'[^0-9]','','g'))<7
 or rid is null or email_value is null or email_value !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' or (p_data->>'phone') !~ '^[+0-9() .-]{7,30}$' then raise exception 'Invalid contact' using errcode='22023';end if;
 -- Idempotent per request and contact; do not reveal whether an email is already registered.
 if exists(select 1 from hag_private.gm_volunteers where id=rid or (event_id=p_event and lower(email)=email_value)) then return jsonb_build_object('ok',true,'open',true,'accepted',true);end if;
 if (select count(*) from hag_private.gm_volunteers where event_id=p_event)>=1000 or (select count(*) from hag_private.gm_volunteers where event_id=p_event and created_at>at_time-interval '1 minute')>=15 then return jsonb_build_object('ok',false,'open',true);end if;
 insert into hag_private.gm_volunteers(id,event_id,name,email,phone,organization,registrant,group_size,role_preference,availability,shift_preference,comments,agreement_version)
 values(rid,p_event,btrim(p_data->>'name'),email_value,btrim(p_data->>'phone'),coalesce(p_data->>'organization',''),p_data->>'registrant',(p_data->>'group_size')::integer,p_data->>'role_preference',p_data->>'availability',p_data->>'shift_preference',coalesce(p_data->>'comments',''),c.agreement_version);
 return jsonb_build_object('ok',true,'open',true,'accepted',true);
end$$;
create function public.hag_gm_volunteer_machine(p_action text,p_event uuid,p_data jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path='' as $$select hag_private.gm_volunteer_machine(p_action,p_event,p_data)$$;
create function hag_private.gm_volunteer_admin(p_action text,p_event uuid,p_data jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path='' set lock_timeout='2s' as $$
declare proof jsonb:=hag_private.gmail_admin_proof();c hag_private.gm_volunteer_campaigns%rowtype;v hag_private.gm_volunteers%rowtype;d date;opening timestamptz;active boolean;rid uuid;rev bigint;new_status text;
begin
 if auth.uid() is null or proof is null or (proof->>'actor')::uuid is distinct from auth.uid() then raise exception 'Fresh administrator verification required' using errcode='42501';end if;
 if p_action is null or p_action not in ('snapshot','campaign','review') or p_event is null or p_data is null or jsonb_typeof(p_data)<>'object' or octet_length(p_data::text)>5000 then raise exception 'Invalid request' using errcode='22023';end if;
 select * into c from hag_private.gm_volunteer_campaigns where event_id=p_event for update;if not found then raise exception 'Event unavailable' using errcode='22023';end if;
 select ends_on into d from hag_private.gm_events where id=p_event;
 if p_action='snapshot' then
  return jsonb_build_object('ok',true,'event',p_event,'campaign',to_jsonb(c),'open',hag_private.gm_volunteer_is_open(c.enabled,c.opens_at,c.closes_at,d,clock_timestamp()),'rows',(select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc,x.id),'[]') from hag_private.gm_volunteers x where event_id=p_event));
 end if;
 if p_data->'confirm' is distinct from 'true'::jsonb then raise exception 'Confirmation required' using errcode='22023';end if;
 rev:=(p_data->>'revision')::bigint;
 if p_action='campaign' then
  if rev is distinct from c.revision then return jsonb_build_object('ok',false,'reason','changed');end if;
  if jsonb_typeof(p_data->'enabled') is distinct from 'boolean' then raise exception 'Invalid state' using errcode='22023';end if;
  active:=(p_data->>'enabled')::boolean;opening:=((p_data->>'opens_on')::date::timestamp at time zone 'America/Chicago');
  if active and (opening is null or opening>=c.closes_at or clock_timestamp()>=least(c.closes_at,((d+1)::timestamp at time zone 'America/Chicago'))) then raise exception 'Campaign has ended or opening date invalid' using errcode='22023';end if;
  update hag_private.gm_volunteer_campaigns set enabled=active,opens_at=coalesce(opening,opens_at),revision=revision+1 where event_id=p_event;
  insert into hag_private.gm_volunteer_audit(event_id,actor,action,record_id,old_revision,new_revision) values(p_event,auth.uid(),'campaign',p_event,rev,rev+1);
 else
  rid:=(p_data->>'id')::uuid;select * into v from hag_private.gm_volunteers where id=rid and event_id=p_event for update;
  if not found or rev is distinct from v.revision then return jsonb_build_object('ok',false,'reason','changed');end if;
  new_status:=p_data->>'status';
  update hag_private.gm_volunteers set status=new_status,assignment=case when new_status='confirmed' then coalesce(p_data->>'assignment','') else '' end,
   assigned_day=case when new_status='confirmed' then nullif(p_data->>'assigned_day','') end,assigned_shift=case when new_status='confirmed' then nullif(p_data->>'assigned_shift','') end,
   hours=case when new_status='confirmed' then coalesce((p_data->>'hours')::numeric,0) else 0 end,revision=revision+1 where id=rid and event_id=p_event;
  insert into hag_private.gm_volunteer_audit(event_id,actor,action,record_id,old_revision,new_revision) values(p_event,auth.uid(),'review',rid,rev,rev+1);
 end if;
 return jsonb_build_object('ok',true);
end$$;
create function public.hag_admin_gm_volunteers(p_action text,p_event uuid,p_data jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path='' as $$select hag_private.gm_volunteer_admin(p_action,p_event,p_data)$$;
revoke all on function hag_private.gm_volunteer_is_open(boolean,timestamptz,timestamptz,date,timestamptz),hag_private.gm_volunteer_machine(text,uuid,jsonb),public.hag_gm_volunteer_machine(text,uuid,jsonb),hag_private.gm_volunteer_admin(text,uuid,jsonb),public.hag_admin_gm_volunteers(text,uuid,jsonb) from public,anon,authenticated,service_role;
do $$declare r record;begin for r in select rolname from pg_catalog.pg_roles where left(rolname,4)='hag_' loop
 execute format('revoke all on function hag_private.gm_volunteer_is_open(boolean,timestamptz,timestamptz,date,timestamptz),hag_private.gm_volunteer_machine(text,uuid,jsonb),public.hag_gm_volunteer_machine(text,uuid,jsonb),hag_private.gm_volunteer_admin(text,uuid,jsonb),public.hag_admin_gm_volunteers(text,uuid,jsonb) from %I',r.rolname);
 execute format('revoke all on sequence hag_private.gm_volunteer_audit_id_seq from %I',r.rolname);
end loop;end$$;
grant execute on function hag_private.gm_volunteer_machine(text,uuid,jsonb),public.hag_gm_volunteer_machine(text,uuid,jsonb),hag_private.gm_volunteer_admin(text,uuid,jsonb),public.hag_admin_gm_volunteers(text,uuid,jsonb) to authenticated;
commit;

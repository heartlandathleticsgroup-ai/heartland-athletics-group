begin;
-- Private event operations. Records agreements; does not execute contracts or payments.
alter table hag_private.gm_budget_lines add constraint gm_budget_event_id_unique unique(event_id,id);
create table hag_private.gm_vendors(
 id uuid primary key,event_id uuid not null references hag_private.gm_events(id),
 name text not null check(length(btrim(name)) between 1 and 150),category text not null check(category in ('venue','equipment','food','medical','security','sanitation','printing','transport','other')),
 contact_name text not null check(length(contact_name)<=150),email text not null check(length(email)<=254),phone text not null check(length(phone)<=60),billing_address text not null check(length(billing_address)<=500),
 state text not null check(state in ('prospect','quoted','selected','confirmed','completed','cancelled')),follow_up date,notes text not null check(length(notes)<=1000),
 revision bigint not null default 1,unique(event_id,id));
create unique index gm_vendor_name_unique on hag_private.gm_vendors(event_id,lower(btrim(name)));
create table hag_private.gm_agreements(
 id uuid primary key,event_id uuid not null references hag_private.gm_events(id),vendor_id uuid,budget_id uuid,
 title text not null check(length(btrim(title)) between 1 and 150),kind text not null check(kind in ('contract','insurance','permit','agreement','other')),
 state text not null check(state in ('needed','requested','received','verified','cancelled')),
 reference text not null check(length(reference)<=150),due_on date,verified_on date,valid_from date,valid_until date,
 notes text not null check(length(notes)<=1000),revision bigint not null default 1,
 foreign key(event_id,vendor_id) references hag_private.gm_vendors(event_id,id),foreign key(event_id,budget_id) references hag_private.gm_budget_lines(event_id,id),
 check(valid_until is null or valid_from is null or valid_until>=valid_from),check((state='verified')=(verified_on is not null)),
 check(state<>'verified' or (kind not in ('insurance','permit') or (valid_from is not null and valid_until is not null))));
create table hag_private.gm_event_tasks(
 id uuid primary key,event_id uuid not null references hag_private.gm_events(id),vendor_id uuid,
 title text not null check(length(btrim(title)) between 1 and 150),category text not null check(category in ('planning','site','equipment','staffing','safety','registration','marketing','finance','cleanup','other')),
 state text not null check(state in ('todo','in-progress','blocked','complete','cancelled')),priority text not null check(priority in ('normal','high','critical')),
 owner_label text not null check(length(owner_label)<=120),due_on date,completed_on date,notes text not null check(length(notes)<=1000),revision bigint not null default 1,
 foreign key(event_id,vendor_id) references hag_private.gm_vendors(event_id,id),
 check((state='complete')=(completed_on is not null)));
create table hag_private.gm_operations_audit(
 id bigint generated always as identity primary key,event_id uuid not null references hag_private.gm_events(id),actor uuid not null,action text not null,record_id uuid not null,before_record jsonb,after_record jsonb not null,recorded_at timestamptz not null default clock_timestamp());
create index gm_agreement_event on hag_private.gm_agreements(event_id,due_on);
create index gm_task_event on hag_private.gm_event_tasks(event_id,due_on);
do $$declare t text;r record;begin
 foreach t in array array['gm_vendors','gm_agreements','gm_event_tasks','gm_operations_audit'] loop
 execute format('alter table hag_private.%I enable row level security',t);
 execute format('alter table hag_private.%I force row level security',t);
 execute format('revoke all on hag_private.%I from public,anon,authenticated,service_role',t);
 for r in select rolname from pg_catalog.pg_roles where left(rolname,4)='hag_' loop execute format('revoke all on hag_private.%I from %I',t,r.rolname);end loop;
 end loop;
end$$;
revoke all on sequence hag_private.gm_operations_audit_id_seq from public,anon,authenticated,service_role;
create function hag_private.gm_operations_admin(p_action text,p_event uuid,p_data jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path='' set lock_timeout='2s' as $$
declare proof jsonb:=hag_private.gmail_admin_proof();actor uuid:=auth.uid();rid uuid;rev bigint;oldrow jsonb;newrow jsonb;relation_name text;state_value text;kind_value text;
 day date:=(clock_timestamp() at time zone 'America/Chicago')::date;starts date;ends date;verified date;completed date;valid_from_value date;valid_until_value date;vid uuid;bid uuid;
begin
 if actor is null or proof is null or (proof->>'actor')::uuid is distinct from actor then raise exception 'Fresh administrator verification required' using errcode='42501';end if;
 if p_action is null or p_action not in ('snapshot','save-vendor','save-agreement','save-task') or p_event is null or p_data is null or jsonb_typeof(p_data)<>'object' or octet_length(p_data::text)>10000 then raise exception 'Invalid request' using errcode='22023';end if;
 -- Common event lock also serializes linked budget changes.
 select starts_on,ends_on into starts,ends from hag_private.gm_events where id=p_event for update;
 if not found then raise exception 'Event unavailable' using errcode='22023';end if;
 if p_action='snapshot' then
  if p_data<>'{}'::jsonb then raise exception 'Unexpected arguments' using errcode='22023';end if;
  return jsonb_build_object('ok',true,'event',p_event,'today',day,'startsOn',starts,'endsOn',ends,
  'vendors',(select coalesce(jsonb_agg(to_jsonb(x) order by lower(x.name),x.id),'[]') from hag_private.gm_vendors x where event_id=p_event),
  'agreements',(select coalesce(jsonb_agg(to_jsonb(x) order by x.due_on,x.title,x.id),'[]') from hag_private.gm_agreements x where event_id=p_event),
  'tasks',(select coalesce(jsonb_agg(to_jsonb(x) order by x.due_on,x.title,x.id),'[]') from hag_private.gm_event_tasks x where event_id=p_event));
 end if;
 if p_data->'confirm' is distinct from 'true'::jsonb then raise exception 'Confirmation required' using errcode='22023';end if;
 rid:=(p_data->>'id')::uuid;rev:=(p_data->>'revision')::bigint;state_value:=p_data->>'state';
 if rid is null or rev is null or rev<0 or state_value is null then raise exception 'Invalid record' using errcode='22023';end if;
 relation_name:=case p_action when 'save-vendor' then 'gm_vendors' when 'save-agreement' then 'gm_agreements' else 'gm_event_tasks' end;
 execute format('select to_jsonb(x) from hag_private.%I x where event_id=$1 and id=$2',relation_name) into oldrow using p_event,rid;
 if (oldrow is null and rev<>0) or (oldrow is not null and rev is distinct from (oldrow->>'revision')::bigint) then return jsonb_build_object('ok',false,'reason','changed');end if;
 if p_action='save-vendor' then
  if oldrow is null then
   if (select count(*) from hag_private.gm_vendors where event_id=p_event)>=500 then raise exception 'Vendor limit';end if;
   insert into hag_private.gm_vendors(id,event_id,name,category,contact_name,email,phone,billing_address,state,follow_up,notes)
   values(rid,p_event,btrim(p_data->>'name'),p_data->>'category',coalesce(p_data->>'contact_name',''),coalesce(p_data->>'email',''),coalesce(p_data->>'phone',''),coalesce(p_data->>'billing_address',''),state_value,(p_data->>'follow_up')::date,coalesce(p_data->>'notes',''));
  else
   update hag_private.gm_vendors set name=btrim(p_data->>'name'),category=p_data->>'category',contact_name=coalesce(p_data->>'contact_name',''),email=coalesce(p_data->>'email',''),phone=coalesce(p_data->>'phone',''),billing_address=coalesce(p_data->>'billing_address',''),state=state_value,follow_up=(p_data->>'follow_up')::date,notes=coalesce(p_data->>'notes',''),revision=revision+1 where event_id=p_event and id=rid;
  end if;
 elsif p_action='save-agreement' then
  vid:=(p_data->>'vendor_id')::uuid;bid:=(p_data->>'budget_id')::uuid;kind_value:=p_data->>'kind';valid_from_value:=(p_data->>'valid_from')::date;valid_until_value:=(p_data->>'valid_until')::date;
  if state_value='verified' then
   if p_data->'reviewed' is distinct from 'true'::jsonb then raise exception 'Manual verification required' using errcode='22023';end if;
   verified:=day;
   if kind_value in ('insurance','permit') and (valid_from_value is null or valid_until_value is null or valid_from_value>starts or valid_until_value<ends) then raise exception 'Coverage must span event dates' using errcode='22023';end if;
  end if;
  if oldrow is null then
   if (select count(*) from hag_private.gm_agreements where event_id=p_event)>=1000 then raise exception 'Agreement limit';end if;
   insert into hag_private.gm_agreements(id,event_id,vendor_id,budget_id,title,kind,state,reference,due_on,verified_on,valid_from,valid_until,notes)
   values(rid,p_event,vid,bid,btrim(p_data->>'title'),kind_value,state_value,coalesce(p_data->>'reference',''),(p_data->>'due_on')::date,verified,valid_from_value,valid_until_value,coalesce(p_data->>'notes',''));
  else
   update hag_private.gm_agreements set vendor_id=vid,budget_id=bid,title=btrim(p_data->>'title'),kind=kind_value,state=state_value,reference=coalesce(p_data->>'reference',''),due_on=(p_data->>'due_on')::date,verified_on=verified,valid_from=valid_from_value,valid_until=valid_until_value,notes=coalesce(p_data->>'notes',''),revision=revision+1 where event_id=p_event and id=rid;
  end if;
 else
  vid:=(p_data->>'vendor_id')::uuid;
  if state_value='complete' then completed:=coalesce((oldrow->>'completed_on')::date,day);else completed:=null;end if;
  if oldrow is null then
   if (select count(*) from hag_private.gm_event_tasks where event_id=p_event)>=2000 then raise exception 'Task limit';end if;
   insert into hag_private.gm_event_tasks(id,event_id,vendor_id,title,category,state,priority,owner_label,due_on,completed_on,notes)
   values(rid,p_event,vid,btrim(p_data->>'title'),p_data->>'category',state_value,p_data->>'priority',coalesce(p_data->>'owner_label',''),(p_data->>'due_on')::date,completed,coalesce(p_data->>'notes',''));
  else
   update hag_private.gm_event_tasks set vendor_id=vid,title=btrim(p_data->>'title'),category=p_data->>'category',state=state_value,priority=p_data->>'priority',owner_label=coalesce(p_data->>'owner_label',''),due_on=(p_data->>'due_on')::date,completed_on=completed,notes=coalesce(p_data->>'notes',''),revision=revision+1 where event_id=p_event and id=rid;
  end if;
 end if;
 execute format('select to_jsonb(x) from hag_private.%I x where event_id=$1 and id=$2',relation_name) into newrow using p_event,rid;
 if newrow is null then raise exception 'Record unavailable';end if;
 insert into hag_private.gm_operations_audit(event_id,actor,action,record_id,before_record,after_record) values(p_event,actor,p_action,rid,oldrow,newrow);
 return jsonb_build_object('ok',true);
end$$;
create function public.hag_admin_gm_operations(p_action text,p_event uuid,p_data jsonb default '{}'::jsonb) returns jsonb language sql security invoker set search_path='' as $$select hag_private.gm_operations_admin(p_action,p_event,p_data)$$;
revoke all on function hag_private.gm_operations_admin(text,uuid,jsonb),public.hag_admin_gm_operations(text,uuid,jsonb) from public,anon,authenticated,service_role;
do $$declare r record;begin for r in select rolname from pg_catalog.pg_roles where left(rolname,4)='hag_' loop
 execute format('revoke all on function hag_private.gm_operations_admin(text,uuid,jsonb),public.hag_admin_gm_operations(text,uuid,jsonb) from %I',r.rolname);
 execute format('revoke all on sequence hag_private.gm_operations_audit_id_seq from %I',r.rolname);
end loop;end$$;
grant execute on function hag_private.gm_operations_admin(text,uuid,jsonb),public.hag_admin_gm_operations(text,uuid,jsonb) to authenticated;
commit;

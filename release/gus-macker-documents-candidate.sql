begin;
-- Provision private buckets through the supported Storage API separately.
-- No direct inserts/updates/deletes in Storage's managed metadata.
create table hag_private.gm_document_gate(
 singleton boolean primary key check(singleton),master_id uuid not null references auth.users(id),general_enabled boolean not null default false,tax_enabled boolean not null default false);
do $$begin
 if (select count(*) from hag_private.hag_staff)<>1 then raise exception 'Independently verify the sole legacy administrator before installing document controls';end if;
 insert into hag_private.gm_document_gate(singleton,master_id) select true,user_id from hag_private.hag_staff;
end$$;
create table hag_private.gm_tax_custodians(user_id uuid primary key references auth.users(id) on delete cascade,enabled boolean not null default false);
create table hag_private.gm_documents(
 id uuid primary key,event_id uuid not null references hag_private.gm_events(id),
 category text not null check(category in ('invoice','sponsorship','contract','insurance','permit','receipt','w9','other')),
 title text not null check(length(btrim(title)) between 1 and 150),link_kind text not null check(link_kind in ('event','sponsor','invoice','vendor','agreement')),
 link_id uuid not null,bucket_id text generated always as (case when category='w9' then 'hag-gm-tax-private' else 'hag-gm-documents-private' end) stored,
 object_path text generated always as (event_id::text||'/'||id::text||'.pdf') stored,
 byte_size integer not null check(byte_size between 5 and 5242880),state text not null default 'pending' check(state in ('pending','ready','archived')),
 actor uuid not null,created_at timestamptz not null default clock_timestamp(),upload_until timestamptz not null default clock_timestamp()+interval '5 minutes',
 finalized_at timestamptz,revision bigint not null default 1,unique(bucket_id,object_path),
 check((state='pending')=(finalized_at is null)),check(category<>'w9' or link_kind in ('sponsor','vendor')));
create table hag_private.gm_document_reads(
 document_id uuid not null references hag_private.gm_documents(id),actor uuid not null,session_id uuid not null,expires_at timestamptz not null,
 primary key(document_id,actor,session_id));
create table hag_private.gm_document_audit(
 id bigint generated always as identity primary key,document_id uuid not null references hag_private.gm_documents(id),actor uuid not null,
 action text not null check(action in ('reserve','finalize','download-authorized','archive','restore')),recorded_at timestamptz not null default clock_timestamp(),reason text,old_revision bigint,new_revision bigint,check(action not in ('archive','restore') or (reason is not null and length(btrim(reason)) between 1 and 500 and old_revision is not null and new_revision=old_revision+1)));
do $$declare t text;r record;begin
 foreach t in array array['gm_document_gate','gm_tax_custodians','gm_documents','gm_document_reads','gm_document_audit'] loop
 execute format('alter table hag_private.%I enable row level security',t);
 execute format('alter table hag_private.%I force row level security',t);
 execute format('revoke all on hag_private.%I from public,anon,authenticated,service_role',t);
 for r in select rolname from pg_catalog.pg_roles where left(rolname,4)='hag_' loop execute format('revoke all on hag_private.%I from %I',t,r.rolname);end loop;
 end loop;
end$$;
revoke all on sequence hag_private.gm_document_audit_id_seq from public,anon,authenticated,service_role;
create function hag_private.gm_document_bucket_ready(b text) returns boolean language sql stable security invoker set search_path='' as $$
 select exists(select 1 from storage.buckets where id=b and public is false and file_size_limit=5242880 and allowed_mime_types=array['application/pdf']::text[])
$$;
create function hag_private.gm_document_access(is_tax boolean,actor_id uuid) returns boolean language sql stable security invoker set search_path='' as $$
 select coalesce((select actor_id=master_id and case when is_tax then tax_enabled and exists(select 1 from hag_private.gm_tax_custodians where user_id=actor_id and enabled)
 else general_enabled end from hag_private.gm_document_gate where singleton),false)
 and hag_private.gm_document_bucket_ready(case when is_tax then 'hag-gm-tax-private' else 'hag-gm-documents-private' end)
$$;
-- Helper used by Storage RLS. Exact object path, fresh administrator proof,
-- per-session download authorization. No signing/listing/copy/update/delete.
create function hag_private.gm_document_object_allowed(p_bucket text,p_path text,p_action text) returns boolean
language plpgsql stable security definer set search_path='' as $$
declare proof jsonb;u uuid:=auth.uid();sid text:=auth.jwt()->>'session_id';d hag_private.gm_documents%rowtype;
begin
 if u is null or p_bucket not in ('hag-gm-documents-private','hag-gm-tax-private') or p_action not in ('upload','download') then return false;end if;
 proof:=hag_private.gmail_admin_proof();if proof is null or (proof->>'actor')::uuid is distinct from u or sid is null or sid !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then return false;end if;
 select * into d from hag_private.gm_documents where bucket_id=p_bucket and object_path=p_path;
 if not found or not hag_private.gm_document_access(d.category='w9',u) then return false;end if;
 if p_action='upload' then return d.state='pending' and d.actor=u and d.upload_until>clock_timestamp();end if;
 return d.state in ('ready','archived') and exists(select 1 from hag_private.gm_document_reads where document_id=d.id and actor=u and session_id=sid::uuid and expires_at>clock_timestamp());
end$$;
revoke all on function hag_private.gm_document_object_allowed(text,text,text) from public,anon,authenticated,service_role;
grant execute on function hag_private.gm_document_object_allowed(text,text,text) to authenticated;
-- Restrictive guards preserve access to unrelated buckets and fence future broad policies.
-- Role-neutral public fences never reference the private authorization helper.
-- PostgreSQL checks function privileges even in unreachable CASE branches.
create policy gm_docs_insert_role_guard on storage.objects as restrictive for insert to public with check
 (bucket_id not in ('hag-gm-documents-private','hag-gm-tax-private') or current_user='authenticated');
create policy gm_docs_insert_guard on storage.objects as restrictive for insert to authenticated with check
 (case when bucket_id in ('hag-gm-documents-private','hag-gm-tax-private') then hag_private.gm_document_object_allowed(bucket_id,name,'upload') else true end);
create policy gm_docs_insert on storage.objects for insert to authenticated with check
 (bucket_id in ('hag-gm-documents-private','hag-gm-tax-private') and hag_private.gm_document_object_allowed(bucket_id,name,'upload'));
create policy gm_docs_select_role_guard on storage.objects as restrictive for select to public using
 (bucket_id not in ('hag-gm-documents-private','hag-gm-tax-private') or current_user='authenticated');
create policy gm_docs_select_guard on storage.objects as restrictive for select to authenticated using
 (case when bucket_id in ('hag-gm-documents-private','hag-gm-tax-private') then storage.allow_only_operation('object.get_authenticated') and hag_private.gm_document_object_allowed(bucket_id,name,'download') else true end);
create policy gm_docs_select on storage.objects for select to authenticated using
 (bucket_id in ('hag-gm-documents-private','hag-gm-tax-private') and storage.allow_only_operation('object.get_authenticated') and hag_private.gm_document_object_allowed(bucket_id,name,'download'));
create policy gm_docs_no_update on storage.objects as restrictive for update to public using(bucket_id not in ('hag-gm-documents-private','hag-gm-tax-private')) with check(bucket_id not in ('hag-gm-documents-private','hag-gm-tax-private'));
create policy gm_docs_no_delete on storage.objects as restrictive for delete to public using(bucket_id not in ('hag-gm-documents-private','hag-gm-tax-private'));
create function hag_private.gm_documents_admin(p_action text,p_event uuid,p_data jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path='' set lock_timeout='2s' as $$
declare proof jsonb:=hag_private.gmail_admin_proof();u uuid:=auth.uid();sid text:=auth.jwt()->>'session_id';rid uuid;lid uuid;rev bigint;
 cat text;kind text;b text;size_value integer;actual jsonb;d hag_private.gm_documents%rowtype;general_ok boolean;tax_ok boolean;
begin
 if u is null or proof is null or (proof->>'actor')::uuid is distinct from u or sid is null or sid !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then raise exception 'Fresh administrator verification required' using errcode='42501';end if;
 if p_action is null or p_action not in ('snapshot','reserve','finalize','download','archive','restore') or p_event is null or p_data is null or jsonb_typeof(p_data)<>'object' or octet_length(p_data::text)>5000 then raise exception 'Invalid request' using errcode='22023';end if;
 -- Global document lock makes the conservative slot cap atomic across events.
 perform 1 from hag_private.gm_document_gate where singleton for update;
 perform 1 from hag_private.gm_events where id=p_event;if not found then raise exception 'Event unavailable' using errcode='22023';end if;
 if not exists(select 1 from hag_private.gm_document_gate where singleton and master_id=u) then raise exception 'Master Administrator document access required' using errcode='42501';end if;
 general_ok:=hag_private.gm_document_access(false,u);tax_ok:=hag_private.gm_document_access(true,u);
 if p_action='snapshot' then
  if p_data<>'{}'::jsonb then raise exception 'Unexpected arguments' using errcode='22023';end if;
  return jsonb_build_object('ok',true,'event',p_event,'generalEnabled',general_ok,'taxEnabled',tax_ok,
   'rows',(select coalesce(jsonb_agg(to_jsonb(x)-'actor'-'upload_until' order by x.created_at desc,x.id),'[]') from hag_private.gm_documents x where event_id=p_event and (case when category='w9' then tax_ok else general_ok end)),
   'links',jsonb_build_object('sponsor',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'label',name) order by name),'[]') from hag_private.gm_sponsors where event_id=p_event),
   'invoice',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'label',invoice_no) order by invoice_no),'[]') from hag_private.gm_invoices where event_id=p_event),
   'vendor',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'label',name) order by name),'[]') from hag_private.gm_vendors where event_id=p_event),
   'agreement',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'label',title) order by title),'[]') from hag_private.gm_agreements where event_id=p_event)));
 end if;
 rid:=(p_data->>'id')::uuid;
 if rid is null or p_data->'confirm' is distinct from 'true'::jsonb then raise exception 'Confirmation required' using errcode='22023';end if;
 if p_action='reserve' then
  cat:=p_data->>'category';kind:=p_data->>'link_kind';lid:=(p_data->>'link_id')::uuid;size_value:=(p_data->>'byte_size')::integer;
  if cat is null or cat not in ('invoice','sponsorship','contract','insurance','permit','receipt','w9','other') or (case when cat='w9' then not tax_ok else not general_ok end) then raise exception 'Library unavailable' using errcode='42501';end if;
  if lid is null or not (case kind when 'event' then lid=p_event when 'sponsor' then exists(select 1 from hag_private.gm_sponsors where id=lid and event_id=p_event) when 'invoice' then exists(select 1 from hag_private.gm_invoices where id=lid and event_id=p_event) when 'vendor' then exists(select 1 from hag_private.gm_vendors where id=lid and event_id=p_event) when 'agreement' then exists(select 1 from hag_private.gm_agreements where id=lid and event_id=p_event) else false end) then raise exception 'Invalid linked record' using errcode='22023';end if;
  b:=case when cat='w9' then 'hag-gm-tax-private' else 'hag-gm-documents-private' end;
  -- Every slot reserves its full 5 MiB, including pending/archived objects.
  if (select count(*) from hag_private.gm_documents where bucket_id=b)>=(case when cat='w9' then 20 else 60 end) then raise exception 'Library slot limit reached';end if;
  insert into hag_private.gm_documents(id,event_id,category,title,link_kind,link_id,byte_size,actor) values(rid,p_event,cat,btrim(p_data->>'title'),kind,lid,size_value,u) returning * into d;
 else
  select * into d from hag_private.gm_documents where id=rid and event_id=p_event for update;
  if not found or (case when d.category='w9' then not tax_ok else not general_ok end) then raise exception 'Library unavailable' using errcode='42501';end if;
  rev:=(p_data->>'revision')::bigint;if rev is distinct from d.revision then return jsonb_build_object('ok',false,'reason','changed');end if;
  if p_action='finalize' then
   if d.state<>'pending' or d.actor<>u then raise exception 'Invalid upload record' using errcode='22023';end if;
   select metadata into actual from storage.objects where bucket_id=d.bucket_id and name=d.object_path and archived_at is null and not coalesce(is_delete_marker,false);
   if actual is null or actual->>'mimetype' is distinct from 'application/pdf' or (actual->>'size') !~ '^[0-9]+$' or (actual->>'size')::bigint is distinct from d.byte_size::bigint then raise exception 'Stored file not confirmed' using errcode='22023';end if;
   update hag_private.gm_documents set state='ready',finalized_at=clock_timestamp(),revision=revision+1 where id=rid returning * into d;
  elsif p_action='download' then
   if d.state not in ('ready','archived') then raise exception 'File not ready' using errcode='22023';end if;
   delete from hag_private.gm_document_reads where expires_at<=clock_timestamp();
   insert into hag_private.gm_document_reads(document_id,actor,session_id,expires_at) values(rid,u,sid::uuid,clock_timestamp()+interval '60 seconds') on conflict(document_id,actor,session_id) do update set expires_at=excluded.expires_at;
  else
   if length(btrim(coalesce(p_data->>'reason',''))) not between 1 and 500 then raise exception 'Master Administrator decision reason required' using errcode='22023';end if;
   if (p_action='archive' and d.state<>'ready') or (p_action='restore' and d.state<>'archived') then raise exception 'Invalid state transition' using errcode='22023';end if;
   update hag_private.gm_documents set state=case when p_action='archive' then 'archived' else 'ready' end,revision=revision+1 where id=rid returning * into d;
   delete from hag_private.gm_document_reads where document_id=rid;
  end if;
 end if;
 insert into hag_private.gm_document_audit(document_id,actor,action,reason,old_revision,new_revision) values(rid,u,case when p_action='download' then 'download-authorized' else p_action end,case when p_action in ('archive','restore') then btrim(p_data->>'reason') end,case when p_action in ('archive','restore') then rev end,case when p_action in ('archive','restore') then d.revision end);
 return jsonb_build_object('ok',true,'id',d.id,'bucket',d.bucket_id,'path',d.object_path,'revision',d.revision,'state',d.state);
end$$;
create function public.hag_admin_gm_documents(p_action text,p_event uuid,p_data jsonb default '{}'::jsonb) returns jsonb language sql security invoker set search_path='' as $$select hag_private.gm_documents_admin(p_action,p_event,p_data)$$;
revoke all on function hag_private.gm_document_bucket_ready(text),hag_private.gm_document_access(boolean,uuid),hag_private.gm_documents_admin(text,uuid,jsonb),public.hag_admin_gm_documents(text,uuid,jsonb) from public,anon,authenticated,service_role;
do $$declare r record;begin for r in select rolname from pg_catalog.pg_roles where left(rolname,4)='hag_' loop
 execute format('revoke all on function hag_private.gm_document_bucket_ready(text),hag_private.gm_document_access(boolean,uuid),hag_private.gm_document_object_allowed(text,text,text),hag_private.gm_documents_admin(text,uuid,jsonb),public.hag_admin_gm_documents(text,uuid,jsonb) from %I',r.rolname);
 execute format('revoke all on sequence hag_private.gm_document_audit_id_seq from %I',r.rolname);
end loop;end$$;
grant execute on function hag_private.gm_documents_admin(text,uuid,jsonb),public.hag_admin_gm_documents(text,uuid,jsonb) to authenticated;
commit;

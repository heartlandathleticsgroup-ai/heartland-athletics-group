begin;
set local lock_timeout='3s';
set local statement_timeout='30s';
do $$begin
 perform 1 from hag_private.gm_document_gate where singleton and not general_enabled and not tax_enabled for update;
 if not found then raise exception 'Ordinary libraries must remain closed';end if;
 if exists(select 1 from hag_private.gm_document_acceptance where closed_at is null and expires_at>clock_timestamp()) or exists(select 1 from hag_private.gm_document_continuation where closed_at is null and expires_at>clock_timestamp()) then raise exception 'Business acceptance active';end if;
 if not exists(select 1 from pg_proc where oid='hag_private.gm_document_object_allowed(text,text,text)'::regprocedure and prosrc='
declare proof jsonb;u uuid:=auth.uid();sid text:=auth.jwt()->>''session_id'';d hag_private.gm_documents%rowtype;
begin
 if u is null or p_bucket not in (''hag-gm-documents-private'',''hag-gm-tax-private'') or p_action not in (''upload'',''download'') then return false;end if;
 proof:=hag_private.gmail_admin_proof();if proof is null or (proof->>''actor'')::uuid is distinct from u or sid is null or sid !~ ''^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'' then return false;end if;
 select * into d from hag_private.gm_documents where bucket_id=p_bucket and object_path=p_path;
 if not found then return false;end if;
 if d.id=''20270000-0000-4000-8000-0000000000a1'' then
  if d.event_id<>''20270000-0000-4000-8000-000000000001'' or d.category<>''other'' or p_bucket<>''hag-gm-documents-private'' or not hag_private.gm_document_acceptance_allowed(u,sid::uuid) then return false;end if;
 elsif not hag_private.gm_document_access(d.category=''w9'',u) then return false;end if;
 if p_action=''upload'' and d.id=''20270000-0000-4000-8000-0000000000a1'' and exists(select 1 from hag_private.gm_document_continuation) then return false;end if;
 if p_action=''upload'' then return d.state=''pending'' and d.actor=u and d.upload_until>clock_timestamp();end if;
 return d.state in (''ready'',''archived'') and exists(select 1 from hag_private.gm_document_reads where document_id=d.id and actor=u and session_id=sid::uuid and expires_at>clock_timestamp());
end' and prosecdef and pg_get_userbyid(proowner)=current_user) then raise exception 'Unexpected predecessor';end if;
 if not exists(select 1 from pg_proc where oid='hag_private.gm_documents_admin(text,uuid,jsonb)'::regprocedure and prosrc='
declare proof jsonb:=hag_private.gmail_admin_proof();u uuid:=auth.uid();sid text:=auth.jwt()->>''session_id'';rid uuid;lid uuid;rev bigint;
 cat text;kind text;b text;size_value integer;actual jsonb;d hag_private.gm_documents%rowtype;general_ok boolean;tax_ok boolean;
begin
 if u is null or proof is null or (proof->>''actor'')::uuid is distinct from u or sid is null or sid !~ ''^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'' then raise exception ''Fresh administrator verification required'' using errcode=''42501'';end if;
 if p_action is null or p_action not in (''snapshot'',''reserve'',''finalize'',''download'',''archive'',''restore'') or p_event is null or p_data is null or jsonb_typeof(p_data)<>''object'' or octet_length(p_data::text)>5000 then raise exception ''Invalid request'' using errcode=''22023'';end if;
 -- Global document lock makes the conservative slot cap atomic across events.
 perform 1 from hag_private.gm_document_gate where singleton for update;
 perform 1 from hag_private.gm_events where id=p_event;if not found then raise exception ''Event unavailable'' using errcode=''22023'';end if;
 if not exists(select 1 from hag_private.gm_document_gate where singleton and master_id=u) then raise exception ''Master Administrator document access required'' using errcode=''42501'';end if;
 general_ok:=hag_private.gm_document_access(false,u);tax_ok:=hag_private.gm_document_access(true,u);
 if p_action=''snapshot'' then
  if p_data<>''{}''::jsonb then raise exception ''Unexpected arguments'' using errcode=''22023'';end if;
  return jsonb_build_object(''ok'',true,''event'',p_event,''generalEnabled'',general_ok,''taxEnabled'',tax_ok,
   ''rows'',(select coalesce(jsonb_agg(to_jsonb(x)-''actor''-''upload_until'' order by x.created_at desc,x.id),''[]'') from hag_private.gm_documents x where event_id=p_event and id<>''20270000-0000-4000-8000-0000000000a1'' and (case when category=''w9'' then tax_ok else general_ok end)),
   ''links'',jsonb_build_object(''sponsor'',(select coalesce(jsonb_agg(jsonb_build_object(''id'',id,''label'',name) order by name),''[]'') from hag_private.gm_sponsors where event_id=p_event),
   ''invoice'',(select coalesce(jsonb_agg(jsonb_build_object(''id'',id,''label'',invoice_no) order by invoice_no),''[]'') from hag_private.gm_invoices where event_id=p_event),
   ''vendor'',(select coalesce(jsonb_agg(jsonb_build_object(''id'',id,''label'',name) order by name),''[]'') from hag_private.gm_vendors where event_id=p_event),
   ''agreement'',(select coalesce(jsonb_agg(jsonb_build_object(''id'',id,''label'',title) order by title),''[]'') from hag_private.gm_agreements where event_id=p_event)));
 end if;
 rid:=(p_data->>''id'')::uuid;
 if rid is null or p_data->''confirm'' is distinct from ''true''::jsonb then raise exception ''Confirmation required'' using errcode=''22023'';end if;
 -- The retained-file continuation never reserves or finalizes an upload.
 if rid=''20270000-0000-4000-8000-0000000000a1'' and p_action in (''reserve'',''finalize'') and exists(select 1 from hag_private.gm_document_continuation) then raise exception ''Continuation cannot upload'' using errcode=''42501'';end if;
 if p_action=''reserve'' then
  cat:=p_data->>''category'';kind:=p_data->>''link_kind'';lid:=(p_data->>''link_id'')::uuid;size_value:=(p_data->>''byte_size'')::integer;
  if rid=''20270000-0000-4000-8000-0000000000a1'' then
   if not hag_private.gm_document_acceptance_allowed(u,sid::uuid) or p_event<>''20270000-0000-4000-8000-000000000001'' or cat is distinct from ''other'' or kind is distinct from ''event'' or lid is distinct from p_event or p_data->>''title'' is distinct from ''SYNTHETIC — storage acceptance'' or size_value is distinct from 622 then raise exception ''Synthetic acceptance only'' using errcode=''42501'';end if;
  elsif cat is null or cat not in (''invoice'',''sponsorship'',''contract'',''insurance'',''permit'',''receipt'',''w9'',''other'') or (case when cat=''w9'' then not tax_ok else not general_ok end) then raise exception ''Library unavailable'' using errcode=''42501'';end if;
  if lid is null or not (case kind when ''event'' then lid=p_event when ''sponsor'' then exists(select 1 from hag_private.gm_sponsors where id=lid and event_id=p_event) when ''invoice'' then exists(select 1 from hag_private.gm_invoices where id=lid and event_id=p_event) when ''vendor'' then exists(select 1 from hag_private.gm_vendors where id=lid and event_id=p_event) when ''agreement'' then exists(select 1 from hag_private.gm_agreements where id=lid and event_id=p_event) else false end) then raise exception ''Invalid linked record'' using errcode=''22023'';end if;
  b:=case when cat=''w9'' then ''hag-gm-tax-private'' else ''hag-gm-documents-private'' end;
  -- Every slot reserves its full 5 MiB, including pending/archived objects.
  if (select count(*) from hag_private.gm_documents where bucket_id=b)>=(case when cat=''w9'' then 20 else 60 end) then raise exception ''Library slot limit reached'';end if;
  insert into hag_private.gm_documents(id,event_id,category,title,link_kind,link_id,byte_size,actor) values(rid,p_event,cat,btrim(p_data->>''title''),kind,lid,size_value,u) returning * into d;
 else
  select * into d from hag_private.gm_documents where id=rid and event_id=p_event for update;
  if not found then raise exception ''Library unavailable'' using errcode=''42501'';end if;
  if rid=''20270000-0000-4000-8000-0000000000a1'' then
   if p_event<>''20270000-0000-4000-8000-000000000001'' or d.category<>''other'' or not hag_private.gm_document_acceptance_allowed(u,sid::uuid) then raise exception ''Synthetic acceptance closed'' using errcode=''42501'';end if;
  elsif (case when d.category=''w9'' then not tax_ok else not general_ok end) then raise exception ''Library unavailable'' using errcode=''42501'';end if;
  rev:=(p_data->>''revision'')::bigint;if rev is distinct from d.revision then return jsonb_build_object(''ok'',false,''reason'',''changed'');end if;
  if p_action=''finalize'' then
   if d.state<>''pending'' or d.actor<>u then raise exception ''Invalid upload record'' using errcode=''22023'';end if;
   select metadata into actual from storage.objects where bucket_id=d.bucket_id and name=d.object_path and archived_at is null and not coalesce(is_delete_marker,false);
   if actual is null or actual->>''mimetype'' is distinct from ''application/pdf'' or (actual->>''size'') !~ ''^[0-9]+$'' or (actual->>''size'')::bigint is distinct from d.byte_size::bigint then raise exception ''Stored file not confirmed'' using errcode=''22023'';end if;
   update hag_private.gm_documents set state=''ready'',finalized_at=clock_timestamp(),revision=revision+1 where id=rid returning * into d;
  elsif p_action=''download'' then
   if d.state not in (''ready'',''archived'') then raise exception ''File not ready'' using errcode=''22023'';end if;
   delete from hag_private.gm_document_reads where expires_at<=clock_timestamp();
   insert into hag_private.gm_document_reads(document_id,actor,session_id,expires_at) values(rid,u,sid::uuid,clock_timestamp()+interval ''60 seconds'') on conflict(document_id,actor,session_id) do update set expires_at=excluded.expires_at;
  else
   if length(btrim(coalesce(p_data->>''reason'',''''))) not between 1 and 500 then raise exception ''Master Administrator decision reason required'' using errcode=''22023'';end if;
   if (p_action=''archive'' and d.state<>''ready'') or (p_action=''restore'' and d.state<>''archived'') then raise exception ''Invalid state transition'' using errcode=''22023'';end if;
   update hag_private.gm_documents set state=case when p_action=''archive'' then ''archived'' else ''ready'' end,revision=revision+1 where id=rid returning * into d;
   delete from hag_private.gm_document_reads where document_id=rid;
  end if;
 end if;
 insert into hag_private.gm_document_audit(document_id,actor,action,reason,old_revision,new_revision) values(rid,u,case when p_action=''download'' then ''download-authorized'' else p_action end,case when p_action in (''archive'',''restore'') then btrim(p_data->>''reason'') end,case when p_action in (''archive'',''restore'') then rev end,case when p_action in (''archive'',''restore'') then d.revision end);
 return jsonb_build_object(''ok'',true,''id'',d.id,''bucket'',d.bucket_id,''path'',d.object_path,''revision'',d.revision,''state'',d.state);
end' and prosecdef and pg_get_userbyid(proowner)=current_user) then raise exception 'Unexpected predecessor';end if;
end$$;
-- Fixed link exists only in this private test registry, never in operational vendors/sponsors.
create table hag_private.gm_tax_test_link(id uuid primary key check(id='20270000-0000-4000-8000-0000000000b2'),event_id uuid not null references hag_private.gm_events(id) check(event_id='20270000-0000-4000-8000-000000000001'));
create table hag_private.gm_tax_test_lease(singleton boolean primary key default true check(singleton),actor uuid not null references auth.users(id),session_id uuid not null,started_at timestamptz not null default clock_timestamp(),expires_at timestamptz not null,revoked_at timestamptz,closed_at timestamptz,check(expires_at>started_at and expires_at<=started_at+interval '10 minutes'));
do $$declare t text;r record;begin foreach t in array array['gm_tax_test_link','gm_tax_test_lease'] loop
 execute format('alter table hag_private.%I enable row level security',t);execute format('alter table hag_private.%I force row level security',t);
 execute format('revoke all on hag_private.%I from public,anon,authenticated,service_role',t);
 for r in select rolname from pg_roles where left(rolname,4)='hag_' loop execute format('revoke all on hag_private.%I from %I',t,r.rolname);end loop;
end loop;end$$;
create function hag_private.gm_tax_test_allowed(u uuid,s uuid) returns boolean language sql stable security invoker set search_path='' as $$
 select exists(select 1 from hag_private.gm_tax_test_lease l join hag_private.gm_document_gate g on g.singleton where l.singleton and l.actor=u and l.session_id=s and l.revoked_at is null and l.closed_at is null and l.expires_at>clock_timestamp() and g.master_id=u and not g.general_enabled and not g.tax_enabled)
 and hag_private.gm_document_bucket_ready('hag-gm-tax-private')
 and exists(select 1 from hag_private.gm_tax_test_link where id='20270000-0000-4000-8000-0000000000b2' and event_id='20270000-0000-4000-8000-000000000001')
$$;
create or replace function hag_private.gm_document_object_allowed(p_bucket text,p_path text,p_action text) returns boolean
language plpgsql stable security definer set search_path='' as $$
declare proof jsonb;u uuid:=auth.uid();sid text:=auth.jwt()->>'session_id';d hag_private.gm_documents%rowtype;
begin
 if u is null or p_bucket not in ('hag-gm-documents-private','hag-gm-tax-private') or p_action not in ('upload','download') then return false;end if;
 proof:=hag_private.gmail_admin_proof();if proof is null or (proof->>'actor')::uuid is distinct from u or sid is null or sid !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then return false;end if;
 select * into d from hag_private.gm_documents where bucket_id=p_bucket and object_path=p_path;
 if not found then return false;end if;
 if d.id='20270000-0000-4000-8000-0000000000a1' then
  if d.event_id<>'20270000-0000-4000-8000-000000000001' or d.category<>'other' or p_bucket<>'hag-gm-documents-private' or not hag_private.gm_document_acceptance_allowed(u,sid::uuid) then return false;end if;
 elsif d.id='20270000-0000-4000-8000-0000000000b1' then
  if d.event_id<>'20270000-0000-4000-8000-000000000001' or d.category<>'w9' or d.link_kind<>'vendor' or d.link_id<>'20270000-0000-4000-8000-0000000000b2' or p_bucket<>'hag-gm-tax-private' or not hag_private.gm_tax_test_allowed(u,sid::uuid) then return false;end if;
 elsif not hag_private.gm_document_access(d.category='w9',u) then return false;end if;
 if p_action='upload' and d.id='20270000-0000-4000-8000-0000000000a1' and exists(select 1 from hag_private.gm_document_continuation) then return false;end if;
 if p_action='upload' then return d.state='pending' and d.actor=u and d.upload_until>clock_timestamp();end if;
 return d.state in ('ready','archived') and exists(select 1 from hag_private.gm_document_reads where document_id=d.id and actor=u and session_id=sid::uuid and expires_at>clock_timestamp());
end$$;
create or replace function hag_private.gm_documents_admin(p_action text,p_event uuid,p_data jsonb default '{}'::jsonb) returns jsonb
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
   'rows',(select coalesce(jsonb_agg(to_jsonb(x)-'actor'-'upload_until' order by x.created_at desc,x.id),'[]') from hag_private.gm_documents x where event_id=p_event and id not in ('20270000-0000-4000-8000-0000000000a1','20270000-0000-4000-8000-0000000000b1') and (case when category='w9' then tax_ok else general_ok end)),
   'links',jsonb_build_object('sponsor',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'label',name) order by name),'[]') from hag_private.gm_sponsors where event_id=p_event),
   'invoice',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'label',invoice_no) order by invoice_no),'[]') from hag_private.gm_invoices where event_id=p_event),
   'vendor',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'label',name) order by name),'[]') from hag_private.gm_vendors where event_id=p_event),
   'agreement',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'label',title) order by title),'[]') from hag_private.gm_agreements where event_id=p_event)));
 end if;
 rid:=(p_data->>'id')::uuid;
 if rid is null or p_data->'confirm' is distinct from 'true'::jsonb then raise exception 'Confirmation required' using errcode='22023';end if;
 -- The retained-file continuation never reserves or finalizes an upload.
 if rid='20270000-0000-4000-8000-0000000000a1' and p_action in ('reserve','finalize') and exists(select 1 from hag_private.gm_document_continuation) then raise exception 'Continuation cannot upload' using errcode='42501';end if;
 if p_action='reserve' then
  cat:=p_data->>'category';kind:=p_data->>'link_kind';lid:=(p_data->>'link_id')::uuid;size_value:=(p_data->>'byte_size')::integer;
  if rid='20270000-0000-4000-8000-0000000000a1' then
   if not hag_private.gm_document_acceptance_allowed(u,sid::uuid) or p_event<>'20270000-0000-4000-8000-000000000001' or cat is distinct from 'other' or kind is distinct from 'event' or lid is distinct from p_event or p_data->>'title' is distinct from 'SYNTHETIC — storage acceptance' or size_value is distinct from 622 then raise exception 'Synthetic acceptance only' using errcode='42501';end if;
  elsif rid='20270000-0000-4000-8000-0000000000b1' then
   if not hag_private.gm_tax_test_allowed(u,sid::uuid) or p_event is distinct from '20270000-0000-4000-8000-000000000001'::uuid or cat is distinct from 'w9' or kind is distinct from 'vendor' or lid is distinct from '20270000-0000-4000-8000-0000000000b2'::uuid or p_data->>'title' is distinct from 'SYNTHETIC TAX ACCEPTANCE — NO TAX DATA' or size_value is distinct from 627 then raise exception 'Synthetic tax test only' using errcode='42501';end if;
  elsif cat is null or cat not in ('invoice','sponsorship','contract','insurance','permit','receipt','w9','other') or (case when cat='w9' then not tax_ok else not general_ok end) then raise exception 'Library unavailable' using errcode='42501';end if;
  if lid is null or not (case when rid='20270000-0000-4000-8000-0000000000b1' then exists(select 1 from hag_private.gm_tax_test_link where id=lid and event_id=p_event) else (case kind when 'event' then lid=p_event when 'sponsor' then exists(select 1 from hag_private.gm_sponsors where id=lid and event_id=p_event) when 'invoice' then exists(select 1 from hag_private.gm_invoices where id=lid and event_id=p_event) when 'vendor' then exists(select 1 from hag_private.gm_vendors where id=lid and event_id=p_event) when 'agreement' then exists(select 1 from hag_private.gm_agreements where id=lid and event_id=p_event) else false end) end) then raise exception 'Invalid linked record' using errcode='22023';end if;
  b:=case when cat='w9' then 'hag-gm-tax-private' else 'hag-gm-documents-private' end;
  -- Every slot reserves its full 5 MiB, including pending/archived objects.
  if (select count(*) from hag_private.gm_documents where bucket_id=b)>=(case when cat='w9' then 20 else 60 end) then raise exception 'Library slot limit reached';end if;
  insert into hag_private.gm_documents(id,event_id,category,title,link_kind,link_id,byte_size,actor) values(rid,p_event,cat,btrim(p_data->>'title'),kind,lid,size_value,u) returning * into d;
 else
  select * into d from hag_private.gm_documents where id=rid and event_id=p_event for update;
  if not found then raise exception 'Library unavailable' using errcode='42501';end if;
  if rid='20270000-0000-4000-8000-0000000000a1' then
   if p_event<>'20270000-0000-4000-8000-000000000001' or d.category<>'other' or not hag_private.gm_document_acceptance_allowed(u,sid::uuid) then raise exception 'Synthetic acceptance closed' using errcode='42501';end if;
  elsif rid='20270000-0000-4000-8000-0000000000b1' then
   if d.event_id<>'20270000-0000-4000-8000-000000000001' or d.category<>'w9' or d.link_id<>'20270000-0000-4000-8000-0000000000b2' or not hag_private.gm_tax_test_allowed(u,sid::uuid) then raise exception 'Synthetic tax test closed' using errcode='42501';end if;
  elsif (case when d.category='w9' then not tax_ok else not general_ok end) then raise exception 'Library unavailable' using errcode='42501';end if;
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
create function hag_private.gm_tax_test_control(p_action text,p_data jsonb) returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid:=auth.uid();proof jsonb:=hag_private.gmail_admin_proof();s uuid;d hag_private.gm_documents%rowtype;r jsonb;
begin
 if u is null or proof is null or (proof->>'actor')::uuid is distinct from u or coalesce(auth.jwt()->>'session_id','') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then raise exception 'Owner proof required' using errcode='42501';end if;
 s:=(auth.jwt()->>'session_id')::uuid;
 perform 1 from hag_private.gm_document_gate where singleton and master_id=u and not general_enabled and not tax_enabled for update;
 if not found then raise exception 'Ordinary libraries must stay closed' using errcode='42501';end if;
 if p_action='readiness' and p_data='{}' then
  return jsonb_build_object('ok',true,'librariesClosed',true,'businessBucketReady',hag_private.gm_document_bucket_ready('hag-gm-documents-private'),'taxBucketReady',hag_private.gm_document_bucket_ready('hag-gm-tax-private'),'businessDocuments',(select count(*) from hag_private.gm_documents where category<>'w9' and id<>'20270000-0000-4000-8000-0000000000a1'),'taxDocuments',(select count(*) from hag_private.gm_documents where category='w9' and id<>'20270000-0000-4000-8000-0000000000b1'),'pendingDocuments',(select count(*) from hag_private.gm_documents where state='pending'),'taxTestStarted',exists(select 1 from hag_private.gm_tax_test_lease),'taxTestClosed',exists(select 1 from hag_private.gm_tax_test_lease where closed_at is not null),'acceptedBusinessEvidence',exists(select 1 from hag_private.gm_document_continuation where closed_at is not null) and exists(select 1 from hag_private.gm_documents where id='20270000-0000-4000-8000-0000000000a1' and revision=4 and state='ready'));
 elsif p_action='begin' and p_data='{"confirm":true}' then
  if exists(select 1 from hag_private.gm_tax_test_lease) or exists(select 1 from hag_private.gm_tax_test_link) or exists(select 1 from hag_private.gm_documents where id='20270000-0000-4000-8000-0000000000b1') or exists(select 1 from storage.objects where bucket_id='hag-gm-tax-private' and name='20270000-0000-4000-8000-000000000001/20270000-0000-4000-8000-0000000000b1.pdf') or exists(select 1 from hag_private.gm_tax_custodians where enabled) or exists(select 1 from hag_private.gm_document_acceptance where closed_at is null and expires_at>clock_timestamp()) or exists(select 1 from hag_private.gm_document_continuation where closed_at is null and expires_at>clock_timestamp()) or not hag_private.gm_document_bucket_ready('hag-gm-tax-private') then raise exception 'Tax test unavailable' using errcode='55000';end if;
  -- Prove exact fixed reservation denied before test-only custody is granted.
  begin perform hag_private.gm_documents_admin('reserve','20270000-0000-4000-8000-000000000001',jsonb_build_object('id','20270000-0000-4000-8000-0000000000b1','category','w9','title','SYNTHETIC TAX ACCEPTANCE — NO TAX DATA','link_kind','vendor','link_id','20270000-0000-4000-8000-0000000000b2','byte_size',627,'confirm',true));raise exception 'Missing custody accepted' using errcode='55000';exception when insufficient_privilege then null;end;
  insert into hag_private.gm_tax_test_link values('20270000-0000-4000-8000-0000000000b2','20270000-0000-4000-8000-000000000001');
  insert into hag_private.gm_tax_test_lease(actor,session_id,expires_at) values(u,s,clock_timestamp()+interval '9 minutes');
  r:=hag_private.gm_documents_admin('reserve','20270000-0000-4000-8000-000000000001',jsonb_build_object('id','20270000-0000-4000-8000-0000000000b1','category','w9','title','SYNTHETIC TAX ACCEPTANCE — NO TAX DATA','link_kind','vendor','link_id','20270000-0000-4000-8000-0000000000b2','byte_size',627,'confirm',true));
  return r||'{"missingCustodyDenied":true}'::jsonb;
 elsif p_action='revoke' and p_data='{"confirm":true}' then
  if not hag_private.gm_tax_test_allowed(u,s) then raise exception 'Test custody unavailable' using errcode='42501';end if;
  select * into d from hag_private.gm_documents where id='20270000-0000-4000-8000-0000000000b1' and revision=4 and state='ready';
  if not found then raise exception 'Test not restored' using errcode='55000';end if;
  if not hag_private.gm_document_object_allowed(d.bucket_id,d.object_path,'download') then raise exception 'Live pre-revocation read permit required' using errcode='55000';end if;
  update hag_private.gm_tax_test_lease set revoked_at=clock_timestamp() where singleton and revoked_at is null;
  -- Do not remove the permit before checking revocation: the custody condition itself must deny.
  if hag_private.gm_document_object_allowed(d.bucket_id,d.object_path,'download') then raise exception 'Revocation failed' using errcode='55000';end if;
  begin perform hag_private.gm_documents_admin('download','20270000-0000-4000-8000-000000000001',jsonb_build_object('id','20270000-0000-4000-8000-0000000000b1','revision',4,'confirm',true));raise exception 'Revocation failed' using errcode='55000';exception when insufficient_privilege then null;end;
  return '{"ok":true,"revoked":true,"denied":true}'::jsonb;
 elsif p_action='close' and p_data='{"confirm":true}' then
  update hag_private.gm_tax_test_lease set closed_at=clock_timestamp() where singleton and closed_at is null;
  if not exists(select 1 from hag_private.gm_tax_test_lease where closed_at is not null) then raise exception 'No tax test' using errcode='55000';end if;
  delete from hag_private.gm_document_reads where document_id='20270000-0000-4000-8000-0000000000b1';
  return '{"ok":true,"closed":true}'::jsonb;
 end if;
 raise exception 'Unsupported tax test action' using errcode='22023';
end$$;
create function public.hag_admin_gm_tax_test(p_action text,p_data jsonb) returns jsonb language sql security invoker set search_path='' as $$select hag_private.gm_tax_test_control(p_action,p_data)$$;
revoke all on function hag_private.gm_tax_test_allowed(uuid,uuid),hag_private.gm_tax_test_control(text,jsonb),public.hag_admin_gm_tax_test(text,jsonb) from public,anon,authenticated,service_role;
do $$declare r record;begin for r in select rolname from pg_roles where left(rolname,4)='hag_' loop execute format('revoke all on function hag_private.gm_tax_test_allowed(uuid,uuid),hag_private.gm_tax_test_control(text,jsonb),public.hag_admin_gm_tax_test(text,jsonb) from %I',r.rolname);end loop;end$$;
grant execute on function hag_private.gm_tax_test_control(text,jsonb),public.hag_admin_gm_tax_test(text,jsonb) to authenticated;
commit;

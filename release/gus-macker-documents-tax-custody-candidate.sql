begin;
-- Dormant candidate. Assignment has an independent database release lock.
create table hag_private.gm_tax_custody_control(singleton boolean primary key check(singleton),assignment_enabled boolean not null default false,revision bigint not null default 1 check(revision>0));
insert into hag_private.gm_tax_custody_control(singleton) values(true);
create table hag_private.gm_tax_custody_audit(id bigint generated always as identity primary key,actor uuid not null,session_id uuid not null,action text not null check(action in ('assign','revoke')),reason text not null check(length(btrim(reason)) between 1 and 500),old_revision bigint not null,new_revision bigint not null check(new_revision=old_revision+1),recorded_at timestamptz not null default clock_timestamp());
do $$declare t text;r record;begin foreach t in array array['gm_tax_custody_control','gm_tax_custody_audit'] loop
 execute format('alter table hag_private.%I enable row level security',t);
 execute format('alter table hag_private.%I force row level security',t);
 execute format('revoke all on hag_private.%I from public,anon,authenticated,service_role',t);
 for r in select rolname from pg_roles where left(rolname,4)='hag_' loop execute format('revoke all on hag_private.%I from %I',t,r.rolname);end loop;
end loop;end$$;
revoke all on sequence hag_private.gm_tax_custody_audit_id_seq from public,anon,authenticated,service_role;
create function hag_private.gm_tax_custody_control_rpc(p_action text,p_data jsonb) returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid:=auth.uid();p jsonb:=hag_private.gmail_admin_proof();sid text:=auth.jwt()->>'session_id';c hag_private.gm_tax_custody_control%rowtype;g hag_private.gm_document_gate%rowtype;active boolean;reason text;
begin
 if u is null or p is null or (p->>'actor')::uuid is distinct from u or coalesce(sid,'') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then raise exception 'Fresh owner proof required' using errcode='42501';end if;
 select * into g from hag_private.gm_document_gate where singleton for update;
 if not found or g.master_id is distinct from u then raise exception 'Pinned owner required' using errcode='42501';end if;
 select * into c from hag_private.gm_tax_custody_control where singleton for update;
 if not found then raise exception 'Custody control unavailable' using errcode='55000';end if;
 active:=exists(select 1 from hag_private.gm_tax_custodians where user_id=u and enabled);
 if p_action='status' and p_data='{}' then return jsonb_build_object('ok',true,'assigned',active,'assignmentEnabled',c.assignment_enabled,'taxLibraryEnabled',g.tax_enabled,'revision',c.revision);end if;
 if p_action is null or p_action not in ('assign','revoke') or p_data is null or jsonb_typeof(p_data)<>'object' or octet_length(p_data::text)>3000 or p_data- array['confirm','revision','reason']<>'{}'::jsonb or p_data->'confirm' is distinct from 'true'::jsonb or p_data->>'revision' is distinct from c.revision::text or jsonb_typeof(p_data->'reason') is distinct from 'string' then raise exception 'Explicit current-revision decision required' using errcode='22023';end if;
 reason:=btrim(p_data->>'reason');if length(reason) not between 1 and 500 then raise exception 'Reason required' using errcode='22023';end if;
 if p_action='assign' then
  if not c.assignment_enabled or g.tax_enabled or active or exists(select 1 from hag_private.gm_tax_custodians where enabled) or exists(select 1 from hag_private.gm_tax_test_lease where closed_at is null and expires_at>clock_timestamp()) then raise exception 'Assignment unavailable' using errcode='42501';end if;
  insert into hag_private.gm_tax_custodians(user_id,enabled) values(u,true) on conflict(user_id) do update set enabled=true;
 else
  if not active then raise exception 'No active custody to revoke' using errcode='55000';end if;
  update hag_private.gm_tax_custodians set enabled=false where user_id=u and enabled;
  -- Remove ordinary tax read authorizations; do not modify synthetic acceptance evidence.
  delete from hag_private.gm_document_reads r using hag_private.gm_documents d where r.document_id=d.id and d.category='w9' and d.id<>'20270000-0000-4000-8000-0000000000b1';
 end if;
 update hag_private.gm_tax_custody_control set revision=revision+1 where singleton;
 insert into hag_private.gm_tax_custody_audit(actor,session_id,action,reason,old_revision,new_revision) values(u,sid::uuid,p_action,reason,c.revision,c.revision+1);
 -- Neither assignment nor revocation opens or changes the library release gate.
 return jsonb_build_object('ok',true,'assigned',p_action='assign','assignmentEnabled',c.assignment_enabled,'taxLibraryEnabled',g.tax_enabled,'revision',c.revision+1);
end$$;
create function public.hag_admin_gm_tax_custody(p_action text,p_data jsonb) returns jsonb language sql security invoker set search_path='' as $$select hag_private.gm_tax_custody_control_rpc(p_action,p_data)$$;
revoke all on function hag_private.gm_tax_custody_control_rpc(text,jsonb),public.hag_admin_gm_tax_custody(text,jsonb) from public,anon,authenticated,service_role;
do $$declare r record;begin for r in select rolname from pg_roles where left(rolname,4)='hag_' loop
 execute format('revoke all on function hag_private.gm_tax_custody_control_rpc(text,jsonb),public.hag_admin_gm_tax_custody(text,jsonb) from %I',r.rolname);
 execute format('revoke all on sequence hag_private.gm_tax_custody_audit_id_seq from %I',r.rolname);
end loop;end$$;
grant execute on function hag_private.gm_tax_custody_control_rpc(text,jsonb),public.hag_admin_gm_tax_custody(text,jsonb) to authenticated;
commit;

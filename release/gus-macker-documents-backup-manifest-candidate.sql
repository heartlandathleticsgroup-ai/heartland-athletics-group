begin;
-- Candidate only: no existing gate, policy, table or function is changed.
create function hag_private.gm_backup_manifest(p_library text,p_confirm boolean) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare u uuid:=auth.uid();proof jsonb:=hag_private.gmail_admin_proof();sid text:=auth.jwt()->>'session_id';b text;result jsonb;
begin
 if u is null or proof is null or (proof->>'actor')::uuid is distinct from u or coalesce(sid,'') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then raise exception 'Owner proof required' using errcode='42501';end if;
 if p_library is null or p_library not in ('business','tax') or p_confirm is distinct from true then raise exception 'Explicit library and confirmation required' using errcode='22023';end if;
 -- No backup bypass: persistent custody and ordinary release must already authorize this library.
 if not hag_private.gm_document_access(p_library='tax',u) then raise exception 'Library unavailable' using errcode='42501';end if;
 b:=case when p_library='tax' then 'hag-gm-tax-private' else 'hag-gm-documents-private' end;
 if exists(select 1 from hag_private.gm_documents d where d.bucket_id=b and d.id not in ('20270000-0000-4000-8000-0000000000a1','20270000-0000-4000-8000-0000000000b1') and (d.state not in ('ready','archived') or not exists(select 1 from storage.objects o where o.bucket_id=d.bucket_id and o.name=d.object_path and o.archived_at is null and not coalesce(o.is_delete_marker,false) and o.metadata->>'size'=d.byte_size::text and o.metadata->>'mimetype'='application/pdf'))) then raise exception 'Incomplete document inventory' using errcode='55000';end if;
 if exists(select 1 from storage.objects o where o.bucket_id=b and not exists(select 1 from hag_private.gm_documents d where d.bucket_id=o.bucket_id and d.object_path=o.name)) then raise exception 'Unmatched storage inventory' using errcode='55000';end if;
 if (select count(*) from hag_private.gm_document_audit a join hag_private.gm_documents d on d.id=a.document_id where d.bucket_id=b and d.id not in ('20270000-0000-4000-8000-0000000000a1','20270000-0000-4000-8000-0000000000b1'))>20000 then raise exception 'Backup audit exceeds reviewed bounds' using errcode='55000';end if;
 select jsonb_build_object('version',1,'library',p_library,'capturedAt',statement_timestamp(),
 'documents',coalesce((select jsonb_agg(to_jsonb(d) order by d.id) from hag_private.gm_documents d where d.bucket_id=b and d.id not in ('20270000-0000-4000-8000-0000000000a1','20270000-0000-4000-8000-0000000000b1')),'[]'),
 'audit',coalesce((select jsonb_agg(to_jsonb(a) order by a.id) from hag_private.gm_document_audit a join hag_private.gm_documents d on d.id=a.document_id where d.bucket_id=b and d.id not in ('20270000-0000-4000-8000-0000000000a1','20270000-0000-4000-8000-0000000000b1')),'[]')) into result;
 if octet_length(result::text)>4194304 then raise exception 'Backup manifest exceeds reviewed bounds' using errcode='55000';end if;
 return result;
end$$;
create function public.hag_admin_gm_backup_manifest(p_library text,p_confirm boolean) returns jsonb
language sql stable security invoker set search_path='' as $$select hag_private.gm_backup_manifest(p_library,p_confirm)$$;
revoke all on function hag_private.gm_backup_manifest(text,boolean),public.hag_admin_gm_backup_manifest(text,boolean) from public,anon,authenticated,service_role;
do $$declare r record;begin for r in select rolname from pg_roles where left(rolname,4)='hag_' loop execute format('revoke all on function hag_private.gm_backup_manifest(text,boolean),public.hag_admin_gm_backup_manifest(text,boolean) from %I',r.rolname);end loop;end$$;
grant execute on function hag_private.gm_backup_manifest(text,boolean),public.hag_admin_gm_backup_manifest(text,boolean) to authenticated;
commit;

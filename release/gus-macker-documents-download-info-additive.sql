begin;
set local lock_timeout='3s';
-- Supabase hosted download can perform authenticated object-info before delivery.
-- Both SELECT policies must preserve the exact document/session read permit.
do $$begin
 if exists(select 1 from hag_private.gm_document_gate where general_enabled or tax_enabled) or exists(select 1 from hag_private.gm_document_acceptance where closed_at is null and expires_at>clock_timestamp()) then raise exception 'Acceptance and library gates must be closed';end if;
 if (select count(*) from pg_policy where polrelid='storage.objects'::regclass and polname in ('gm_docs_select','gm_docs_select_guard') and polcmd='r' and polroles=array['authenticated'::regrole::oid] and pg_get_expr(polqual,polrelid) like '%storage.allow_only_operation(''object.get_authenticated''::text)%' and pg_get_expr(polqual,polrelid) not like '%object.get_authenticated_info%' and pg_get_expr(polqual,polrelid) like '%hag_private.gm_document_object_allowed(bucket_id, name, ''download''::text)%' and ((polname='gm_docs_select' and polpermissive) or (polname='gm_docs_select_guard' and not polpermissive)))<>2 then raise exception 'Unexpected existing document SELECT policies';end if;
end$$;
alter policy gm_docs_select_guard on storage.objects using
 (case when bucket_id in ('hag-gm-documents-private','hag-gm-tax-private') then (storage.allow_only_operation('object.get_authenticated') or storage.allow_only_operation('object.get_authenticated_info')) and hag_private.gm_document_object_allowed(bucket_id,name,'download') else true end);
alter policy gm_docs_select on storage.objects using
 (bucket_id in ('hag-gm-documents-private','hag-gm-tax-private') and (storage.allow_only_operation('object.get_authenticated') or storage.allow_only_operation('object.get_authenticated_info')) and hag_private.gm_document_object_allowed(bucket_id,name,'download'));
commit;

begin;
do $qa$
declare u uuid:='00000000-0000-4000-8000-000000000302';sid uuid:=gen_random_uuid();e uuid:='20270000-0000-4000-8000-000000000001';d uuid:='20270000-0000-4000-8000-0000000000a1';p text:='20270000-0000-4000-8000-000000000001/20270000-0000-4000-8000-0000000000a1.pdf';r jsonb;
begin
 execute 'set local role authenticated';perform set_config('hag.test.uid',u::text,true);perform set_config('hag.test.sid',sid::text,true);
 begin perform public.hag_admin_gm_document_acceptance('begin','{"confirm":true}');raise exception 'Missing proof accepted';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.proof','yes',true);perform set_config('hag.test.uid','00000000-0000-4000-8000-000000000301',true);
 begin perform public.hag_admin_gm_document_acceptance('begin','{"confirm":true}');raise exception 'Nonmaster accepted';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.uid',u::text,true);
 if public.hag_admin_gm_document_acceptance('tax-denial','{"confirm":true}') is distinct from '{"ok":true,"denied":true}'::jsonb then raise exception 'Tax denial';end if;
 r:=public.hag_admin_gm_document_acceptance('begin','{"confirm":true}');if r->>'id'<>d::text or r->>'path'<>p then raise exception 'Invalid reservation';end if;
 begin perform public.hag_admin_gm_document_acceptance('begin','{"confirm":true}');raise exception 'Repeated acceptance';exception when object_not_in_prerequisite_state then null;end;
 begin perform public.hag_admin_gm_documents('reserve',e,jsonb_build_object('id',gen_random_uuid(),'category','other','title','Arbitrary','link_kind','event','link_id',e,'byte_size',622,'confirm',true));raise exception 'Ordinary library opened';exception when insufficient_privilege then null;end;
 begin perform public.hag_admin_gm_documents('reserve',e,jsonb_build_object('id',gen_random_uuid(),'category','w9','title','Tax','link_kind','event','link_id',e,'byte_size',622,'confirm',true));raise exception 'Tax library opened';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.sid',gen_random_uuid()::text,true);
 begin insert into storage.objects(bucket_id,name,metadata) values('hag-gm-documents-private',p,'{}');raise exception 'Cross session upload';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.sid',sid::text,true);
 insert into storage.objects(bucket_id,name,metadata) values('hag-gm-documents-private',p,jsonb_build_object('size',622,'mimetype','application/pdf'));
 r:=public.hag_admin_gm_documents('finalize',e,jsonb_build_object('id',d,'revision',1,'confirm',true));if r->>'state'<>'ready' then raise exception 'Finalize';end if;
 r:=public.hag_admin_gm_documents('download',e,jsonb_build_object('id',d,'revision',2,'confirm',true));
 perform set_config('hag.test.storage_operation','object.get_authenticated',true);if not exists(select 1 from storage.objects where name=p) then raise exception 'Download denied';end if;
 perform set_config('hag.test.storage_operation','object.sign',true);if exists(select 1 from storage.objects where name=p) then raise exception 'Signing allowed';end if;
 perform set_config('hag.test.storage_operation','object.get_authenticated',true);update storage.objects set metadata='{}' where name=p;if found then raise exception 'Overwrite';end if;delete from storage.objects where name=p;if found then raise exception 'Delete';end if;
 r:=public.hag_admin_gm_documents('archive',e,jsonb_build_object('id',d,'revision',2,'confirm',true,'reason','Synthetic acceptance — archive'));if r->>'state'<>'archived' then raise exception 'Archive';end if;
 r:=public.hag_admin_gm_documents('restore',e,jsonb_build_object('id',d,'revision',3,'confirm',true,'reason','Synthetic acceptance — restore'));if r->>'state'<>'ready' then raise exception 'Restore';end if;
 r:=public.hag_admin_gm_documents('snapshot',e);if r->>'generalEnabled'<>'false' or r->>'taxEnabled'<>'false' or jsonb_array_length(r->'rows')<>0 then raise exception 'Normal snapshot leaked test record';end if;
 -- Exercise true expiry without sleeping and preserve the original bounded lease interval.
 execute 'reset role';
 update hag_private.gm_document_acceptance set started_at=clock_timestamp()-interval '10 minutes',expires_at=clock_timestamp()-interval '1 second';
 execute 'set local role authenticated';
 begin perform public.hag_admin_gm_documents('download',e,jsonb_build_object('id',d,'revision',4,'confirm',true));raise exception 'Expired lease access';exception when insufficient_privilege then null;end;
 perform public.hag_admin_gm_document_acceptance('close','{"confirm":true}');
 begin perform public.hag_admin_gm_documents('download',e,jsonb_build_object('id',d,'revision',4,'confirm',true));raise exception 'Closed lease access';exception when insufficient_privilege then null;end;
 execute 'reset role';
 if not exists(select 1 from hag_private.gm_document_acceptance where closed_at is not null) or not exists(select 1 from hag_private.gm_documents where id=d and state='ready') or (select count(*) from hag_private.gm_document_audit where document_id=d)<>5 or not exists(select 1 from storage.objects where name=p) then raise exception 'Retention or audit';end if;
 if exists(select 1 from hag_private.gm_document_gate where general_enabled or tax_enabled) then raise exception 'Ordinary gates changed';end if;
end$qa$;
rollback;
select 'PASS: one synthetic PDF, exact owner/session lease, no ordinary or tax gate opening, audit retention, no overwrite/delete, closure';

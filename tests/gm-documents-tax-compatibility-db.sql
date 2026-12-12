begin;
do $qa$
declare e uuid:='20270000-0000-4000-8000-000000000001';u uuid:='00000000-0000-4000-8000-000000000302';nonowner uuid:='00000000-0000-4000-8000-000000000301';sid uuid:=gen_random_uuid();d uuid:=gen_random_uuid();v uuid:=gen_random_uuid();path text;r jsonb;op text;payload jsonb;
begin
 path:=e::text||'/'||d::text||'.pdf';
 -- These records and gate changes exist only inside disposable PostgreSQL and roll back.
 insert into hag_private.gm_vendors(id,event_id,name,category,contact_name,email,phone,billing_address,state,notes) values(v,e,'Synthetic tax compatibility fixture','other','','','','','confirmed','');
 update hag_private.gm_document_gate set tax_enabled=true where singleton and not general_enabled;
 payload:=jsonb_build_object('id',d,'category','w9','title','Synthetic compatibility — NO TAX DATA','link_kind','vendor','link_id',v,'byte_size',100,'confirm',true);
 execute 'set local role authenticated';perform set_config('hag.test.uid',u::text,true);perform set_config('hag.test.sid',sid::text,true);perform set_config('hag.test.proof','yes',true);
 begin perform public.hag_admin_gm_documents('reserve',e,payload);raise exception 'Tax gate bypass without custodian';exception when insufficient_privilege then null;end;
 execute 'reset role';insert into hag_private.gm_tax_custodians values(u,true),(nonowner,true);
 execute 'set local role authenticated';perform set_config('hag.test.uid',nonowner::text,true);
 begin perform public.hag_admin_gm_documents('reserve',e,payload);raise exception 'Tax custody bypasses pinned owner';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.uid',u::text,true);
 r:=public.hag_admin_gm_documents('reserve',e,payload);if r->>'bucket'<>'hag-gm-tax-private' or r->>'path'<>path then raise exception 'Wrong tax location';end if;
 insert into storage.objects(bucket_id,name,metadata) values('hag-gm-tax-private',path,'{"size":100,"mimetype":"application/pdf"}');
 perform public.hag_admin_gm_documents('finalize',e,jsonb_build_object('id',d,'revision',1,'confirm',true));
 foreach op in array array['object.get_authenticated_info','object.get_authenticated'] loop
 perform set_config('hag.test.storage_operation',op,true);if exists(select 1 from storage.objects where bucket_id='hag-gm-tax-private' and name=path) then raise exception 'Read before permit';end if;
 end loop;
 perform public.hag_admin_gm_documents('download',e,jsonb_build_object('id',d,'revision',2,'confirm',true));
 foreach op in array array['object.get_authenticated_info','object.get_authenticated'] loop
 perform set_config('hag.test.storage_operation',op,true);if not exists(select 1 from storage.objects where bucket_id='hag-gm-tax-private' and name=path) then raise exception 'Authorized tax operation denied %',op;end if;
 perform set_config('hag.test.sid',gen_random_uuid()::text,true);if exists(select 1 from storage.objects where name=path) then raise exception 'Cross-session tax exposure';end if;perform set_config('hag.test.sid',sid::text,true);
 perform set_config('hag.test.uid',nonowner::text,true);if exists(select 1 from storage.objects where name=path) then raise exception 'Nonowner tax exposure';end if;perform set_config('hag.test.uid',u::text,true);
 end loop;
 foreach op in array array['object.list','object.sign','object.head_authenticated_info'] loop
 perform set_config('hag.test.storage_operation',op,true);if exists(select 1 from storage.objects where name=path) then raise exception 'Unapproved operation %',op;end if;
 end loop;
 perform set_config('hag.test.storage_operation','object.get_authenticated',true);
 update storage.objects set metadata='{}' where name=path;if found then raise exception 'Tax overwrite';end if;delete from storage.objects where name=path;if found then raise exception 'Tax delete';end if;
 r:=public.hag_admin_gm_documents('archive',e,jsonb_build_object('id',d,'revision',2,'confirm',true,'reason','Synthetic tax compatibility archive'));if r->>'revision'<>'3' then raise exception 'Tax archive';end if;
 perform set_config('hag.test.storage_operation','object.get_authenticated_info',true);if exists(select 1 from storage.objects where name=path) then raise exception 'Archive retained tax permit';end if;
 r:=public.hag_admin_gm_documents('restore',e,jsonb_build_object('id',d,'revision',3,'confirm',true,'reason','Synthetic tax compatibility restore'));if r->>'revision'<>'4' then raise exception 'Tax restore';end if;
 perform public.hag_admin_gm_documents('download',e,jsonb_build_object('id',d,'revision',4,'confirm',true));
 execute 'reset role';update hag_private.gm_tax_custodians set enabled=false where user_id=u;
 execute 'set local role authenticated';
 foreach op in array array['object.get_authenticated_info','object.get_authenticated'] loop
 perform set_config('hag.test.storage_operation',op,true);if exists(select 1 from storage.objects where name=path) then raise exception 'Revoked tax custody leak';end if;
 end loop;
 r:=public.hag_admin_gm_documents('snapshot',e);if r->>'taxEnabled'<>'false' or r->>'generalEnabled'<>'false' or jsonb_array_length(r->'rows')<>0 then raise exception 'Snapshot exposure';end if;
 execute 'reset role';
 if (select count(*) from hag_private.gm_document_audit where document_id=d)<>6 or not exists(select 1 from hag_private.gm_documents where id=d and state='ready' and revision=4) then raise exception 'Tax audit retention';end if;
end$qa$;
rollback;
select 'PASS: isolated tax custody with corrected authenticated metadata operation, cross-session and nonowner denial, archive/restore and revocation';

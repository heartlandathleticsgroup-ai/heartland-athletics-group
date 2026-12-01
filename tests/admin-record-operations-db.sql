begin;
do $qa$
declare v jsonb;u uuid:='00000000-0000-4000-8000-000000000001';i uuid:='00000000-0000-4000-8000-000000000020';
begin
 if has_function_privilege('anon','public.hag_admin_record_operations(text,text,text,integer,uuid,text,text,boolean)','execute') or has_table_privilege('authenticated','hag_private.admin_inquiry_status_audit','select') then raise exception 'ACL';end if;
 execute 'set local role authenticated';
 begin perform public.hag_admin_record_operations('report');raise exception 'identity bypass';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.uid',u::text,true);
 begin perform public.hag_admin_record_operations('report');raise exception 'proof bypass';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.proof','yes',true);
 v:=public.hag_admin_record_operations('contacts','ALPHA');if jsonb_array_length(v->'rows')<>1 then raise exception 'search';end if;
 v:=public.hag_admin_record_operations('contacts','%_');if jsonb_array_length(v->'rows')<>0 then raise exception 'wildcard';end if;
 v:=public.hag_admin_record_operations('subscribers','basketball','email');if jsonb_array_length(v->'rows')<>1 or v#>>'{rows,0,suppressed}'<>'true' then raise exception 'suppression';end if;
 v:=public.hag_admin_record_operations('report');if v->>'contacts'<>'2' or v->>'suppressedMethods'<>'1' or v#>>'{sports,0,explicit_email}'<>'1' then raise exception 'report';end if;
 v:=public.hag_admin_record_operations('inquiries','new');if jsonb_array_length(v->'rows')<>1 then raise exception 'inquiry';end if;
 begin perform public.hag_admin_record_operations('inquiry-status','',null,0,i,'new','reviewing',false);raise exception 'confirmation bypass';exception when invalid_parameter_value then null;end;
 v:=public.hag_admin_record_operations('inquiry-status','',null,0,i,'new','reviewing',true);if v->>'status'<>'reviewing' then raise exception 'transition';end if;
 v:=public.hag_admin_record_operations('inquiry-status','',null,0,i,'new','resolved',true);if v->>'reason'<>'status-changed' then raise exception 'stale update';end if;
 execute 'reset role';
 if (select count(*) from hag_private.admin_inquiry_status_audit)<>1 or (select status from hag_private.hag_inquiries where id=i)<>'reviewing' or (select revision from hag_private.sport_preferences where channel='email')<>1 then raise exception 'audit or consent drift';end if;
end $qa$;
rollback;
select 'PASS: guarded full-record search, literal matching, report, confirmation, stale status refusal, audit and unchanged consent' as result;

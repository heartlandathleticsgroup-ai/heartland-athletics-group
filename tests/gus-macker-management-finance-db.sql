-- Synthetic only. Requires accepted foundation and candidate.
begin;
do $qa$
declare e uuid:='20270000-0000-4000-8000-000000000001';u uuid:='00000000-0000-4000-8000-000000000111';
s uuid:=gen_random_uuid();i uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); d date:=(clock_timestamp() at time zone 'America/Chicago')::date;v jsonb;b jsonb;
begin
 if has_table_privilege('authenticated','hag_private.gm_sponsors','update') or has_function_privilege('anon','public.hag_admin_gus_macker(text,uuid,jsonb)','execute') or has_function_privilege('service_role','public.hag_admin_gus_macker(text,uuid,jsonb)','execute') or has_function_privilege('authenticated','hag_private.gm_schedule_valid(bigint,date,jsonb)','execute') then raise exception 'ACL changed';end if;
 execute 'set local role authenticated';
 perform set_config('hag.test.uid',u::text,true);
 begin perform public.hag_admin_gus_macker('snapshot',e);raise exception 'proof bypass';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.proof','yes',true);
 b:=jsonb_build_object('id',s,'revision',0,'name','Synthetic hybrid','kind','sponsor','state','confirmed','cash_cents',0,'in_kind_cents',0,'unallocated_cents',500000,'confirm',true);
 perform public.hag_admin_gus_macker('save-sponsor',e,b);
 begin perform public.hag_admin_gus_macker('add-invoice',e,jsonb_build_object('id',i,'sponsor_id',s,'invoice_no','SYN-1','amount_cents',1,'due_on',d,'confirm',true));raise exception 'unallocated invoiced';exception when invalid_parameter_value then null;end;
 perform public.hag_admin_gus_macker('save-sponsor',e,b||jsonb_build_object('revision',1,'cash_cents',300000,'in_kind_cents',200000,'unallocated_cents',0));
 b:=jsonb_build_object('id',i,'sponsor_id',s,'invoice_no','SYN-1','amount_cents',300000,'schedule',jsonb_build_array(jsonb_build_object('amount_cents',200000,'condition','fixed','due_on',d),jsonb_build_object('amount_cents',100000,'condition','after_closeout','due_on',null)),'confirm',true);
 begin perform public.hag_admin_gus_macker('add-invoice',e,b||jsonb_build_object('amount_cents',299999));raise exception 'schedule mismatch accepted';exception when invalid_parameter_value then null;end;
 perform public.hag_admin_gus_macker('add-invoice',e,b);
 begin perform public.hag_admin_gus_macker('add-invoice',e,b||jsonb_build_object('id',gen_random_uuid()));raise exception 'duplicate accepted';exception when unique_violation or invalid_parameter_value then null;end;
 perform public.hag_admin_gus_macker('add-payment',e,jsonb_build_object('id',p,'invoice_id',i,'amount_cents',200000,'received_on',d,'confirm',true));
 begin perform public.hag_admin_gus_macker('resolve-deadline',e,jsonb_build_object('id',i,'slot',1,'due_on',d+20,'confirm',true));raise exception 'missing evidence accepted';exception when invalid_parameter_value then null;end;
 perform public.hag_admin_gus_macker('resolve-deadline',e,jsonb_build_object('id',i,'slot',1,'due_on',d+20,'evidence','Synthetic closeout confirmation','confirm',true));
 begin perform public.hag_admin_gus_macker('resolve-deadline',e,jsonb_build_object('id',i,'slot',1,'due_on',d+21,'evidence','Synthetic duplicate','confirm',true));raise exception 'silent replacement';exception when invalid_parameter_value then null;end;
 v:=public.hag_admin_gus_macker('snapshot',e);
 if (v->'invoices'->0->'schedule'->1->>'due_on')::date is distinct from d+20 or (v->'payments'->0->>'deposited_on') is not null or jsonb_array_length(v->'invoices')<>1 then raise exception 'snapshot mismatch';end if;
 execute 'reset role';
 if (select count(*) from hag_private.gm_audit)<>5 then raise exception 'audit mismatch';end if;
end$qa$;
rollback;
select 'PASS: hybrid allocation, conditional schedule, evidence, receipts, duplicate denial, proof and audit';

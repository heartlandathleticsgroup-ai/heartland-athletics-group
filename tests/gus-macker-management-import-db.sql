-- Disposable synthetic fixture only. Never run against hosted data.
begin;
do $qa$
declare e uuid:='20270000-0000-4000-8000-000000000001';u uuid:=gen_random_uuid();b uuid:=gen_random_uuid();s uuid:=gen_random_uuid();i uuid:=gen_random_uuid();p uuid:=gen_random_uuid();x uuid:=gen_random_uuid();d date:=(clock_timestamp() at time zone 'America/Chicago')::date;
 base jsonb;rec jsonb;req jsonb;prep jsonb;answer jsonb;bad jsonb;hash text;tot jsonb;
begin
 if has_table_privilege('authenticated','hag_private.gm_import_gate','update') or has_table_privilege('authenticated','hag_private.gm_import_receipts','select') or has_function_privilege('anon','public.hag_admin_gm_import(text,uuid,jsonb)','execute') or has_function_privilege('service_role','public.hag_admin_gm_import(text,uuid,jsonb)','execute') then raise exception 'Import ACL leak';end if;
 execute 'set local role authenticated';perform set_config('hag.test.uid',u::text,true);
 begin perform public.hag_admin_gm_import('status',e,jsonb_build_object('batch_id',b));raise exception 'Proof bypass';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.proof','yes',true);
 base:=public.hag_admin_gus_macker('snapshot',e);
 rec:=jsonb_build_object('sponsors',jsonb_build_array(jsonb_build_object('id',s,'event_id',e,'name','Synthetic import sponsor','kind','sponsor','state','confirmed','cash_cents',100000,'in_kind_cents',20000,'revision',0)),
 'invoices',jsonb_build_array(jsonb_build_object('id',i,'event_id',e,'sponsor_id',s,'invoice_no','SYN-IMPORT','amount_cents',100000,'due_on',d)),
 'payments',jsonb_build_array(jsonb_build_object('id',p,'event_id',e,'invoice_id',i,'amount_cents',25000,'received_on',d,'deposited_on',null,'reference','Synthetic import receipt')),
 'budget',jsonb_build_array(jsonb_build_object('id',x,'event_id',e,'label','Synthetic expense','category','other','planned_cents',40000,'paid_cents',10000,'revision',0)));
 tot:=jsonb_build_object('cash',100000,'inKind',20000,'unallocated',0,'invoice',100000,'receipt',25000,'outstanding',75000,'unbilled',0,'datedDeposits',0,'planned',40000,'paid',10000);
 req:=jsonb_build_object('batch_id',b,'baseline',base,'records',rec,'expected_totals',tot);
 prep:=public.hag_admin_gm_import('prepare',e,req);hash:=prep->>'request_hash';
 if prep->>'state'<>'prepared' then raise exception 'Preparation failed';end if;
 begin perform public.hag_admin_gm_import('commit',e,req);raise exception 'Missing confirmation accepted';exception when invalid_parameter_value then null;end;
 begin perform public.hag_admin_gm_import('prepare',e,jsonb_set(req,'{baseline,today}','"2000-01-01"'));raise exception 'Stale baseline accepted';exception when serialization_failure then null;end;
 begin perform public.hag_admin_gm_import('prepare',e,jsonb_set(req,'{records,sponsors,0,revision}','1'));raise exception 'Update accepted';exception when invalid_parameter_value then null;end;
 req:=req||jsonb_build_object('confirmation','IMPORT APPROVED FINANCIAL RECORDS');
 begin perform public.hag_admin_gm_import('commit',e,req);raise exception 'Closed gate accepted';exception when insufficient_privilege then null;end;
 execute 'reset role';perform hag_private.gm_import_authorize(e,u,b,hash,300);
 begin perform hag_private.gm_import_authorize(e,u,gen_random_uuid(),hash,300);raise exception 'Active gate replaced';exception when object_not_in_prerequisite_state then null;end;
 begin perform hag_private.gm_import_authorize(e,u,gen_random_uuid(),hash,301);raise exception 'Excess TTL accepted';exception when invalid_parameter_value then null;end;
 execute 'set local role authenticated';
 begin perform hag_private.gm_import_authorize(e,u,b,hash,300);raise exception 'Browser provision bypass';exception when insufficient_privilege then null;end;
 begin perform hag_private.gm_import_revoke(e,b,hash);raise exception 'Browser revocation bypass';exception when insufficient_privilege then null;end;
 begin perform public.hag_admin_gm_import('commit',e,req||jsonb_build_object('expected_totals',tot||jsonb_build_object('cash',1)));raise exception 'Wrong totals accepted';exception when invalid_parameter_value then null;end;
 bad:=jsonb_set(req,'{records,payments,0,invoice_id}',to_jsonb(gen_random_uuid()));
 begin perform public.hag_admin_gm_import('prepare',e,bad-'confirmation');raise exception 'Orphan preflight accepted';exception when invalid_parameter_value then null;end;
 begin perform public.hag_admin_gm_import('prepare',e,jsonb_set(req-'confirmation','{records,payments,0,reference}',to_jsonb(repeat(' ',151)||'x')));raise exception 'Oversized reference accepted';exception when invalid_parameter_value then null;end;
 begin perform public.hag_admin_gm_import('prepare',e,jsonb_set(req-'confirmation','{records,payments,0,deposited_on}',to_jsonb(d+1)));raise exception 'Future deposit accepted';exception when invalid_parameter_value then null;end;
 begin perform public.hag_admin_gm_import('prepare',e,jsonb_set(req-'confirmation','{records,invoices,0,invoice_no}','""'));raise exception 'Empty invoice accepted';exception when invalid_parameter_value then null;end;
 begin perform public.hag_admin_gm_import('prepare',e,jsonb_set(req-'confirmation','{records,sponsors,0,state}','"pending"'));raise exception 'Unconfirmed invoice accepted';exception when invalid_parameter_value then null;end;
 -- Deliberately inject a late failure ONLY in the disposable transaction.
 execute 'reset role';
 execute 'create function hag_private.qa_import_fail() returns trigger language plpgsql as $f$begin raise exception ''Synthetic late failure'' using errcode=''22023'';end$f$';
 execute 'create trigger qa_import_fail before insert on hag_private.gm_payments for each row execute function hag_private.qa_import_fail()';
 execute 'set local role authenticated';
 begin perform public.hag_admin_gm_import('commit',e,req);raise exception 'Injected failure not raised';exception when invalid_parameter_value then null;end;
 execute 'reset role';execute 'drop trigger qa_import_fail on hag_private.gm_payments';execute 'drop function hag_private.qa_import_fail()';execute 'set local role authenticated';
 if public.hag_admin_gus_macker('snapshot',e)<>base then raise exception 'Partial write after failure';end if;
 execute 'reset role';if exists(select 1 from hag_private.gm_audit) or exists(select 1 from hag_private.gm_import_receipts) then raise exception 'Partial audit';end if;
 update hag_private.gm_import_gate set request_hash=hash,expires_at=clock_timestamp()-interval '1 second' where event_id=e;
 execute 'set local role authenticated';begin perform public.hag_admin_gm_import('commit',e,req);raise exception 'Expired gate accepted';exception when insufficient_privilege then null;end;
 execute 'reset role';update hag_private.gm_import_gate set expires_at=(select expires_at from hag_private.gm_import_authorizations where event_id=e and batch_id=b) where event_id=e;
 execute 'set local role authenticated';
 perform set_config('hag.test.uid',gen_random_uuid()::text,true);
 begin perform public.hag_admin_gm_import('commit',e,req);raise exception 'Wrong actor accepted';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.uid',u::text,true);
 answer:=public.hag_admin_gm_import('commit',e,req);
 if answer->>'state'<>'committed' or answer->'totals'<>tot or (answer->>'record_count')::int<>4 then raise exception 'Incorrect result';end if;
 if public.hag_admin_gm_import('status',e,jsonb_build_object('batch_id',b))->'receipt'<>answer then raise exception 'Lost response recovery failed';end if;
 if public.hag_admin_gm_import('commit',e,req)->'replayed' is distinct from 'true'::jsonb then raise exception 'Replay failed';end if;
 begin perform public.hag_admin_gm_import('commit',e,jsonb_set(req,'{records,sponsors,0,name}','"Changed"'));raise exception 'Conflicting replay accepted';exception when invalid_parameter_value then null;end;
 perform set_config('hag.test.uid',gen_random_uuid()::text,true);
 begin perform public.hag_admin_gm_import('status',e,jsonb_build_object('batch_id',b));raise exception 'Other actor receipt disclosed';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.uid',u::text,true);
 bad:=jsonb_build_object('batch_id',gen_random_uuid(),'baseline',public.hag_admin_gus_macker('snapshot',e),'records',rec,'expected_totals',tot);
 begin perform public.hag_admin_gm_import('prepare',e,bad);raise exception 'Duplicate record accepted';exception when invalid_parameter_value then null;end;
 execute 'reset role';
 begin perform hag_private.gm_import_authorize(e,u,b,hash,300);raise exception 'Consumed batch reauthorized';exception when invalid_parameter_value then null;end;
 if hag_private.gm_import_revoke(e,b,hash) then raise exception 'Consumed gate changed';end if;
 if (select count(*) from hag_private.gm_import_authorizations)<>1 or (select count(*) from hag_private.gm_audit)<>4 or (select count(*) from hag_private.gm_import_receipts)<>1 or (select enabled from hag_private.gm_import_gate where event_id=e) then raise exception 'Audit or single-use gate mismatch';end if;
end$qa$;
rollback;
select 'PASS: atomic import, closed/expired gate, fresh proof, explicit confirmation, rollback after late failure, exact totals, audit, receipt recovery and replay';

-- Disposable database only. All sponsor/payment values are synthetic.
begin;
do $qa$declare
 e uuid:='20270000-0000-4000-8000-000000000001';u uuid:='00000000-0000-4000-8000-000000000111';
 s uuid:='00000000-0000-4000-8000-000000000201';i uuid:='00000000-0000-4000-8000-000000000202';p1 uuid:='00000000-0000-4000-8000-000000000203';p2 uuid:='00000000-0000-4000-8000-000000000204';b uuid:='00000000-0000-4000-8000-000000000205';
 payload jsonb; v jsonb; d date:=(clock_timestamp() at time zone 'America/Chicago')::date;
begin
 if has_function_privilege('anon','public.hag_admin_gus_macker(text,uuid,jsonb)','execute') or has_function_privilege('service_role','public.hag_admin_gus_macker(text,uuid,jsonb)','execute') or has_table_privilege('authenticated','hag_private.gm_sponsors','select') or has_table_privilege('authenticated','hag_private.gm_payments','insert') or has_table_privilege('authenticated','hag_private.gm_audit','update') then raise exception 'ACL failure';end if;
 execute 'set local role authenticated';
 begin perform public.hag_admin_gus_macker('snapshot',e);raise exception 'identity bypass';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.uid',u::text,true);
 begin perform public.hag_admin_gus_macker('snapshot',e);raise exception 'proof bypass';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.proof','yes',true);
 payload:=jsonb_build_object('id',s,'revision',0,'name','Synthetic sponsor','state','confirmed','kind','sponsor','cash_cents',750000,'in_kind_cents',100000,'contact_name','Synthetic contact','confirm',true);
 v:=public.hag_admin_gus_macker('snapshot',e);if v->'sponsors'<>'[]'::jsonb then raise exception 'Unexpected seeded financial records';end if;
 begin perform public.hag_admin_gus_macker('save-sponsor',e,payload-'confirm');raise exception 'confirmation bypass';exception when invalid_parameter_value then null;end;
 v:=public.hag_admin_gus_macker('save-sponsor',e,payload);if v->>'ok'<>'true' then raise exception 'sponsor save';end if;
 v:=public.hag_admin_gus_macker('save-sponsor',e,payload);if v->>'reason'<>'changed' then raise exception 'revision bypass';end if;
 begin perform public.hag_admin_gus_macker('add-invoice',e,jsonb_build_object('id',i,'sponsor_id',s,'invoice_no','T-1','amount_cents',750001,'due_on',d,'confirm',true));raise exception 'overinvoice';exception when invalid_parameter_value then null;end;
 v:=public.hag_admin_gus_macker('add-invoice',e,jsonb_build_object('id',i,'sponsor_id',s,'invoice_no','T-1','amount_cents',750000,'due_on',d,'confirm',true));
 v:=public.hag_admin_gus_macker('mark-sent',e,jsonb_build_object('id',i,'sent_on',d,'confirm',true));
 v:=public.hag_admin_gus_macker('add-payment',e,jsonb_build_object('id',p1,'invoice_id',i,'amount_cents',250000,'received_on',d,'deposited_on',d,'confirm',true));
 v:=public.hag_admin_gus_macker('add-payment',e,jsonb_build_object('id',p2,'invoice_id',i,'amount_cents',500000,'received_on',d,'confirm',true));
 begin perform public.hag_admin_gus_macker('add-payment',e,jsonb_build_object('id',gen_random_uuid(),'invoice_id',i,'amount_cents',1,'received_on',d,'confirm',true));raise exception 'overpayment';exception when invalid_parameter_value then null;end;
 begin perform public.hag_admin_gus_macker('save-sponsor',e,payload||jsonb_build_object('revision',1,'cash_cents',749999));raise exception 'commitment under invoice';exception when invalid_parameter_value then null;end;
 v:=public.hag_admin_gus_macker('mark-deposited',e,jsonb_build_object('id',p2,'deposited_on',d,'confirm',true));
 v:=public.hag_admin_gus_macker('save-budget',e,jsonb_build_object('id',b,'revision',0,'label','Licensing fixture','category','licensing','planned_cents',1000000,'paid_cents',500000,'confirm',true));
 v:=public.hag_admin_gus_macker('snapshot',e);
 if jsonb_array_length(v->'sponsors')<>1 or jsonb_array_length(v->'invoices')<>1 or jsonb_array_length(v->'payments')<>2 or jsonb_array_length(v->'budget')<>1 then raise exception 'snapshot mismatch';end if;
 begin perform public.hag_admin_gus_macker('snapshot',gen_random_uuid());raise exception 'event scope';exception when invalid_parameter_value then null;end;
 execute 'reset role';
 if (select sum(amount_cents) from hag_private.gm_payments)<>750000 or (select count(*) from hag_private.gm_audit)<>7 or (select count(*) from hag_private.gm_payments where deposited_on is not null)<>2 then raise exception 'audit or installment mismatch';end if;
end$qa$;
rollback;
select 'PASS: isolated private event ledger, proof, revision, cash-only invoicing, installments, deposit, budget, audit and overpayment denial';

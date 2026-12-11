-- Disposable database only. Synthetic undated receipts, replay and date resolution.
begin;
do $qa$
declare e uuid:='20270000-0000-4000-8000-000000000001';u uuid:='00000000-0000-4000-8000-000000000111';s uuid:=gen_random_uuid();i uuid:=gen_random_uuid();p uuid:=gen_random_uuid();d date:=(clock_timestamp() at time zone 'America/Chicago')::date;b jsonb;v jsonb;
begin
 execute 'set local role authenticated';
 perform set_config('hag.test.uid',u::text,true);perform set_config('hag.test.proof','yes',true);
 perform public.hag_admin_gus_macker('save-sponsor',e,jsonb_build_object('id',s,'revision',0,'name','Synthetic undated','kind','sponsor','state','confirmed','cash_cents',400000,'in_kind_cents',0,'confirm',true));
 perform public.hag_admin_gus_macker('add-invoice',e,jsonb_build_object('id',i,'sponsor_id',s,'invoice_no','SYN-UNDATED','amount_cents',400000,'due_on',d,'confirm',true));
 b:=jsonb_build_object('id',p,'invoice_id',i,'amount_cents',100000,'received_on',null,'deposited_on',null,'reference','Synthetic source ID','receipt_evidence','Synthetic owner confirmation','confirm',true);
 begin perform public.hag_admin_gus_macker('add-payment',e,b);raise exception 'ordinary undated accepted';exception when invalid_parameter_value then null;end;
 begin perform public.hag_admin_gus_macker('add-undated-payment',e,b-'receipt_evidence');raise exception 'missing evidence accepted';exception when invalid_parameter_value then null;end;
 begin perform public.hag_admin_gus_macker('add-undated-payment',e,b||jsonb_build_object('deposited_on',d));raise exception 'undated deposit accepted';exception when invalid_parameter_value then null;end;
 begin perform public.hag_admin_gus_macker('add-undated-payment',e,b-'confirm');raise exception 'confirmation bypass';exception when invalid_parameter_value then null;end;
 perform public.hag_admin_gus_macker('add-undated-payment',e,b);
 v:=public.hag_admin_gus_macker('mark-deposited',e,jsonb_build_object('id',p,'deposited_on',d,'confirm',true));if v->>'ok'<>'false' then raise exception 'deposit bypass';end if;
 begin perform public.hag_admin_gus_macker('add-payment',e,b||jsonb_build_object('id',gen_random_uuid(),'received_on',d,'reference','Different synthetic reference'));raise exception 'possible duplicate accepted';exception when invalid_parameter_value then null;end;
 begin perform public.hag_admin_gus_macker('resolve-receipt-date',e,jsonb_build_object('id',p,'received_on',d,'confirm',true));raise exception 'missing evidence accepted';exception when invalid_parameter_value then null;end;
 perform public.hag_admin_gus_macker('resolve-receipt-date',e,jsonb_build_object('id',p,'received_on',d,'evidence','Synthetic receipt date verification','confirm',true));
 v:=public.hag_admin_gus_macker('snapshot',e);if v->>'finance_schema'<>'3' or (v->'payments'->0->>'received_on')::date<>d or v->'payments'->0->>'deposited_on' is not null then raise exception 'bad snapshot';end if;
 perform public.hag_admin_gus_macker('mark-deposited',e,jsonb_build_object('id',p,'deposited_on',d,'confirm',true));
 execute 'reset role';
 if (select count(*) from hag_private.gm_payments)<>1 or (select count(*) from hag_private.gm_audit)<>5 or not exists(select 1 from hag_private.gm_audit where action='resolve-receipt-date' and before_record->>'receipt_evidence'='Synthetic owner confirmation') then raise exception 'receipt audit mismatch';end if;
end$qa$;
rollback;
select 'PASS: undated receipt evidence, no deposit until dated, collision denial, immutable audit, explicit confirmation';

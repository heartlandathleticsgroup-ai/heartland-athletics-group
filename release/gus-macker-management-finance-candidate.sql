begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
lock table hag_private.gm_events,hag_private.gm_sponsors,hag_private.gm_invoices,hag_private.gm_payments,hag_private.gm_budget_lines,hag_private.gm_audit in access exclusive mode;
do $$begin
 if exists(select 1 from hag_private.gm_sponsors) or exists(select 1 from hag_private.gm_invoices) or exists(select 1 from hag_private.gm_payments) or exists(select 1 from hag_private.gm_budget_lines) or exists(select 1 from hag_private.gm_audit) then
 raise exception 'Initial installation refused: reconcile existing ledger first' using errcode='55000';end if;
end$$;
-- Review-only additive candidate. Install only after isolated and hosted acceptance.
-- All existing rows remain valid; existing wrapper, proof, audit and RLS remain.
-- Payment receipt evidence is independent from actual receipt and deposit dates.
alter table hag_private.gm_payments alter column received_on drop not null;
alter table hag_private.gm_payments add column receipt_evidence text not null default ''
 check(length(receipt_evidence)<=200);
alter table hag_private.gm_payments add constraint gm_payment_receipt_date_guard check(
 (received_on is not null and isfinite(received_on))
 or (received_on is null and deposited_on is null and length(btrim(receipt_evidence)) between 1 and 200 and length(btrim(reference))>0));
alter table hag_private.gm_payments add constraint gm_payment_deposit_date_guard check(
 deposited_on is null or (received_on is not null and isfinite(deposited_on) and deposited_on>=received_on));
alter table hag_private.gm_sponsors add column unallocated_cents bigint not null default 0
 check(unallocated_cents between 0 and 1000000000);
alter table hag_private.gm_sponsors add constraint gm_commitment_total_cap check(cash_cents+in_kind_cents+unallocated_cents<=1000000000);
alter table hag_private.gm_invoices add column schedule jsonb not null default '[]'::jsonb;
alter table hag_private.gm_invoices alter column due_on drop not null;
create function hag_private.gm_schedule_valid(p_amount bigint,p_due date,p_schedule jsonb) returns boolean
language plpgsql immutable set search_path='' as $$
declare r jsonb;n bigint:=0;k text;d date; a bigint; evidence text;
begin
 if p_amount is null or p_amount<1 or p_schedule is null or jsonb_typeof(p_schedule)<>'array' then return false;end if;
 if jsonb_array_length(p_schedule)=0 then return p_due is not null and isfinite(p_due);end if;
 if p_due is not null or jsonb_array_length(p_schedule)>24 then return false;end if;
 for r in select value from jsonb_array_elements(p_schedule) loop
  if jsonb_typeof(r)<>'object' then return false;end if;
  if exists(select 1 from jsonb_object_keys(r) x(key) where key not in ('amount_cents','condition','due_on','evidence')) then return false;end if;
  if jsonb_typeof(r->'amount_cents') is distinct from 'number' or (r->>'amount_cents') !~ '^[1-9][0-9]{0,9}$' then return false;end if;
  a:=(r->>'amount_cents')::bigint;k:=r->>'condition';evidence:=r->>'evidence';
  if a>1000000000 or k is null or k not in ('fixed','unknown','upon_receipt','after_invoice_documents','after_closeout') then return false;end if;
  if r->>'due_on' is not null then
   if jsonb_typeof(r->'due_on') is distinct from 'string' or (r->>'due_on') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then return false;end if;
   d:=(r->>'due_on')::date;
   if not isfinite(d) then return false;end if;
  else d:=null;end if;
  if (k='fixed' and d is null) or (k<>'fixed' and d is not null and length(btrim(coalesce(evidence,''))) not between 1 and 200) then return false;end if;
  if evidence is not null and (jsonb_typeof(r->'evidence') is distinct from 'string' or length(evidence)>200) then return false;end if;
  n:=n+a;
 end loop;
 return n=p_amount;
exception when data_exception then return false;
end$$;
revoke all on function hag_private.gm_schedule_valid(bigint,date,jsonb) from public,anon,authenticated,service_role;
do $$declare r record;begin for r in select rolname from pg_catalog.pg_roles where left(rolname,4)='hag_' loop
 execute format('revoke all on function hag_private.gm_schedule_valid(bigint,date,jsonb) from %I',r.rolname);
end loop;end$$;
alter table hag_private.gm_invoices add constraint gm_schedule_amount_check check(hag_private.gm_schedule_valid(amount_cents,due_on,schedule));
create or replace function hag_private.gm_admin(p_action text,p_event uuid,p_data jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid;proof jsonb;rid uuid;sid uuid;oldrow jsonb;newrow jsonb;expected bigint;cash bigint;ink bigint;unallocated bigint;schedule jsonb;slot integer;amount bigint;due date;sent date;received date;deposited date;day date:=(clock_timestamp() at time zone 'America/Chicago')::date;
begin
 proof:=hag_private.gmail_admin_proof();
 if auth.uid() is null or proof is null or (proof->>'actor')::uuid is distinct from auth.uid() then raise exception 'Fresh administrator verification required' using errcode='42501';end if;
 actor:=auth.uid();
 if p_action is null or p_action not in ('snapshot','save-sponsor','add-invoice','mark-sent','add-payment','mark-deposited','save-budget','resolve-deadline','add-undated-payment','resolve-receipt-date') or p_event is null or p_data is null or jsonb_typeof(p_data)<>'object' or length(p_data::text)>12000 then raise exception 'Invalid request' using errcode='22023';end if;
 -- One event lock makes invoice and installment balances atomic and keeps snapshots coherent.
 perform 1 from hag_private.gm_events where id=p_event for update;
 if not found then raise exception 'Event unavailable' using errcode='22023';end if;
 if p_action='snapshot' then
  if p_data<>'{}'::jsonb then raise exception 'Unexpected arguments' using errcode='22023';end if;
  if (select count(*) from hag_private.gm_sponsors where event_id=p_event)>500 or (select count(*) from hag_private.gm_invoices where event_id=p_event)>2000 or (select count(*) from hag_private.gm_payments where event_id=p_event)>4000 or (select count(*) from hag_private.gm_budget_lines where event_id=p_event)>1000 then raise exception 'Ledger capacity exceeded';end if;
  return jsonb_build_object('ok',true,'version',1,'finance_schema',3,'event',p_event,'today',day,
   'sponsors',(select coalesce(jsonb_agg(to_jsonb(s) order by lower(s.name),s.id),'[]') from hag_private.gm_sponsors s where event_id=p_event),
   'invoices',(select coalesce(jsonb_agg(to_jsonb(i) order by i.due_on,i.id),'[]') from hag_private.gm_invoices i where event_id=p_event),
   'payments',(select coalesce(jsonb_agg(to_jsonb(p)-'recorded_by' order by p.received_on,p.id),'[]') from hag_private.gm_payments p where event_id=p_event),
   'budget',(select coalesce(jsonb_agg(to_jsonb(b) order by b.category,b.label,b.id),'[]') from hag_private.gm_budget_lines b where event_id=p_event));
 end if;
 rid:=(p_data->>'id')::uuid;
 if rid is null or p_data->'confirm' is distinct from 'true'::jsonb then raise exception 'Explicit record confirmation required' using errcode='22023';end if;
 if p_action='save-sponsor' then
  expected:=(p_data->>'revision')::bigint;cash:=(p_data->>'cash_cents')::bigint;ink:=(p_data->>'in_kind_cents')::bigint;
  -- Legacy edits must not silently erase an unresolved allocation.
  unallocated:=coalesce((p_data->>'unallocated_cents')::bigint,(select unallocated_cents from hag_private.gm_sponsors where id=rid and event_id=p_event),0);
  select to_jsonb(s) into oldrow from hag_private.gm_sponsors s where id=rid and event_id=p_event;
  if (oldrow is null and expected is distinct from 0) or (oldrow is not null and expected is distinct from (oldrow->>'revision')::bigint) then return jsonb_build_object('ok',false,'reason','changed');end if;
  if (select coalesce(sum(amount_cents),0) from hag_private.gm_invoices where sponsor_id=rid and event_id=p_event)>cash or (p_data->>'state'<>'confirmed' and exists(select 1 from hag_private.gm_invoices where sponsor_id=rid and event_id=p_event)) then raise exception 'Existing invoices require confirmed cash commitment' using errcode='22023';end if;
  if oldrow is null then
   if (select count(*) from hag_private.gm_sponsors where event_id=p_event)>=500 then raise exception 'Ledger capacity exceeded';end if;
   insert into hag_private.gm_sponsors(id,event_id,name,contact_name,email,phone,billing_address,kind,state,cash_cents,in_kind_cents,unallocated_cents,follow_up,notes)
   values(rid,p_event,btrim(p_data->>'name'),coalesce(p_data->>'contact_name',''),coalesce(p_data->>'email',''),coalesce(p_data->>'phone',''),coalesce(p_data->>'billing_address',''),p_data->>'kind',p_data->>'state',cash,ink,unallocated,(p_data->>'follow_up')::date,coalesce(p_data->>'notes',''));
  else
   update hag_private.gm_sponsors set name=btrim(p_data->>'name'),contact_name=coalesce(p_data->>'contact_name',''),email=coalesce(p_data->>'email',''),phone=coalesce(p_data->>'phone',''),billing_address=coalesce(p_data->>'billing_address',''),kind=p_data->>'kind',state=p_data->>'state',cash_cents=cash,in_kind_cents=ink,unallocated_cents=unallocated,follow_up=(p_data->>'follow_up')::date,notes=coalesce(p_data->>'notes',''),revision=revision+1 where id=rid and event_id=p_event;
  end if;
  select to_jsonb(s) into newrow from hag_private.gm_sponsors s where id=rid and event_id=p_event;
 elsif p_action='add-invoice' then
  sid:=(p_data->>'sponsor_id')::uuid;amount:=(p_data->>'amount_cents')::bigint;due:=(p_data->>'due_on')::date;
  schedule:=coalesce(p_data->'schedule','[]'::jsonb);
  if not hag_private.gm_schedule_valid(amount,due,schedule) then raise exception 'Invalid invoice schedule' using errcode='22023';end if;
  if (select count(*) from hag_private.gm_invoices where event_id=p_event)>=2000 then raise exception 'Ledger capacity exceeded';end if;
  select cash_cents into cash from hag_private.gm_sponsors where id=sid and event_id=p_event and state='confirmed';
  if cash is null or amount is null or amount<1 or (select coalesce(sum(amount_cents),0) from hag_private.gm_invoices where event_id=p_event and sponsor_id=sid)+amount>cash then raise exception 'Invoice exceeds confirmed cash commitment' using errcode='22023';end if;
  insert into hag_private.gm_invoices(id,event_id,sponsor_id,invoice_no,amount_cents,due_on,schedule) values(rid,p_event,sid,btrim(p_data->>'invoice_no'),amount,due,schedule);
  select to_jsonb(i) into newrow from hag_private.gm_invoices i where id=rid and event_id=p_event;
 elsif p_action='resolve-deadline' then
  slot:=(p_data->>'slot')::integer;due:=(p_data->>'due_on')::date;
  if slot is null or slot<0 or slot>=24 or due is null or length(btrim(coalesce(p_data->>'evidence',''))) not between 1 and 200 then raise exception 'Invalid deadline evidence' using errcode='22023';end if;
  select to_jsonb(i) into oldrow from hag_private.gm_invoices i where id=rid and event_id=p_event;
  if oldrow is null then raise exception 'Record unavailable' using errcode='22023';end if;
  schedule:=oldrow->'schedule';
  if schedule->slot is null or schedule->slot->>'condition'='fixed' or schedule->slot->>'due_on' is not null then raise exception 'Deadline already resolved or unavailable' using errcode='22023';end if;
  schedule:=jsonb_set(schedule,array[slot::text],(schedule->slot)||jsonb_build_object('due_on',due,'evidence',btrim(p_data->>'evidence')));
  update hag_private.gm_invoices i set schedule=jsonb_set(i.schedule,array[slot::text],(i.schedule->slot)||jsonb_build_object('due_on',due,'evidence',btrim(p_data->>'evidence'))) where i.id=rid and i.event_id=p_event;
  select to_jsonb(i) into newrow from hag_private.gm_invoices i where id=rid and event_id=p_event;
 elsif p_action='mark-sent' then
  sent:=(p_data->>'sent_on')::date;
  if sent is null or sent>day then raise exception 'Invalid sent date' using errcode='22023';end if;
  select to_jsonb(i) into oldrow from hag_private.gm_invoices i where id=rid and event_id=p_event and sent_on is null;
  if oldrow is null then return jsonb_build_object('ok',false,'reason','changed');end if;
  update hag_private.gm_invoices set sent_on=sent where id=rid and event_id=p_event;
  select to_jsonb(i) into newrow from hag_private.gm_invoices i where id=rid and event_id=p_event;
 elsif p_action in ('add-payment','add-undated-payment') then
  sid:=(p_data->>'invoice_id')::uuid;amount:=(p_data->>'amount_cents')::bigint;received:=(p_data->>'received_on')::date;deposited:=(p_data->>'deposited_on')::date;
  if (select count(*) from hag_private.gm_payments where event_id=p_event)>=4000 then raise exception 'Ledger capacity exceeded';end if;
  select amount_cents into cash from hag_private.gm_invoices where id=sid and event_id=p_event;
  if cash is null or amount is null or amount<1 or (p_action='add-payment' and (received is null or not isfinite(received) or received>day)) or (p_action='add-undated-payment' and (received is not null or deposited is not null or length(btrim(coalesce(p_data->>'receipt_evidence',''))) not between 1 and 200 or length(btrim(coalesce(p_data->>'reference',''))) not between 1 and 150)) or deposited>day or (select coalesce(sum(amount_cents),0) from hag_private.gm_payments where event_id=p_event and invoice_id=sid)+amount>cash then raise exception 'Invalid payment or invoice balance exceeded' using errcode='22023';end if;
  -- Conservative review fence: no replay by a different identifier or unresolved same-amount receipt.
  if exists(select 1 from hag_private.gm_payments p where p.event_id=p_event and p.invoice_id=sid and
   (length(btrim(coalesce(p_data->>'reference','')))>0 and lower(btrim(p.reference))=lower(btrim(p_data->>'reference'))
    or p.amount_cents=amount and (p.received_on is null or received is null or p.received_on=received))) then
   raise exception 'Possible duplicate payment; review existing receipt' using errcode='22023';end if;
  insert into hag_private.gm_payments(id,event_id,invoice_id,amount_cents,received_on,deposited_on,reference,recorded_by,receipt_evidence) values(rid,p_event,sid,amount,received,deposited,coalesce(p_data->>'reference',''),actor,coalesce(p_data->>'receipt_evidence',''));
  select to_jsonb(p) into newrow from hag_private.gm_payments p where id=rid and event_id=p_event;
 elsif p_action='resolve-receipt-date' then
  received:=(p_data->>'received_on')::date;
  if received is null or not isfinite(received) or received>day or length(btrim(coalesce(p_data->>'evidence',''))) not between 1 and 200 then raise exception 'Invalid receipt date evidence' using errcode='22023';end if;
  select to_jsonb(p) into oldrow from hag_private.gm_payments p where p.id=rid and p.event_id=p_event and p.received_on is null and p.deposited_on is null;
  if oldrow is null then return jsonb_build_object('ok',false,'reason','changed');end if;
  if exists(select 1 from hag_private.gm_payments p where p.event_id=p_event and p.id<>rid and p.invoice_id=(oldrow->>'invoice_id')::uuid and p.amount_cents=(oldrow->>'amount_cents')::bigint and (p.received_on is null or p.received_on=received)) then raise exception 'Possible duplicate receipt date' using errcode='22023';end if;
  update hag_private.gm_payments set received_on=received,receipt_evidence=btrim(p_data->>'evidence') where id=rid and event_id=p_event;
  select to_jsonb(p) into newrow from hag_private.gm_payments p where id=rid and event_id=p_event;
 elsif p_action='mark-deposited' then
  deposited:=(p_data->>'deposited_on')::date;
  if deposited is null or deposited>day then raise exception 'Invalid deposit date' using errcode='22023';end if;
  select to_jsonb(p) into oldrow from hag_private.gm_payments p where id=rid and event_id=p_event and deposited_on is null and received_on is not null;
  if oldrow is null then return jsonb_build_object('ok',false,'reason','changed');end if;
  update hag_private.gm_payments set deposited_on=deposited where id=rid and event_id=p_event;
  select to_jsonb(p) into newrow from hag_private.gm_payments p where id=rid and event_id=p_event;
 else
  expected:=(p_data->>'revision')::bigint;
  select to_jsonb(b) into oldrow from hag_private.gm_budget_lines b where id=rid and event_id=p_event;
  if (oldrow is null and expected is distinct from 0) or (oldrow is not null and expected is distinct from (oldrow->>'revision')::bigint) then return jsonb_build_object('ok',false,'reason','changed');end if;
  if oldrow is null then
   if (select count(*) from hag_private.gm_budget_lines where event_id=p_event)>=1000 then raise exception 'Ledger capacity exceeded';end if;
   insert into hag_private.gm_budget_lines(id,event_id,label,category,planned_cents,paid_cents,due_on) values(rid,p_event,btrim(p_data->>'label'),p_data->>'category',(p_data->>'planned_cents')::bigint,(p_data->>'paid_cents')::bigint,(p_data->>'due_on')::date);
  else
   update hag_private.gm_budget_lines set label=btrim(p_data->>'label'),category=p_data->>'category',planned_cents=(p_data->>'planned_cents')::bigint,paid_cents=(p_data->>'paid_cents')::bigint,due_on=(p_data->>'due_on')::date,revision=revision+1 where id=rid and event_id=p_event;
  end if;
  select to_jsonb(b) into newrow from hag_private.gm_budget_lines b where id=rid and event_id=p_event;
 end if;
 if newrow is null then raise exception 'Record unavailable';end if;
 insert into hag_private.gm_audit(event_id,actor,action,record_id,before_record,after_record) values(p_event,actor,p_action,rid,oldrow,newrow);
 return jsonb_build_object('ok',true,'version',1,'action',p_action,'id',rid);
end$$;

commit;

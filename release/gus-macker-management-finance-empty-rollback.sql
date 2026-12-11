begin;
-- ONLY for an authorized empty-ledger rollback. No financial or audit row may be deleted.
set local lock_timeout='5s';
lock table hag_private.gm_events,hag_private.gm_sponsors,hag_private.gm_invoices,hag_private.gm_payments,hag_private.gm_budget_lines,hag_private.gm_audit in access exclusive mode;
do $$begin
 if exists(select 1 from hag_private.gm_sponsors) or exists(select 1 from hag_private.gm_invoices) or exists(select 1 from hag_private.gm_payments) or exists(select 1 from hag_private.gm_budget_lines) or exists(select 1 from hag_private.gm_audit) then
 raise exception 'Rollback refused: preserve financial and audit history' using errcode='55000';end if;
end$$;
create or replace function hag_private.gm_admin(p_action text,p_event uuid,p_data jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid;proof jsonb;rid uuid;sid uuid;oldrow jsonb;newrow jsonb;expected bigint;cash bigint;ink bigint;amount bigint;due date;sent date;received date;deposited date;day date:=(clock_timestamp() at time zone 'America/Chicago')::date;
begin
 proof:=hag_private.gmail_admin_proof();
 if auth.uid() is null or proof is null or (proof->>'actor')::uuid is distinct from auth.uid() then raise exception 'Fresh administrator verification required' using errcode='42501';end if;
 actor:=auth.uid();
 if p_action is null or p_action not in ('snapshot','save-sponsor','add-invoice','mark-sent','add-payment','mark-deposited','save-budget') or p_event is null or p_data is null or jsonb_typeof(p_data)<>'object' or length(p_data::text)>12000 then raise exception 'Invalid request' using errcode='22023';end if;
 -- One event lock makes invoice and installment balances atomic and keeps snapshots coherent.
 perform 1 from hag_private.gm_events where id=p_event for update;
 if not found then raise exception 'Event unavailable' using errcode='22023';end if;
 if p_action='snapshot' then
  if p_data<>'{}'::jsonb then raise exception 'Unexpected arguments' using errcode='22023';end if;
  if (select count(*) from hag_private.gm_sponsors where event_id=p_event)>500 or (select count(*) from hag_private.gm_invoices where event_id=p_event)>2000 or (select count(*) from hag_private.gm_payments where event_id=p_event)>4000 or (select count(*) from hag_private.gm_budget_lines where event_id=p_event)>1000 then raise exception 'Ledger capacity exceeded';end if;
  return jsonb_build_object('ok',true,'version',1,'event',p_event,'today',day,
   'sponsors',(select coalesce(jsonb_agg(to_jsonb(s) order by lower(s.name),s.id),'[]') from hag_private.gm_sponsors s where event_id=p_event),
   'invoices',(select coalesce(jsonb_agg(to_jsonb(i) order by i.due_on,i.id),'[]') from hag_private.gm_invoices i where event_id=p_event),
   'payments',(select coalesce(jsonb_agg(to_jsonb(p)-'recorded_by' order by p.received_on,p.id),'[]') from hag_private.gm_payments p where event_id=p_event),
   'budget',(select coalesce(jsonb_agg(to_jsonb(b) order by b.category,b.label,b.id),'[]') from hag_private.gm_budget_lines b where event_id=p_event));
 end if;
 rid:=(p_data->>'id')::uuid;
 if rid is null or p_data->'confirm' is distinct from 'true'::jsonb then raise exception 'Explicit record confirmation required' using errcode='22023';end if;
 if p_action='save-sponsor' then
  expected:=(p_data->>'revision')::bigint;cash:=(p_data->>'cash_cents')::bigint;ink:=(p_data->>'in_kind_cents')::bigint;
  select to_jsonb(s) into oldrow from hag_private.gm_sponsors s where id=rid and event_id=p_event;
  if (oldrow is null and expected is distinct from 0) or (oldrow is not null and expected is distinct from (oldrow->>'revision')::bigint) then return jsonb_build_object('ok',false,'reason','changed');end if;
  if (select coalesce(sum(amount_cents),0) from hag_private.gm_invoices where sponsor_id=rid and event_id=p_event)>cash or (p_data->>'state'<>'confirmed' and exists(select 1 from hag_private.gm_invoices where sponsor_id=rid and event_id=p_event)) then raise exception 'Existing invoices require confirmed cash commitment' using errcode='22023';end if;
  if oldrow is null then
   if (select count(*) from hag_private.gm_sponsors where event_id=p_event)>=500 then raise exception 'Ledger capacity exceeded';end if;
   insert into hag_private.gm_sponsors(id,event_id,name,contact_name,email,phone,billing_address,kind,state,cash_cents,in_kind_cents,follow_up,notes)
   values(rid,p_event,btrim(p_data->>'name'),coalesce(p_data->>'contact_name',''),coalesce(p_data->>'email',''),coalesce(p_data->>'phone',''),coalesce(p_data->>'billing_address',''),p_data->>'kind',p_data->>'state',cash,ink,(p_data->>'follow_up')::date,coalesce(p_data->>'notes',''));
  else
   update hag_private.gm_sponsors set name=btrim(p_data->>'name'),contact_name=coalesce(p_data->>'contact_name',''),email=coalesce(p_data->>'email',''),phone=coalesce(p_data->>'phone',''),billing_address=coalesce(p_data->>'billing_address',''),kind=p_data->>'kind',state=p_data->>'state',cash_cents=cash,in_kind_cents=ink,follow_up=(p_data->>'follow_up')::date,notes=coalesce(p_data->>'notes',''),revision=revision+1 where id=rid and event_id=p_event;
  end if;
  select to_jsonb(s) into newrow from hag_private.gm_sponsors s where id=rid and event_id=p_event;
 elsif p_action='add-invoice' then
  sid:=(p_data->>'sponsor_id')::uuid;amount:=(p_data->>'amount_cents')::bigint;due:=(p_data->>'due_on')::date;
  if (select count(*) from hag_private.gm_invoices where event_id=p_event)>=2000 then raise exception 'Ledger capacity exceeded';end if;
  select cash_cents into cash from hag_private.gm_sponsors where id=sid and event_id=p_event and state='confirmed';
  if cash is null or amount is null or amount<1 or (select coalesce(sum(amount_cents),0) from hag_private.gm_invoices where event_id=p_event and sponsor_id=sid)+amount>cash then raise exception 'Invoice exceeds confirmed cash commitment' using errcode='22023';end if;
  insert into hag_private.gm_invoices(id,event_id,sponsor_id,invoice_no,amount_cents,due_on) values(rid,p_event,sid,btrim(p_data->>'invoice_no'),amount,due);
  select to_jsonb(i) into newrow from hag_private.gm_invoices i where id=rid and event_id=p_event;
 elsif p_action='mark-sent' then
  sent:=(p_data->>'sent_on')::date;
  if sent is null or sent>day then raise exception 'Invalid sent date' using errcode='22023';end if;
  select to_jsonb(i) into oldrow from hag_private.gm_invoices i where id=rid and event_id=p_event and sent_on is null;
  if oldrow is null then return jsonb_build_object('ok',false,'reason','changed');end if;
  update hag_private.gm_invoices set sent_on=sent where id=rid and event_id=p_event;
  select to_jsonb(i) into newrow from hag_private.gm_invoices i where id=rid and event_id=p_event;
 elsif p_action='add-payment' then
  sid:=(p_data->>'invoice_id')::uuid;amount:=(p_data->>'amount_cents')::bigint;received:=(p_data->>'received_on')::date;deposited:=(p_data->>'deposited_on')::date;
  if (select count(*) from hag_private.gm_payments where event_id=p_event)>=4000 then raise exception 'Ledger capacity exceeded';end if;
  select amount_cents into cash from hag_private.gm_invoices where id=sid and event_id=p_event;
  if cash is null or amount is null or amount<1 or received is null or received>day or deposited>day or (select coalesce(sum(amount_cents),0) from hag_private.gm_payments where event_id=p_event and invoice_id=sid)+amount>cash then raise exception 'Invalid payment or invoice balance exceeded' using errcode='22023';end if;
  insert into hag_private.gm_payments(id,event_id,invoice_id,amount_cents,received_on,deposited_on,reference,recorded_by) values(rid,p_event,sid,amount,received,deposited,coalesce(p_data->>'reference',''),actor);
  select to_jsonb(p) into newrow from hag_private.gm_payments p where id=rid and event_id=p_event;
 elsif p_action='mark-deposited' then
  deposited:=(p_data->>'deposited_on')::date;
  if deposited is null or deposited>day then raise exception 'Invalid deposit date' using errcode='22023';end if;
  select to_jsonb(p) into oldrow from hag_private.gm_payments p where id=rid and event_id=p_event and deposited_on is null;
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

alter table hag_private.gm_invoices drop constraint gm_schedule_amount_check;
alter table hag_private.gm_invoices alter column due_on set not null;
alter table hag_private.gm_invoices drop column schedule;
alter table hag_private.gm_sponsors drop constraint gm_commitment_total_cap;
alter table hag_private.gm_sponsors drop column unallocated_cents;
alter table hag_private.gm_payments drop constraint gm_payment_receipt_date_guard;
alter table hag_private.gm_payments drop constraint gm_payment_deposit_date_guard;
alter table hag_private.gm_payments alter column received_on set not null;
alter table hag_private.gm_payments drop column receipt_evidence;
drop function hag_private.gm_schedule_valid(bigint,date,jsonb);
commit;

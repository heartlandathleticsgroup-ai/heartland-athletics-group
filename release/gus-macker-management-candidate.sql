begin;
-- Event bookkeeping only; no payment initiation, messaging, CMS or consent operations.
create table hag_private.gm_events(id uuid primary key,label text not null,starts_on date not null,ends_on date not null check(ends_on>=starts_on));
insert into hag_private.gm_events values('20270000-0000-4000-8000-000000000001','Gus Macker Quincy 2027','2027-05-29','2027-05-30');
create table hag_private.gm_sponsors(
 id uuid primary key,event_id uuid not null references hag_private.gm_events(id),
 name text not null check(length(btrim(name)) between 1 and 150),contact_name text not null check(length(contact_name)<=150),email text not null check(length(email)<=254),phone text not null check(length(phone)<=60),billing_address text not null check(length(billing_address)<=500),
 kind text not null check(kind in ('sponsor','grant')),state text not null check(state in ('pending','confirmed','declined')),
 cash_cents bigint not null check(cash_cents between 0 and 1000000000),in_kind_cents bigint not null check(in_kind_cents between 0 and 1000000000),follow_up date,notes text not null check(length(notes)<=1000),revision bigint not null default 1 check(revision>0),unique(event_id,id));
create unique index gm_sponsor_name on hag_private.gm_sponsors(event_id,lower(btrim(name)));
create table hag_private.gm_invoices(
 id uuid primary key,event_id uuid not null,sponsor_id uuid not null,invoice_no text not null check(length(btrim(invoice_no)) between 1 and 100),
 amount_cents bigint not null check(amount_cents between 1 and 1000000000),due_on date not null,sent_on date,
 foreign key(event_id,sponsor_id) references hag_private.gm_sponsors(event_id,id),unique(event_id,id));
create unique index gm_invoice_number on hag_private.gm_invoices(event_id,lower(btrim(invoice_no)));
create table hag_private.gm_payments(
 id uuid primary key,event_id uuid not null,invoice_id uuid not null,amount_cents bigint not null check(amount_cents between 1 and 1000000000),received_on date not null,deposited_on date check(deposited_on>=received_on),reference text not null check(length(reference)<=150),recorded_by uuid not null,recorded_at timestamptz not null default clock_timestamp(),foreign key(event_id,invoice_id) references hag_private.gm_invoices(event_id,id));
create table hag_private.gm_budget_lines(
 id uuid primary key,event_id uuid not null references hag_private.gm_events(id),label text not null check(length(btrim(label)) between 1 and 150),category text not null check(category in ('licensing','venue','equipment','marketing','insurance','staffing','other')),planned_cents bigint not null check(planned_cents between 0 and 1000000000),paid_cents bigint not null check(paid_cents between 0 and 1000000000),due_on date,revision bigint not null default 1 check(revision>0));
create table hag_private.gm_audit(
 id bigint generated always as identity primary key,event_id uuid not null references hag_private.gm_events(id),actor uuid not null,action text not null,record_id uuid not null,before_record jsonb,after_record jsonb not null,recorded_at timestamptz not null default clock_timestamp());
create index gm_invoice_sponsor on hag_private.gm_invoices(event_id,sponsor_id);
create index gm_payment_invoice on hag_private.gm_payments(event_id,invoice_id);
create index gm_budget_event on hag_private.gm_budget_lines(event_id);
create index gm_audit_event on hag_private.gm_audit(event_id,recorded_at);
do $$declare t text;r record;begin
 foreach t in array array['gm_events','gm_sponsors','gm_invoices','gm_payments','gm_budget_lines','gm_audit'] loop
  execute format('alter table hag_private.%I enable row level security',t);
  execute format('alter table hag_private.%I force row level security',t);
  execute format('revoke all on table hag_private.%I from public,anon,authenticated,service_role',t);
  for r in select rolname from pg_catalog.pg_roles where left(rolname,4)='hag_' loop execute format('revoke all on table hag_private.%I from %I',t,r.rolname);end loop;
 end loop;
end$$;
revoke all on sequence hag_private.gm_audit_id_seq from public,anon,authenticated,service_role;
create function hag_private.gm_admin(p_action text,p_event uuid,p_data jsonb default '{}'::jsonb) returns jsonb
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
create function public.hag_admin_gus_macker(p_action text,p_event uuid,p_data jsonb default '{}'::jsonb) returns jsonb
language sql security invoker set search_path='' as $$select hag_private.gm_admin(p_action,p_event,p_data)$$;
revoke all on function hag_private.gm_admin(text,uuid,jsonb),public.hag_admin_gus_macker(text,uuid,jsonb) from public,anon,authenticated,service_role;
do $$declare r record;begin for r in select rolname from pg_catalog.pg_roles where left(rolname,4)='hag_' loop
 execute format('revoke all on function hag_private.gm_admin(text,uuid,jsonb),public.hag_admin_gus_macker(text,uuid,jsonb) from %I',r.rolname);
 execute format('revoke all on sequence hag_private.gm_audit_id_seq from %I',r.rolname);
end loop;end$$;
grant execute on function hag_private.gm_admin(text,uuid,jsonb),public.hag_admin_gus_macker(text,uuid,jsonb) to authenticated;
commit;

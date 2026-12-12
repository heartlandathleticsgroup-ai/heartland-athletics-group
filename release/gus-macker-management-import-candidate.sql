begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
-- Dormant by default; explicit out-of-band authorization for one actor, one digest, one batch, one event.
create table hag_private.gm_import_gate(
 event_id uuid primary key references hag_private.gm_events(id),
 enabled boolean not null default false,actor uuid,batch_id uuid,request_hash text,expires_at timestamptz,
 check(not enabled or (actor is not null and batch_id is not null and request_hash is not null and request_hash ~ '^[a-f0-9]{64}$' and expires_at is not null)));
create table hag_private.gm_import_receipts(
 event_id uuid not null references hag_private.gm_events(id),batch_id uuid not null,actor uuid not null,
 request_hash text not null check(request_hash ~ '^[a-f0-9]{64}$'),record_count integer not null check(record_count between 1 and 50),
 result jsonb not null,committed_at timestamptz not null default clock_timestamp(),primary key(event_id,batch_id));
create table hag_private.gm_import_authorizations(
 event_id uuid not null references hag_private.gm_events(id),batch_id uuid not null,actor uuid not null,
 request_hash text not null check(request_hash ~ '^[a-f0-9]{64}$'),authorized_at timestamptz not null,expires_at timestamptz not null,
 operator_role text not null,primary key(event_id,batch_id),check(expires_at>authorized_at and expires_at<=authorized_at+interval '5 minutes'));
do $$declare t text;r record;begin
 foreach t in array array['gm_import_gate','gm_import_receipts','gm_import_authorizations'] loop
 execute format('alter table hag_private.%I enable row level security',t);
 execute format('alter table hag_private.%I force row level security',t);
 execute format('revoke all on table hag_private.%I from public,anon,authenticated,service_role',t);
 for r in select rolname from pg_roles where left(rolname,4)='hag_' loop execute format('revoke all on table hag_private.%I from %I',t,r.rolname);end loop;
 end loop;
end$$;
-- No enabled gate row is seeded. The existing administrator ledger RPC remains untouched.
create function hag_private.gm_import_hash(v jsonb) returns text language sql immutable set search_path='' as $$
 select encode(sha256(convert_to(v::text,'UTF8')),'hex')
$$;
create function hag_private.gm_import_totals(s jsonb) returns jsonb language sql immutable set search_path='' as $$
 with sp as (select coalesce(sum((r->>'cash_cents')::bigint),0) cash,coalesce(sum((r->>'in_kind_cents')::bigint),0) ink,coalesce(sum((r->>'unallocated_cents')::bigint),0) unallocated from jsonb_array_elements(s->'sponsors') r where r->>'state'='confirmed'),
 inv as (select coalesce(sum((r->>'amount_cents')::bigint),0) invoice from jsonb_array_elements(s->'invoices') r),
 pay as (select coalesce(sum((r->>'amount_cents')::bigint),0) receipt,coalesce(sum((r->>'amount_cents')::bigint) filter(where r->>'deposited_on' is not null),0) deposits from jsonb_array_elements(s->'payments') r),
 bud as (select coalesce(sum((r->>'planned_cents')::bigint),0) planned,coalesce(sum((r->>'paid_cents')::bigint),0) paid from jsonb_array_elements(s->'budget') r)
 select jsonb_build_object('cash',cash,'inKind',ink,'unallocated',unallocated,'invoice',invoice,'receipt',receipt,'outstanding',invoice-receipt,'unbilled',cash-invoice,'datedDeposits',deposits,'planned',planned,'paid',paid) from sp,inv,pay,bud
$$;
-- Normalize only supported insert fields; no updates, implicit defaults for dates, or arbitrary dispatch.
create function hag_private.gm_import_record(t text,r jsonb,e uuid) returns jsonb language plpgsql immutable set search_path='' as $$
declare fields text[]; k text; v jsonb; outrow jsonb:='{}'; required text[]; nums text[]; dates text[];
begin
 if jsonb_typeof(r) is distinct from 'object' or r->>'event_id' is distinct from e::text or jsonb_typeof(r->'id') is distinct from 'string' or (r->>'id') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then raise exception 'Invalid import identity' using errcode='22023';end if;
 case t
 when 'sponsors' then fields:=array['name','kind','state','cash_cents','in_kind_cents','unallocated_cents','contact_name','email','phone','billing_address','follow_up','notes','revision'];required:=array['name','kind','state','cash_cents','in_kind_cents','revision'];nums:=array['cash_cents','in_kind_cents','unallocated_cents','revision'];dates:=array['follow_up'];
 when 'invoices' then fields:=array['sponsor_id','invoice_no','amount_cents','due_on','schedule','sent_on'];required:=array['sponsor_id','invoice_no','amount_cents','due_on'];nums:=array['amount_cents'];dates:=array['due_on','sent_on'];
 when 'payments' then fields:=array['invoice_id','amount_cents','received_on','deposited_on','reference','receipt_evidence'];required:=array['invoice_id','amount_cents','received_on','deposited_on','reference'];nums:=array['amount_cents'];dates:=array['received_on','deposited_on'];
 when 'budget' then fields:=array['label','category','planned_cents','paid_cents','due_on','revision'];required:=array['label','category','planned_cents','paid_cents','revision'];nums:=array['planned_cents','paid_cents','revision'];dates:=array['due_on'];
 else raise exception 'Unsupported record type' using errcode='22023';end case;
 if not r ?& required or exists(select 1 from jsonb_object_keys(r) x(key) where key not in ('id','event_id') and not key=any(fields)) then raise exception 'Unexpected import fields' using errcode='22023';end if;
 foreach k in array fields loop
  v:=r->k;
  if k=any(nums) then
   if k='unallocated_cents' and v is null then v:='0'::jsonb;end if;
   if jsonb_typeof(v) is distinct from 'number' or v::text !~ '^(0|[1-9][0-9]{0,9})$' or (v::text)::bigint>1000000000 then raise exception 'Invalid integer cents or revision' using errcode='22023';end if;
  elsif k=any(dates) then
   if v is null then v:='null'::jsonb;end if;
   if v<>'null'::jsonb and (jsonb_typeof(v)<>'string' or (v#>>'{}') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or not isfinite((v#>>'{}')::date)) then raise exception 'Invalid date' using errcode='22023';end if;
  elsif k='schedule' then
   if v is null then v:='[]'::jsonb;end if;
   if jsonb_typeof(v)<>'array' then raise exception 'Invalid schedule' using errcode='22023';end if;
  else
   if v is null or v='null'::jsonb then v:='""'::jsonb;end if;
   if jsonb_typeof(v)<>'string' then raise exception 'Invalid string field' using errcode='22023';end if;
   if k in ('name','invoice_no','label') and (v#>>'{}')<>btrim(v#>>'{}') then raise exception 'Noncanonical record label' using errcode='22023';end if;
  end if;
  outrow:=outrow||jsonb_build_object(k,v);
 end loop;
 if t in ('sponsors','budget') and outrow->'revision'<>'0'::jsonb or t='invoices' and outrow->'sent_on'<>'null'::jsonb or t='payments' and length(btrim(outrow->>'reference')) not between 1 and 150 then raise exception 'Insert-only review required' using errcode='22023';end if;
 return outrow||jsonb_build_object('id',r->'id','event_id',e);
end$$;
-- Owner-controlled provisioning: no public wrapper, no browser/API grants.
-- Only after separate explicit approval of the exact genuine prepare digest.
create function hag_private.gm_import_authorize(e uuid,u uuid,b uuid,h text,ttl integer) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare now_at timestamptz:=clock_timestamp(); expires timestamptz; g hag_private.gm_import_gate%rowtype;
begin
 if e is null or u is null or b is null or h is null or h !~ '^[a-f0-9]{64}$' or ttl is null or ttl not between 30 and 300 then raise exception 'Invalid authorization scope' using errcode='22023';end if;
 perform 1 from hag_private.gm_events where id=e for update;if not found then raise exception 'Event unavailable' using errcode='22023';end if;
 select * into g from hag_private.gm_import_gate where event_id=e for update;
 if g.enabled and g.expires_at>clock_timestamp() then raise exception 'An authorization is already active' using errcode='55000';end if;
 if exists(select 1 from hag_private.gm_import_receipts where event_id=e and batch_id=b) or exists(select 1 from hag_private.gm_import_authorizations where event_id=e and batch_id=b) then raise exception 'Batch already authorized; use fresh review and identity' using errcode='22023';end if;
 now_at:=clock_timestamp();expires:=now_at+make_interval(secs=>ttl);
 insert into hag_private.gm_import_authorizations values(e,b,u,h,now_at,expires,current_user);
 insert into hag_private.gm_import_gate(event_id,enabled,actor,batch_id,request_hash,expires_at) values(e,true,u,b,h,expires)
 on conflict(event_id) do update set enabled=true,actor=excluded.actor,batch_id=excluded.batch_id,request_hash=excluded.request_hash,expires_at=excluded.expires_at;
 return jsonb_build_object('ok',true,'batch_id',b,'request_hash',h,'expires_at',expires);
end$$;
-- Emergency revocation is also owner-only, scoped to the exact pending authorization.
create function hag_private.gm_import_revoke(e uuid,b uuid,h text) returns boolean
language plpgsql security invoker set search_path='' as $$
begin
 perform 1 from hag_private.gm_events where id=e for update;
 if not found then return false;end if;
 update hag_private.gm_import_gate set enabled=false where event_id=e and batch_id=b and request_hash=h and enabled;
 return found;
end$$;
-- Read-only complete projected insert validation. No sequence calls, ledger writes or audit side effects.
create function hag_private.gm_import_validate(e uuid,rows jsonb,projected jsonb,day date) returns void
language plpgsql set search_path='' as $$
declare t text;r jsonb;rid uuid;parent jsonb;a bigint;received date;deposited date;limit_n integer;
begin
 foreach t in array array['sponsors','invoices','payments','budget'] loop
  limit_n:=case t when 'sponsors' then 500 when 'invoices' then 2000 when 'payments' then 4000 else 1000 end;
  if jsonb_array_length(projected->t)>limit_n then raise exception 'Ledger capacity exceeded' using errcode='22023';end if;
  for r in select value from jsonb_array_elements(rows->t) loop
   rid:=(r->>'id')::uuid;
   -- Existing IDs are globally unique within each table, not just the event.
   if (t='sponsors' and exists(select 1 from hag_private.gm_sponsors where id=rid)) or (t='invoices' and exists(select 1 from hag_private.gm_invoices where id=rid)) or (t='payments' and exists(select 1 from hag_private.gm_payments where id=rid)) or (t='budget' and exists(select 1 from hag_private.gm_budget_lines where id=rid)) then raise exception 'Record identifier collision' using errcode='22023';end if;
   if t='sponsors' then
    if length(btrim(r->>'name')) not between 1 and 150 or length(r->>'contact_name')>150 or length(r->>'email')>254 or length(r->>'phone')>60 or length(r->>'billing_address')>500 or length(r->>'notes')>1000 or r->>'kind' not in ('sponsor','grant') or r->>'state' not in ('pending','confirmed','declined') or (r->>'cash_cents')::bigint+(r->>'in_kind_cents')::bigint+(r->>'unallocated_cents')::bigint>1000000000 then raise exception 'Invalid sponsor constraints' using errcode='22023';end if;
    if (select count(*) from jsonb_array_elements(projected->t) q where lower(btrim(q->>'name'))=lower(btrim(r->>'name')))>1 then raise exception 'Duplicate sponsor name' using errcode='22023';end if;
   elsif t='invoices' then
    a:=(r->>'amount_cents')::bigint;
    select q into parent from jsonb_array_elements(projected->'sponsors') q where q->>'id'=r->>'sponsor_id';
    if parent is null or parent->>'state'<>'confirmed' or a<1 or length(btrim(r->>'invoice_no')) not between 1 and 100 or not hag_private.gm_schedule_valid(a,(r->>'due_on')::date,r->'schedule') or (select coalesce(sum((q->>'amount_cents')::bigint),0) from jsonb_array_elements(projected->t) q where q->>'sponsor_id'=r->>'sponsor_id')>(parent->>'cash_cents')::bigint then raise exception 'Invalid invoice parent, schedule or cash cap' using errcode='22023';end if;
    if (select count(*) from jsonb_array_elements(projected->t) q where lower(btrim(q->>'invoice_no'))=lower(btrim(r->>'invoice_no')))>1 then raise exception 'Duplicate invoice number' using errcode='22023';end if;
   elsif t='payments' then
    a:=(r->>'amount_cents')::bigint;received:=(r->>'received_on')::date;deposited:=(r->>'deposited_on')::date;
    select q into parent from jsonb_array_elements(projected->'invoices') q where q->>'id'=r->>'invoice_id';
    if parent is null or a<1 or received>day or deposited>day or length(r->>'reference')>150 or length(r->>'receipt_evidence')>200 or (received is null and (deposited is not null or length(btrim(r->>'receipt_evidence')) not between 1 and 200)) or (deposited is not null and deposited<received) or (select coalesce(sum((q->>'amount_cents')::bigint),0) from jsonb_array_elements(projected->t) q where q->>'invoice_id'=r->>'invoice_id')>(parent->>'amount_cents')::bigint then raise exception 'Invalid payment, date or invoice cap' using errcode='22023';end if;
    if exists(select 1 from jsonb_array_elements(projected->t) q where q->>'id'<>r->>'id' and q->>'invoice_id'=r->>'invoice_id' and (lower(btrim(q->>'reference'))=lower(btrim(r->>'reference')) or (q->>'amount_cents')::bigint=a and (q->>'received_on' is null or received is null or (q->>'received_on')::date=received))) then raise exception 'Possible duplicate receipt' using errcode='22023';end if;
   else
    if length(btrim(r->>'label')) not between 1 and 150 or r->>'category' not in ('licensing','venue','equipment','marketing','insurance','staffing','other') then raise exception 'Invalid expense constraints' using errcode='22023';end if;
   end if;
  end loop;
 end loop;
end$$;
create function hag_private.gm_import(p_action text,p_event uuid,p_data jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare proof jsonb;actor_id uuid;bid uuid;request jsonb;digest text;gate hag_private.gm_import_gate%rowtype; prior hag_private.gm_import_receipts%rowtype;
 before_s jsonb;after_s jsonb;projected jsonb;rows jsonb:='{}';t text;r jsonb;n jsonb;record_id uuid;seen uuid[]:='{}';cnt integer:=0;act text;reply jsonb;expected_row jsonb;actual_row jsonb;result jsonb;audit_before bigint;audit_after bigint;
begin
 proof:=hag_private.gmail_admin_proof();actor_id:=auth.uid();
 if actor_id is null or proof is null or (proof->>'actor')::uuid is distinct from actor_id then raise exception 'Fresh administrator verification required' using errcode='42501';end if;
 if p_action is null or p_action not in ('status','prepare','commit') or p_event is null or jsonb_typeof(p_data) is distinct from 'object' or octet_length(p_data::text)>100000 then raise exception 'Invalid import request' using errcode='22023';end if;
 bid:=(p_data->>'batch_id')::uuid;
 if bid is null then raise exception 'Batch identity required' using errcode='22023';end if;
 perform 1 from hag_private.gm_events where id=p_event for update;if not found then raise exception 'Event unavailable' using errcode='22023';end if;
 proof:=hag_private.gmail_admin_proof();
 if auth.uid() is distinct from actor_id or proof is null or (proof->>'actor')::uuid is distinct from actor_id then raise exception 'Fresh administrator verification required after lock' using errcode='42501';end if;
 select * into prior from hag_private.gm_import_receipts where event_id=p_event and batch_id=bid;
 if p_action='status' then
  if p_data<>jsonb_build_object('batch_id',bid) then raise exception 'Invalid status request' using errcode='22023';end if;
  if prior.batch_id is not null and prior.actor is distinct from actor_id then raise exception 'Batch unavailable' using errcode='42501';end if;
  return jsonb_build_object('ok',true,'state',case when prior.batch_id is null then 'not-committed' else 'committed' end,'receipt',prior.result);
 end if;
 if exists(select 1 from jsonb_object_keys(p_data) x(key) where key not in ('batch_id','baseline','records','expected_totals','confirmation')) or jsonb_typeof(p_data->'records') is distinct from 'object' or jsonb_typeof(p_data->'expected_totals') is distinct from 'object' then raise exception 'Invalid batch fields' using errcode='22023';end if;
 if p_action='prepare' and p_data ? 'confirmation' or p_action='commit' and p_data->>'confirmation' is distinct from 'IMPORT APPROVED FINANCIAL RECORDS' then raise exception 'Explicit import confirmation required' using errcode='22023';end if;
 if exists(select 1 from jsonb_object_keys(p_data->'records') x(key) where key not in ('sponsors','invoices','payments','budget')) then raise exception 'Invalid record group' using errcode='22023';end if;
 foreach t in array array['sponsors','invoices','payments','budget'] loop
  if jsonb_typeof(p_data->'records'->t) is distinct from 'array' then raise exception 'Missing record group' using errcode='22023';end if;
  rows:=jsonb_set(rows,array[t],'[]'::jsonb,true);
  for r in select value from jsonb_array_elements(p_data->'records'->t) loop
   n:=hag_private.gm_import_record(t,r,p_event);record_id:=(n->>'id')::uuid;cnt:=cnt+1;
   if cnt>50 or record_id=any(seen) then raise exception 'Duplicate identity or batch capacity exceeded' using errcode='22023';end if;
   seen:=array_append(seen,record_id);rows:=jsonb_set(rows,array[t],(rows->t)||jsonb_build_array(n));
  end loop;
 end loop;
 if cnt=0 then raise exception 'Empty import batch' using errcode='22023';end if;
 request:=jsonb_build_object('event',p_event,'actor',actor_id,'batch_id',bid,'baseline',p_data->'baseline','records',rows,'expected_totals',p_data->'expected_totals');
 digest:=hag_private.gm_import_hash(request);
 if prior.batch_id is not null then
  if prior.actor is distinct from actor_id or prior.request_hash<>digest then raise exception 'Batch identity conflict' using errcode='22023';end if;
  return prior.result||jsonb_build_object('replayed',true);
 end if;
 before_s:=hag_private.gm_admin('snapshot',p_event,'{}');
 if before_s->>'finance_schema'<>'3' then raise exception 'Ledger schema changed' using errcode='55000';end if;
 -- The baseline is the exact snapshot reviewed by the caller. JSONB equality avoids client hash formatting ambiguity.
 if p_data->'baseline' is distinct from before_s then raise exception 'Ledger changed; repeat review' using errcode='40001';end if;
 projected:=before_s;
 foreach t in array array['sponsors','invoices','payments','budget'] loop
  for n in select value from jsonb_array_elements(rows->t) loop
   if exists(select 1 from jsonb_array_elements(before_s->t) q where q->>'id'=n->>'id') then raise exception 'Existing record; repeat review' using errcode='22023';end if;
   if t='budget' and exists(select 1 from jsonb_array_elements(projected->t) q where lower(btrim(q->>'label'))=lower(btrim(n->>'label')) and q->>'category'=n->>'category') then raise exception 'Possible duplicate expense' using errcode='22023';end if;
   projected:=jsonb_set(projected,array[t],(projected->t)||jsonb_build_array(n));
  end loop;
 end loop;
 perform hag_private.gm_import_validate(p_event,rows,projected,(before_s->>'today')::date);
 if hag_private.gm_import_totals(projected) is distinct from p_data->'expected_totals' then raise exception 'Projected totals mismatch' using errcode='22023';end if;
 if p_action='prepare' then return jsonb_build_object('ok',true,'state','prepared','batch_id',bid,'request_hash',digest,'record_count',cnt,'totals',p_data->'expected_totals');end if;
 select * into gate from hag_private.gm_import_gate where event_id=p_event for update;
 if gate.enabled is distinct from true or gate.actor is distinct from actor_id or gate.batch_id is distinct from bid or gate.request_hash is distinct from digest or gate.expires_at<=clock_timestamp() or not exists(select 1 from hag_private.gm_import_authorizations a where a.event_id=p_event and a.batch_id=bid and a.actor=actor_id and a.request_hash=digest and a.expires_at=gate.expires_at) then raise exception 'Import authorization unavailable' using errcode='42501';end if;
 select count(*) into audit_before from hag_private.gm_audit where event_id=p_event;
 -- Reuse accepted, audited inserts and event lock; any error aborts the entire transaction.
 foreach t in array array['sponsors','invoices','payments','budget'] loop
  for n in select value from jsonb_array_elements(rows->t) loop
   act:=case t when 'sponsors' then 'save-sponsor' when 'invoices' then 'add-invoice' when 'payments' then case when n->>'received_on' is null then 'add-undated-payment' else 'add-payment' end else 'save-budget' end;
   reply:=hag_private.gm_admin(act,p_event,(n-'event_id')||jsonb_build_object('confirm',true));
   if reply->'ok' is distinct from 'true'::jsonb or reply->>'id' is distinct from n->>'id' then raise exception 'Import insert not confirmed' using errcode='55000';end if;
  end loop;
 end loop;
 after_s:=hag_private.gm_admin('snapshot',p_event,'{}');
 foreach t in array array['sponsors','invoices','payments','budget'] loop
  if jsonb_array_length(after_s->t)<>jsonb_array_length(projected->t) then raise exception 'Record count mismatch' using errcode='55000';end if;
  for r in select value from jsonb_array_elements(before_s->t) loop
   if not exists(select 1 from jsonb_array_elements(after_s->t) q where q=r) then raise exception 'Existing record changed' using errcode='55000';end if;
  end loop;
  for n in select value from jsonb_array_elements(rows->t) loop
   expected_row:=case when t in ('sponsors','budget') then n||jsonb_build_object('revision',1) else n end;
   select q into actual_row from jsonb_array_elements(after_s->t) q where q->>'id'=n->>'id';
   if actual_row is null or exists(select 1 from jsonb_each(expected_row) x(key,value) where actual_row->x.key is distinct from x.value) then raise exception 'Record reconciliation mismatch' using errcode='55000';end if;
   if not exists(select 1 from hag_private.gm_audit a where a.event_id=p_event and a.actor=actor_id and a.record_id=(n->>'id')::uuid and a.before_record is null and a.action=case t when 'sponsors' then 'save-sponsor' when 'invoices' then 'add-invoice' when 'payments' then case when n->>'received_on' is null then 'add-undated-payment' else 'add-payment' end else 'save-budget' end and not exists(select 1 from jsonb_each(expected_row) x(key,value) where a.after_record->x.key is distinct from x.value)) then raise exception 'Audit record missing' using errcode='55000';end if;
  end loop;
 end loop;
 select count(*) into audit_after from hag_private.gm_audit where event_id=p_event;
 if audit_after-audit_before<>cnt then raise exception 'Audit count mismatch' using errcode='55000';end if;
 if hag_private.gm_import_totals(after_s) is distinct from p_data->'expected_totals' then raise exception 'Final totals mismatch' using errcode='55000';end if;
 result:=jsonb_build_object('ok',true,'state','committed','batch_id',bid,'request_hash',digest,'record_count',cnt,'totals',hag_private.gm_import_totals(after_s));
 insert into hag_private.gm_import_receipts(event_id,batch_id,actor,request_hash,record_count,result) values(p_event,bid,actor_id,digest,cnt,result);
 update hag_private.gm_import_gate set enabled=false where event_id=p_event;
 return result;
end$$;
create function public.hag_admin_gm_import(p_action text,p_event uuid,p_data jsonb) returns jsonb language sql security invoker set search_path='' as $$
 select hag_private.gm_import(p_action,p_event,p_data)
$$;
do $$declare signature text;r record;begin
 foreach signature in array array['hag_private.gm_import_revoke(uuid,uuid,text)','hag_private.gm_import_authorize(uuid,uuid,uuid,text,integer)','hag_private.gm_import_validate(uuid,jsonb,jsonb,date)','hag_private.gm_import_hash(jsonb)','hag_private.gm_import_totals(jsonb)','hag_private.gm_import_record(text,jsonb,uuid)','hag_private.gm_import(text,uuid,jsonb)','public.hag_admin_gm_import(text,uuid,jsonb)'] loop
 execute 'revoke all on function '||signature||' from public,anon,authenticated,service_role';
 for r in select rolname from pg_roles where left(rolname,4)='hag_' loop execute format('revoke all on function %s from %I',signature,r.rolname);end loop;
 end loop;
end$$;
grant execute on function hag_private.gm_import(text,uuid,jsonb),public.hag_admin_gm_import(text,uuid,jsonb) to authenticated;
commit;

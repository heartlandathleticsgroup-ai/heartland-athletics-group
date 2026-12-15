-- TEST ONLY: disposable PostgreSQL; no transport, provider, credential or production changes.
create role authenticator nologin;
create role authenticated nologin;
grant authenticated to authenticator;
create schema auth;
create schema hag_private;
create schema fixture;
create table auth.users(id uuid primary key,email_confirmed_at timestamptz,is_anonymous boolean,banned_until timestamptz);
create table auth.sessions(id uuid primary key,user_id uuid,not_after timestamptz);
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('fixture.uid',true),'')::uuid$$;
create function auth.jwt() returns jsonb language sql stable as $$select jsonb_build_object('session_id',current_setting('fixture.sid',true))$$;
create table hag_private.sms_fixed_rpc_gate(singleton boolean,machine_enabled boolean);
create table hag_private.sms_native_machine_lanes(lane text,user_id uuid,enabled boolean);
create table hag_private.hag_staff(user_id uuid);
create table hag_private.sms_fixed_slots(lane text primary key,issued_at timestamptz,consumed_at timestamptz);
create table hag_private.sms_native_machine_nonces(lane text,nonce uuid,expires_at timestamptz,primary key(lane,nonce));
create table hag_private.hag_contact_methods(id uuid primary key,destination text);
create table hag_private.sms_cycle_ack(ticket uuid primary key,method_id uuid,state text,started_at timestamptz,provider_sid text,delivery_status text,finished_at timestamptz,review_required boolean default false);
create table hag_private.sms_cycle_budget_reservations(ticket uuid primary key,segments int);
create table hag_private.sms_practical_attempts(ticket uuid primary key,lane text,method_id uuid,outcome text,provider_sid text,error_code text,finished_at timestamptz);
create table hag_private.sms_confirmation_outbox(provider_sid text);
create table hag_private.campaign_delivery_queue(channel text,receipt text);
create table fixture.blocked(method_id uuid primary key);
create function hag_private.campaign_block_sms(uuid,text) returns void language sql as $$insert into fixture.blocked values($1) on conflict do nothing$$;
create function hag_private.sms_finish_reconcile(uuid,text,text) returns boolean language sql as $$select false$$;
-- Synthetic approval/claim record; not an actual owner approval or a live claim API.
create table fixture.scope(id int primary key,method_id uuid,machine_id uuid,ticket uuid unique,expires_at timestamptz,consumed_at timestamptz);
create table fixture.budget(remaining int check(remaining between 0 and 2));
-- Hosted hash 0b7f0c3c2505128924b7b89eb145a92f
CREATE OR REPLACE FUNCTION hag_private.sms_cycle_finish(p_ticket uuid, p_outcome text, p_sid text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare q hag_private.sms_cycle_ack; dest text;
begin
 if p_outcome is null or p_outcome not in ('accepted','held','provider-blocked') or (p_outcome='accepted' and (p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$')) or (p_outcome<>'accepted' and p_sid is not null) then return false;end if;
 select m.destination into dest from hag_private.sms_cycle_ack a join hag_private.hag_contact_methods m on m.id=a.method_id where a.ticket=p_ticket;
 if dest is null then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||dest,0));
 select * into q from hag_private.sms_cycle_ack where ticket=p_ticket for update;
 if q.state='accepted' then return p_outcome='accepted' and q.provider_sid=p_sid;end if;
 if q.state not in ('started','held') or q.started_at is null or not exists(select 1 from hag_private.sms_cycle_budget_reservations where ticket=p_ticket) then return false;end if;
 -- Late provider opt-out remains authoritative even if a STOP has already held the attempt.
 if p_outcome='provider-blocked' then
  perform hag_private.campaign_block_sms(q.method_id,dest);
  update hag_private.sms_cycle_ack set state='held',review_required=true,finished_at=clock_timestamp() where ticket=p_ticket;return true;
 end if;
 if p_outcome='held' then
  update hag_private.sms_cycle_ack set state='held',review_required=true,finished_at=clock_timestamp() where ticket=p_ticket;return true;
 end if;
 -- Held attempts require independent review; do not silently revive them.
 if q.state<>'started' then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-provider-sid:'||p_sid,0));
 if exists(select 1 from hag_private.sms_confirmation_outbox where provider_sid=p_sid)
 or exists(select 1 from hag_private.campaign_delivery_queue where channel='sms' and receipt=p_sid)
 or exists(select 1 from hag_private.sms_cycle_ack where provider_sid=p_sid) then
  update hag_private.sms_cycle_ack set state='held',review_required=true,finished_at=clock_timestamp() where ticket=p_ticket;return false;
 end if;
 update hag_private.sms_cycle_ack set state='accepted',provider_sid=p_sid,delivery_status='accepted',finished_at=clock_timestamp() where ticket=p_ticket;
 return true;
end$function$;

-- Hosted hash 80a04dd63a0fb19c914858c80cea09f6
CREATE OR REPLACE FUNCTION hag_private.sms_native_machine_admit(p_lane text, p_op text, p_nonce uuid, p_epoch bigint, p_payload text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t timestamptz; uid uuid:=auth.uid(); sid text:=auth.jwt()->>'session_id';
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated'
 or uid is null or sid is null or sid !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
 or p_nonce is null or p_nonce::text !~ '^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$'
 or p_epoch is null or p_epoch not between 1000000000 and 9999999999 or p_payload is null or octet_length(p_payload)>8192 then return false;end if;
 if not coalesce((p_lane='inbound' and p_op='inbound') or (p_lane='receipts' and p_op='receipt') or (p_lane='ack' and p_op in ('ack-take','ack-finish')) or (p_lane='campaign' and p_op in ('campaign-take','campaign-start','campaign-finish')),false) then return false;end if;
 t:=to_timestamp(p_epoch);if t<clock_timestamp()-interval '30 seconds' or t>clock_timestamp()+interval '5 seconds' then return false;end if;
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton and machine_enabled for share;if not found then return false;end if;
 perform 1 from hag_private.sms_native_machine_lanes where lane=p_lane and user_id=uid and enabled for share;if not found then return false;end if;
 -- A machine is never an administrative/staff identity, even if mistakenly allowlisted.
 if exists(select 1 from hag_private.hag_staff where user_id=uid) then return false;end if;
 if not exists(select 1 from auth.users u join auth.sessions s on s.user_id=u.id where u.id=uid and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false) and (u.banned_until is null or u.banned_until<=now()) and s.id=sid::uuid and (s.not_after is null or s.not_after>now())) then return false;end if;
 -- Empty unsolicited worker pings cannot create replay state without a scheduled slot.
 if p_op in ('ack-take','campaign-take') and not exists(select 1 from hag_private.sms_fixed_slots where lane=p_lane and consumed_at is null and issued_at>clock_timestamp()-interval '45 seconds') then return false;end if;
 insert into hag_private.sms_native_machine_nonces values(p_lane,p_nonce,t+interval '35 seconds') on conflict do nothing;
 return found;
end$function$;

-- Hosted hash d81d8118054a99d1888c6877859bfac4
CREATE OR REPLACE FUNCTION hag_private.sms_practical_finish_rpc_core(p_ticket uuid, p_outcome text, p_sid text, p_error text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a hag_private.sms_practical_attempts;d text;ok boolean;
begin
 if p_outcome is null or p_outcome not in ('accepted','held','provider-blocked')
 or (p_outcome='accepted' and (p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$' or p_error is not null))
 or (p_outcome<>'accepted' and p_sid is not null)
 or (p_outcome='provider-blocked' and (p_error is null or p_error not in ('21610','30630')))
 or (p_outcome='held' and p_error is not null) then return false;end if;
 select cm.destination into d from hag_private.sms_practical_attempts x join hag_private.hag_contact_methods cm on cm.id=x.method_id where x.ticket=p_ticket;
 if d is null then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||d,0));
 select * into a from hag_private.sms_practical_attempts where ticket=p_ticket for update;
 if a.outcome is not null then return a.outcome=p_outcome and a.provider_sid is not distinct from p_sid and a.error_code is not distinct from p_error;end if;
 if a.lane='cycle' then ok:=hag_private.sms_cycle_finish(p_ticket,p_outcome,p_sid);
 else ok:=hag_private.sms_finish_reconcile(p_ticket,p_outcome,p_sid);end if;
 -- A late STOP may hold the prior attempt. Preserve immediate provider block
 -- evidence regardless of whether the prior state can still be finalized.
 if p_outcome='provider-blocked' and not coalesce(ok,false) then perform hag_private.campaign_block_sms(a.method_id,d);ok:=true;end if;
 if not coalesce(ok,false) then return false;end if;
 update hag_private.sms_practical_attempts set outcome=p_outcome,provider_sid=p_sid,error_code=p_error,finished_at=clock_timestamp() where ticket=p_ticket;
 return true;
end$function$;

revoke all on function hag_private.sms_native_machine_admit(text,text,uuid,bigint,text),hag_private.sms_practical_finish_rpc_core(uuid,text,text,text),hag_private.sms_cycle_finish(uuid,text,text) from public;
-- Only the disposable fixture entrypoint is executable by the synthetic authenticated role.
-- In the production design the existing ack lane remains authorized solely for settlement;
-- new delivery permission is separately fenced by a one-time scope.
create function fixture.call_ack(op text,ticket uuid,outcome text default null,sid text default null,err text default null) returns boolean
language plpgsql security definer set search_path='' as $$
declare a fixture.scope;
begin
 if op not in ('ack-take','ack-finish') then return false;end if;
 if not hag_private.sms_native_machine_admit('ack',op,gen_random_uuid(),extract(epoch from clock_timestamp())::bigint,'[]') then return false;end if;
 select s.* into a from fixture.scope s where s.ticket=call_ack.ticket and s.machine_id=auth.uid() for update;
 if not found then return false;end if;
 if op='ack-finish' then
  if a.consumed_at is null or not exists(select 1 from hag_private.sms_practical_attempts x where x.ticket=a.ticket and x.method_id=a.method_id and x.lane='cycle') then return false;end if;
  return hag_private.sms_practical_finish_rpc_core(a.ticket,outcome,sid,err);
 end if;
 if a.consumed_at is not null or a.expires_at<=clock_timestamp() or exists(select 1 from fixture.blocked b where b.method_id=a.method_id) then return false;end if;
 update hag_private.sms_fixed_slots set consumed_at=clock_timestamp() where lane='ack' and consumed_at is null and issued_at>clock_timestamp()-interval '45 seconds';
 if not found then return false;end if;
 update fixture.budget set remaining=remaining-2 where remaining>=2;
 if not found then return false;end if;
 update fixture.scope set consumed_at=clock_timestamp() where id=a.id;
 insert into hag_private.sms_cycle_ack(ticket,method_id,state,started_at) values(a.ticket,a.method_id,'started',clock_timestamp());
 insert into hag_private.sms_cycle_budget_reservations values(a.ticket,2);
 insert into hag_private.sms_practical_attempts(ticket,lane,method_id) values(a.ticket,'cycle',a.method_id);
 return true;
end$$;
revoke all on function fixture.call_ack(text,uuid,text,text,text) from public;
grant usage on schema fixture to authenticated;
grant execute on function fixture.call_ack(text,uuid,text,text,text) to authenticated;
insert into auth.users values('00000000-0000-4000-8000-000000000001',now(),false,null),('00000000-0000-4000-8000-000000000002',now(),false,null);
insert into auth.sessions values('00000000-0000-4000-8000-000000000011','00000000-0000-4000-8000-000000000001',now()+interval '1 hour'),('00000000-0000-4000-8000-000000000012','00000000-0000-4000-8000-000000000002',now()+interval '1 hour');
insert into hag_private.sms_fixed_rpc_gate values(true,true);
insert into hag_private.sms_native_machine_lanes values('ack','00000000-0000-4000-8000-000000000001',true);
insert into hag_private.sms_fixed_slots values('ack',clock_timestamp(),null);
insert into hag_private.hag_contact_methods values('00000000-0000-4000-8000-000000000021','+12175550123');
insert into fixture.scope values(1,'00000000-0000-4000-8000-000000000021','00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000031',clock_timestamp()+interval '10 minutes',null);
insert into fixture.budget values(2);
set session authorization authenticator;set role authenticated;
set fixture.uid='00000000-0000-4000-8000-000000000001';set fixture.sid='00000000-0000-4000-8000-000000000011';
do $$declare t uuid:='00000000-0000-4000-8000-000000000031';begin
 if fixture.call_ack('ack-finish',t,'held') then raise exception 'Unstarted ticket settled';end if;
 if not fixture.call_ack('ack-take',t) then raise exception 'Synthetic first claim denied';end if;
end$$;
reset role;reset session authorization;
-- Expire the delivery scope after claim, and simulate a later scheduled slot.
update fixture.scope set expires_at=clock_timestamp()-interval '1 second';
update hag_private.sms_fixed_slots set issued_at=clock_timestamp(),consumed_at=null;
set session authorization authenticator;set role authenticated;
set fixture.uid='00000000-0000-4000-8000-000000000002';set fixture.sid='00000000-0000-4000-8000-000000000012';
do $$begin if fixture.call_ack('ack-finish','00000000-0000-4000-8000-000000000031','held') then raise exception 'Wrong machine settled ticket';end if;end$$;
set fixture.uid='00000000-0000-4000-8000-000000000001';set fixture.sid='00000000-0000-4000-8000-000000000011';
do $$declare t uuid:='00000000-0000-4000-8000-000000000031';s text:='SM'||repeat('a',32);begin
 if fixture.call_ack('ack-take',t) then raise exception 'Closed scope allowed second take';end if;
 if fixture.call_ack('ack-finish',gen_random_uuid(),'accepted',s) then raise exception 'Unknown ticket accepted';end if;
 if not fixture.call_ack('ack-finish',t,'accepted',s) then raise exception 'Expired delivery scope stranded settlement';end if;
 if not fixture.call_ack('ack-finish',t,'accepted',s) then raise exception 'Exact settlement replay denied';end if;
 if fixture.call_ack('ack-finish',t,'accepted','SM'||repeat('b',32)) then raise exception 'Conflicting finish accepted';end if;
end$$;
reset role;reset session authorization;
do $$begin
 if (select count(*) from hag_private.sms_practical_attempts)<>1 or (select remaining from fixture.budget)<>0 or (select count(*) from hag_private.sms_cycle_budget_reservations)<>1 or not exists(select 1 from hag_private.sms_cycle_ack where state='accepted' and provider_sid='SM'||repeat('a',32) and delivery_status='accepted') then raise exception 'Settlement history or budget mismatch';end if;
end$$;
\echo PASS: native authenticated settlement survives closed delivery scope, no second claim, exact ticket and idempotent finish

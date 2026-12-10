-- Review-only alternative to mandatory carrier coverage lease. Do not deploy.
-- Requires audited legacy receipt compatibility + multi-cycle dispatch SQL.
begin;
create table hag_private.sms_practical_gate(singleton boolean primary key check(singleton),enabled boolean not null default false);
insert into hag_private.sms_practical_gate values(true,false);
create table hag_private.sms_practical_wakes(
 nonce uuid primary key,lane text not null default 'ack' check(lane in ('ack','campaign')),proof_hash bytea not null,issued_at timestamptz not null,expires_at timestamptz not null,consumed_at timestamptz,
 check(expires_at>issued_at and expires_at<=issued_at+interval '45 seconds'));
create table hag_private.sms_practical_attempts(
 ticket uuid primary key,lane text not null check(lane in ('legacy','cycle')),method_id uuid not null references hag_private.hag_contact_methods(id),
 wake uuid not null unique references hag_private.sms_practical_wakes(nonce),started_at timestamptz not null default clock_timestamp(),
 outcome text check(outcome in ('accepted','held','provider-blocked')),provider_sid text,error_code text,finished_at timestamptz,
 check(error_code is null or error_code in ('21610','30630')));
alter table hag_private.sms_practical_gate enable row level security;
alter table hag_private.sms_practical_wakes enable row level security;
alter table hag_private.sms_practical_attempts enable row level security;
revoke all on hag_private.sms_practical_gate,hag_private.sms_practical_wakes,hag_private.sms_practical_attempts from public,anon,authenticated,service_role,hag_sms_dispatch,hag_sms_inbound,hag_sms_intake,hag_sms_receipts;
-- Owner-only mint: at most one wake per minute. No external request here.
create function hag_private.sms_practical_issue_wake()
returns jsonb language plpgsql set search_path='' as $wake$
declare n uuid:=gen_random_uuid();p text:=encode(extensions.gen_random_bytes(32),'hex');t timestamptz:=clock_timestamp();
begin
 perform 1 from hag_private.sms_practical_gate where singleton and enabled for share;if not found then return null;end if;
 perform 1 from hag_private.sms_release_gate where singleton and enabled for share;if not found then return null;end if;
 if not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments>=2 and monthly_segments>=2) then return null;end if;
 if not exists(select 1 from hag_private.sms_confirmation_outbox q join hag_private.hag_contact_methods m on m.id=q.method_id where q.state='queued' and q.expires_at>clock_timestamp() and hag_private.sms_quiet_allowed(m.id,clock_timestamp())) and not exists(select 1 from hag_private.sms_cycle_ack a where a.state='queued' and hag_private.sms_cycle_send_eligible(a.cycle_id) and exists(select 1 from hag_private.sms_cycle_gate where singleton and enabled)) then return null;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-sms-practical-wake',0));
 if exists(select 1 from hag_private.sms_practical_wakes where lane='ack' and issued_at>t-interval '60 seconds') then return null;end if;
 insert into hag_private.sms_practical_wakes(nonce,lane,proof_hash,issued_at,expires_at) values(n,'ack',extensions.digest(p,'sha256'),t,t+interval '45 seconds');
 return jsonb_build_object('nonce',n,'proof',p);
end$wake$;
-- One committed claim/start, no separate per-message manual approval.
-- Existing atomic destination lock, consent, quiet hours, shared budget and
-- single-use start functions remain authoritative.
create function hag_private.sms_practical_take(p_nonce uuid,p_proof text)
returns jsonb language plpgsql security definer set search_path='' as $take$
declare w hag_private.sms_practical_wakes; c uuid;t uuid;m uuid;d text;l text; j jsonb;
begin
 if session_user<>'hag_sms_dispatch_login' or current_setting('role',true) is distinct from 'hag_sms_dispatch' or p_nonce is null or p_proof is null or p_proof !~ '^[a-f0-9]{64}$' then return null;end if;
 perform 1 from hag_private.sms_practical_gate where singleton and enabled for share;if not found then return null;end if;
 perform 1 from hag_private.sms_release_gate where singleton and enabled for share;if not found then return null;end if;
 select * into w from hag_private.sms_practical_wakes where nonce=p_nonce and lane='ack' for update;
 if w.nonce is null or w.consumed_at is not null or w.expires_at<=clock_timestamp() or w.proof_hash<>extensions.digest(p_proof,'sha256') then return null;end if;
 update hag_private.sms_practical_wakes set consumed_at=clock_timestamp() where nonce=p_nonce;
 -- Prefer existing queued re-consent acknowledgments, not a marketing campaign.
 if exists(select 1 from hag_private.sms_cycle_gate where singleton and enabled) then
  select a.cycle_id,a.method_id,cm.destination into c,m,d from hag_private.sms_cycle_ack a join hag_private.hag_contact_methods cm on cm.id=a.method_id
  where a.state='queued' and hag_private.sms_cycle_send_eligible(a.cycle_id) order by a.cycle_id limit 1;
 end if;
 if c is not null then
  if not hag_private.subscription_allow('sms-ack-minute','all',1,1) then return null;end if;
  l:='cycle';t:=hag_private.sms_cycle_claim(c);
  if t is null or not hag_private.sms_cycle_start(t) then return null;end if;
 else
  l:='legacy';j:=hag_private.sms_worker_claim(p_nonce,extract(epoch from clock_timestamp())::bigint);
  if j is null then return null;end if;
  t:=(j->>'ticket')::uuid;d:=j->>'destination';
  select method_id into m from hag_private.sms_confirmation_outbox where ticket=t;
  if m is null or not hag_private.sms_quiet_start(t) then return null;end if;
 end if;
 insert into hag_private.sms_practical_attempts(ticket,lane,method_id,wake) values(t,l,m,p_nonce);
 return jsonb_build_object('ticket',t,'lane',l,'destination',d);
end$take$;
create function hag_private.sms_practical_finish(p_ticket uuid,p_outcome text,p_sid text,p_error text)
returns boolean language plpgsql security definer set search_path='' as $finish$
declare a hag_private.sms_practical_attempts;d text;ok boolean;
begin
 if session_user<>'hag_sms_dispatch_login' or current_setting('role',true) is distinct from 'hag_sms_dispatch'
 or p_outcome is null or p_outcome not in ('accepted','held','provider-blocked')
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
end$finish$;
revoke all on function hag_private.sms_practical_issue_wake(),hag_private.sms_practical_take(uuid,text),hag_private.sms_practical_finish(uuid,text,text,text) from public,anon,authenticated,service_role,hag_sms_dispatch,hag_sms_inbound,hag_sms_intake,hag_sms_receipts;
-- No new runtime grants, cron schedule, or activation here.
commit;

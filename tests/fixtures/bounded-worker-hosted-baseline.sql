CREATE OR REPLACE FUNCTION hag_private.sms_cycle_send_eligible(p_cycle uuid)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 select exists(
 select 1 from hag_private.sms_cycle_ack a
 join hag_private.sms_consent_cycles c on c.id=a.cycle_id and c.method_id=a.method_id
 join hag_private.hag_contact_methods m on m.id=a.method_id
 join hag_private.sport_preferences p on p.method_id=m.id
 where a.cycle_id=p_cycle and c.confirmed_at is not null and m.channel='sms' and m.verified_at is not null
 and c.confirmed_at>clock_timestamp()-interval '15 minutes'
 and p.status='active' and p.revision=c.revision+2
 and p.sports=c.sports and p.update_types=c.updates
 and exists(select 1 from hag_private.hag_subscriptions s where s.contact_method_id=m.id and s.status='active')
 and not exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.active)
 and not exists(select 1 from hag_private.sms_provider_blocks b where b.destination=m.destination)
 and hag_private.sms_quiet_allowed(m.id,clock_timestamp()))
$function$;

CREATE OR REPLACE FUNCTION hag_private.sms_cycle_claim(p_cycle uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare dest text; t uuid;
begin
 perform 1 from hag_private.sms_cycle_gate where singleton and enabled for share;if not found then return null;end if;
 perform 1 from hag_private.sms_release_gate where singleton and enabled for share;if not found then return null;end if;
 select m.destination into dest from hag_private.sms_cycle_ack a join hag_private.hag_contact_methods m on m.id=a.method_id where a.cycle_id=p_cycle;
 if dest is null then return null;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||dest,0));
 if not hag_private.sms_cycle_send_eligible(p_cycle) then return null;end if;
 if not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments>=2 and monthly_segments>=2) then return null;end if;
 update hag_private.sms_cycle_ack set state='reserved',ticket=gen_random_uuid(),reserved_at=clock_timestamp()
 where cycle_id=p_cycle and state='queued' and ticket is null returning ticket into t;
 return t;
end$function$;

CREATE OR REPLACE FUNCTION hag_private.sms_cycle_start(p_ticket uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare q hag_private.sms_cycle_ack; dest text; lim hag_private.sms_budget_limits; d date; mon date;
begin
 perform 1 from hag_private.sms_cycle_gate where singleton and enabled for share;if not found then return false;end if;
 perform 1 from hag_private.sms_release_gate where singleton and enabled for share;if not found then return false;end if;
 select m.destination into dest from hag_private.sms_cycle_ack a join hag_private.hag_contact_methods m on m.id=a.method_id where a.ticket=p_ticket;
 if dest is null then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||dest,0));
 select * into q from hag_private.sms_cycle_ack where ticket=p_ticket for update;
 if q.state is distinct from 'reserved' or q.started_at is not null then return false;end if;
 if q.reserved_at is null or q.reserved_at<=clock_timestamp()-interval '30 seconds' or not hag_private.sms_cycle_send_eligible(q.cycle_id) then
  update hag_private.sms_cycle_ack set state='cancelled',finished_at=clock_timestamp() where ticket=p_ticket;return false;
 end if;
 -- Same quota lock, independent foreign-key-bound ledger, and aggregate cap.
 select * into lim from hag_private.sms_budget_limits where singleton for update;
 d:=(clock_timestamp() at time zone 'America/Chicago')::date;mon:=date_trunc('month',d::timestamp)::date;
 if lim.singleton is null or lim.daily_segments is null or lim.monthly_segments is null
 or exists(select 1 from hag_private.sms_cycle_budget_reservations where ticket=p_ticket)
 or coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_day=d),0)+coalesce((select sum(segments) from hag_private.sms_cycle_budget_reservations where local_day=d),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_day=d),0)+2>lim.daily_segments
 or coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_month=mon),0)+coalesce((select sum(segments) from hag_private.sms_cycle_budget_reservations where local_month=mon),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_month=mon),0)+2>lim.monthly_segments then
  update hag_private.sms_cycle_ack set state='held',finished_at=clock_timestamp() where ticket=p_ticket;return false;
 end if;
 insert into hag_private.sms_cycle_budget_reservations(ticket,local_day,local_month,segments) values(p_ticket,d,mon,2);
 update hag_private.sms_cycle_ack set state='started',started_at=clock_timestamp() where ticket=p_ticket;
 return true;
end$function$;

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

CREATE OR REPLACE FUNCTION hag_private.sms_practical_issue_wake()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
end$function$;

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

CREATE OR REPLACE FUNCTION hag_private.sms_practical_take_rpc_core(p_nonce uuid, p_proof text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare w hag_private.sms_practical_wakes; c uuid;t uuid;m uuid;d text;l text; j jsonb;
begin
 if p_nonce is null or p_proof is null or p_proof !~ '^[a-f0-9]{64}$' then return null;end if;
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
end$function$;

CREATE OR REPLACE FUNCTION public.hag_sms_native_machine(p_lane text, p_op text, p_nonce uuid, p_epoch bigint, p_payload text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v jsonb;w jsonb;n int;
begin
 if not hag_private.sms_native_machine_admit(p_lane,p_op,p_nonce,p_epoch,p_payload) then return null;end if;
 begin v:=p_payload::jsonb;exception when invalid_text_representation then return null;end;
 if jsonb_typeof(v)<>'array' then return null;end if;
 n:=jsonb_array_length(v);
 if exists(select 1 from jsonb_array_elements(v) e where jsonb_typeof(e) not in ('string','null')) then return null;end if;
 if p_op='inbound' and n=5 then
  return to_jsonb(hag_private.sms_cycle_inbound(v->>0,v->>1,v->>2,v->>3,v->>4));
 elsif p_op='receipt' and n=4 then
  return to_jsonb(hag_private.sms_cycle_receipt_route(v->>0,v->>1,v->>2,v->>3));
 elsif p_op in ('ack-take','campaign-take') and n=0 then
  update hag_private.sms_fixed_slots set consumed_at=clock_timestamp() where lane=p_lane and consumed_at is null and issued_at>clock_timestamp()-interval '45 seconds';
  if not found then return null;end if;
  if p_op='ack-take' then
   w:=hag_private.sms_practical_issue_wake();
   if w is null then return null;end if;
   return hag_private.sms_practical_take_rpc_core((w->>'nonce')::uuid,w->>'proof');
  else
   w:=hag_private.sms_fixed_campaign_issue();
   if w is null then return null;end if;
   return to_jsonb(hag_private.sms_practical_campaign_take_rpc_core((w->>'nonce')::uuid,w->>'proof'));
  end if;
 elsif p_op in ('ack-finish','campaign-start','campaign-finish') and (v->>0) ~ '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' then
  if p_op='ack-finish' and n=4 then return to_jsonb(hag_private.sms_practical_finish_rpc_core((v->>0)::uuid,v->>1,v->>2,v->>3));end if;
  if p_op='campaign-start' and n=1 then return hag_private.sms_practical_campaign_start_rpc_core((v->>0)::uuid);end if;
  if p_op='campaign-finish' and n=4 then return to_jsonb(hag_private.sms_practical_campaign_finish_rpc_core((v->>0)::uuid,v->>1,v->>2,v->>3));end if;
 end if;
 return null;
end$function$;

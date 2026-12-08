-- Review only. No verifier rows, grants, secrets, or hosted changes.
-- Derived authentication material is NOT provisioned in this task.
begin;
create table hag_private.sms_fixed_rpc_verifiers(
 lane text primary key check(lane in ('inbound','receipts','ack','campaign')),
 vault_id uuid not null unique);
create table hag_private.sms_fixed_rpc_nonces(
 lane text not null references hag_private.sms_fixed_rpc_verifiers(lane),nonce uuid not null,expires_at timestamptz not null,primary key(lane,nonce));
alter table hag_private.sms_fixed_rpc_verifiers enable row level security;
alter table hag_private.sms_fixed_rpc_nonces enable row level security;
revoke all on hag_private.sms_fixed_rpc_verifiers,hag_private.sms_fixed_rpc_nonces from public,anon,authenticated,service_role;
-- Fixed proof binds operation, exact UTF8 payload, timestamp and single-use nonce.
-- No long-lived proof traverses pg_net. Only authenticated HTTPS calls reach here.
create function hag_private.sms_fixed_rpc_admit(p_lane text,p_op text,p_nonce uuid,p_epoch bigint,p_payload text,p_mac text)
returns boolean language plpgsql security definer set search_path='' as $auth$
declare k bytea;expected bytea;t timestamptz;ref uuid;encoded_key text;
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'anon' or p_nonce is null or p_epoch is null or p_epoch not between 1000000000 and 9999999999 or p_payload is null or octet_length(p_payload)>8192 or p_mac is null or p_mac !~ '^[a-f0-9]{64}$' then return false;end if;
 if not coalesce((p_lane='inbound' and p_op='inbound') or (p_lane='receipts' and p_op='receipt') or (p_lane='ack' and p_op in ('ack-take','ack-finish')) or (p_lane='campaign' and p_op in ('campaign-take','campaign-start','campaign-finish')),false) then return false;end if;
 t:=to_timestamp(p_epoch);if t<clock_timestamp()-interval '30 seconds' or t>clock_timestamp()+interval '5 seconds' then return false;end if;
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton and machine_enabled for share;if not found then return false;end if;
 select vault_id into ref from hag_private.sms_fixed_rpc_verifiers where lane=p_lane for share;if not found then return false;end if;
 -- Read only the bound, purpose-specific derived key from encrypted Vault.
 -- No raw provider credential or decrypted key may be returned or logged.
 select decrypted_secret into encoded_key from vault.decrypted_secrets where id=ref and name='hag_sms_fixed_rpc_v1_'||p_lane;
 if encoded_key is null or encoded_key !~ '^[a-f0-9]{64}
 expected:=extensions.hmac(convert_to('hag-sms-rpc-v1'||chr(10)||p_lane||chr(10)||p_op||chr(10)||p_nonce::text||chr(10)||p_epoch::text||chr(10)||p_payload,'UTF8'),k,'sha256');
 -- Double-HMAC comparison prevents a caller-controlled prefix comparison oracle.
 if extensions.hmac(expected,k,'sha256')<>extensions.hmac(decode(p_mac,'hex'),k,'sha256') then return false;end if;
 -- Empty unsolicited worker pings never create durable replay rows when no slot exists.
 if p_op in ('ack-take','campaign-take') and not exists(select 1 from hag_private.sms_fixed_slots where lane=p_lane and consumed_at is null and issued_at>clock_timestamp()-interval '45 seconds') then return false;end if;
 insert into hag_private.sms_fixed_rpc_nonces values(p_lane,p_nonce,t+interval '35 seconds') on conflict do nothing;
 return found;
end$auth$;
revoke all on function hag_private.sms_fixed_rpc_admit(text,text,uuid,bigint,text,text) from public,anon,authenticated,service_role;
-- No public execution until exact ACL, actual Data API scope, verifier provisioning,
-- and signed end-to-end hosted acceptance are separately authorized.

-- Private core copies of accepted SQL, role guard replaced by signed fixed RPC.
create function hag_private.sms_practical_take_rpc_core(p_nonce uuid,p_proof text)
returns jsonb language plpgsql security definer set search_path='' as $take$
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
end$take$;
create function hag_private.sms_practical_finish_rpc_core(p_ticket uuid,p_outcome text,p_sid text,p_error text)
returns boolean language plpgsql security definer set search_path='' as $finish$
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
end$finish$;
create function hag_private.sms_practical_campaign_take_rpc_core(p_nonce uuid,p_proof text)
returns uuid language plpgsql security definer set search_path='' as $take$
declare w hag_private.sms_practical_wakes;j jsonb;t uuid;
begin
 if p_nonce is null or p_proof is null or p_proof !~ '^[a-f0-9]{64}$' then return null;end if;
 perform 1 from hag_private.sms_practical_gate where singleton and enabled for share;if not found then return null;end if;
 select * into w from hag_private.sms_practical_wakes where nonce=p_nonce and lane='campaign' for update;
 if w.nonce is null or w.consumed_at is not null or w.expires_at<=clock_timestamp() or w.proof_hash<>extensions.digest(p_proof,'sha256') then return null;end if;
 update hag_private.sms_practical_wakes set consumed_at=clock_timestamp() where nonce=p_nonce;
 j:=hag_private.campaign_signed_claim('sms',p_nonce,extract(epoch from clock_timestamp())::bigint);
 if j is null then return null;end if;
 t:=(j->>'ticket')::uuid;
 insert into hag_private.sms_practical_campaign_attempts(ticket,wake) values(t,p_nonce);
 return t;
end$take$;
create function hag_private.sms_practical_campaign_start_rpc_core(p_ticket uuid)
returns jsonb language plpgsql security definer set search_path='' as $start$
declare q hag_private.campaign_delivery_queue;a hag_private.sms_practical_campaign_attempts;dest text;rendered text;d date;mon date;lim hag_private.sms_budget_limits;
begin
 perform 1 from hag_private.sms_practical_gate where singleton and enabled for share;if not found then return null;end if;
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket and channel='sms';
 if q.ticket is null then return null;end if;
 select destination into dest from hag_private.hag_contact_methods where id=q.method_id and channel='sms';
 if dest is null then return null;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||dest,0));
 select * into a from hag_private.sms_practical_campaign_attempts where ticket=p_ticket for update;
 if a.ticket is null or a.attempted_at is not null or a.authorized_at is not null or a.outcome is not null then return null;end if;
 update hag_private.sms_practical_campaign_attempts set attempted_at=clock_timestamp() where ticket=p_ticket;
 rendered:='Heartland Athletics Group: '||btrim(q.body,(' '||chr(9)||chr(10)||chr(13)||chr(12)||chr(11)))||' Reply STOP to opt out. HELP for help.';
 if octet_length(rendered)>650 then return null;end if;
 if not hag_private.campaign_start_rendered(p_ticket,q.review_id,q.revision,q.method_id,'sms',dest,rendered,null) then return null;end if;
 if not hag_private.campaign_final_authorize(p_ticket,'sms',null,dest,null,rendered) then
  perform hag_private.campaign_finish(p_ticket,'held',null);
  return null;
 end if;
 -- Existing start budget trigger includes all lanes; also recheck aggregate
 -- reservations under the current locked budget row before committed handoff.
 d:=(clock_timestamp() at time zone 'America/Chicago')::date;mon:=date_trunc('month',d::timestamp)::date;
 select * into lim from hag_private.sms_budget_limits where singleton for update;
 if lim.singleton is null or coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_day=d),0)+coalesce((select sum(segments) from hag_private.sms_cycle_budget_reservations where local_day=d),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_day=d),0)>lim.daily_segments
 or coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_month=mon),0)+coalesce((select sum(segments) from hag_private.sms_cycle_budget_reservations where local_month=mon),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_month=mon),0)>lim.monthly_segments then
  perform hag_private.campaign_finish(p_ticket,'held',null);return null;
 end if;
 update hag_private.sms_practical_campaign_attempts set authorized_at=clock_timestamp() where ticket=p_ticket;
 return jsonb_build_object('ticket',p_ticket,'lane','campaign','destination',dest,'body',rendered);
end$start$;
create function hag_private.sms_practical_campaign_finish_rpc_core(p_ticket uuid,p_outcome text,p_sid text,p_error text)
returns boolean language plpgsql security definer set search_path='' as $finish$
declare a hag_private.sms_practical_campaign_attempts;q hag_private.campaign_delivery_queue;d text;ok boolean;
begin
 if p_outcome is null or p_outcome not in ('accepted','held','provider-blocked')
 or (p_outcome='accepted' and (p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$' or p_error is not null))
 or (p_outcome<>'accepted' and p_sid is not null) or (p_outcome='provider-blocked' and (p_error is null or p_error not in ('21610','30630'))) or (p_outcome='held' and p_error is not null) then return false;end if;
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket and channel='sms';
 if q.ticket is null then return false;end if;
 select destination into d from hag_private.hag_contact_methods where id=q.method_id and channel='sms';
 if d is null then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||d,0));
 select * into a from hag_private.sms_practical_campaign_attempts where ticket=p_ticket for update;
 if a.ticket is null or a.authorized_at is null then return false;end if;
 if a.outcome is not null then return a.outcome=p_outcome and a.provider_sid is not distinct from p_sid and a.error_code is not distinct from p_error;end if;
 ok:=hag_private.campaign_finish_provider(p_ticket,'sms',p_outcome,p_sid);
 if p_outcome='provider-blocked' and not coalesce(ok,false) then perform hag_private.campaign_block_sms(q.method_id,d);ok:=true;end if;
 if not coalesce(ok,false) then return false;end if;
 update hag_private.sms_practical_campaign_attempts set outcome=p_outcome,provider_sid=p_sid,error_code=p_error,finished_at=clock_timestamp() where ticket=p_ticket;
 return true;
end$finish$;
create function hag_private.sms_fixed_campaign_issue()
returns jsonb language plpgsql set search_path='' as $tick$
declare n uuid:=gen_random_uuid();p text:=encode(extensions.gen_random_bytes(32),'hex');t timestamptz:=clock_timestamp();
begin
 perform 1 from hag_private.sms_practical_gate where singleton and enabled for share;if not found then return null;end if;
 if not hag_private.campaign_channel_ready('sms') or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments>=10 and monthly_segments>=10) then return null;end if;
 if not exists(select 1 from hag_private.campaign_delivery_queue q join hag_private.campaign_send_authorization a on a.review_id=q.review_id where q.channel='sms' and q.state='queued' and q.expires_at>clock_timestamp() and a.authorized and a.channel='sms' and a.expires_at>clock_timestamp() and hag_private.sport_approved_review_eligible(q.review_id,q.method_id) and hag_private.sms_quiet_allowed(q.method_id,clock_timestamp())) then return null;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-sms-practical-campaign-wake',0));
 if exists(select 1 from hag_private.sms_practical_wakes where lane='campaign' and issued_at>t-interval '60 seconds') then return null;end if;
 insert into hag_private.sms_practical_wakes(nonce,lane,proof_hash,issued_at,expires_at) values(n,'campaign',extensions.digest(p,'sha256'),t,t+interval '45 seconds');
 return jsonb_build_object('nonce',n,'proof',p);
end$tick$;

revoke all on function hag_private.sms_practical_take_rpc_core(uuid,text),hag_private.sms_practical_finish_rpc_core(uuid,text,text,text),hag_private.sms_practical_campaign_take_rpc_core(uuid,text),hag_private.sms_practical_campaign_start_rpc_core(uuid),hag_private.sms_practical_campaign_finish_rpc_core(uuid,text,text,text),hag_private.sms_fixed_campaign_issue() from public,anon,authenticated,service_role,hag_sms_dispatch,hag_campaign_sms,hag_sms_inbound,hag_sms_receipts,hag_sms_intake;
-- Non-authorizing wake slot: no credential, nonce, MAC, recipient or message
-- placed in pg_net. Spoofed ping cannot mint work or authorize a send.
create table hag_private.sms_fixed_slots(lane text primary key check(lane in ('ack','campaign')),issued_at timestamptz not null,consumed_at timestamptz);
alter table hag_private.sms_fixed_slots enable row level security;
revoke all on hag_private.sms_fixed_slots from public,anon,authenticated,service_role;
create function hag_private.sms_fixed_tick(p_lane text)
returns bigint language plpgsql set search_path='' as $tick$
declare t timestamptz:=clock_timestamp();u text;
begin
 if p_lane not in ('ack','campaign') or p_lane is null then return null;end if;
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton and machine_enabled for share;if not found then return null;end if;
 perform 1 from hag_private.sms_practical_gate where singleton and enabled for share;if not found then return null;end if;
 perform 1 from hag_private.sms_release_gate where singleton and enabled for share;if not found then return null;end if;
 if not exists(select 1 from hag_private.sms_fixed_rpc_verifiers where lane=p_lane) then return null;end if;
 -- Retain replay evidence through the entire accepted timestamp window.
 delete from hag_private.sms_fixed_rpc_nonces where (lane,nonce) in (select lane,nonce from hag_private.sms_fixed_rpc_nonces where expires_at<clock_timestamp() order by expires_at limit 200);
 if p_lane='ack' then
  if not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments>=2 and monthly_segments>=2) then return null;end if;
  if not exists(select 1 from hag_private.sms_confirmation_outbox q where q.state='queued' and q.expires_at>clock_timestamp() and hag_private.sms_quiet_allowed(q.method_id,clock_timestamp())) and not exists(select 1 from hag_private.sms_cycle_ack a where a.state='queued' and hag_private.sms_cycle_send_eligible(a.cycle_id) and exists(select 1 from hag_private.sms_cycle_gate where singleton and enabled)) then return null;end if;
  u:='https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-sms-ack-worker';
 else
  if not hag_private.campaign_channel_ready('sms') or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments>=10 and monthly_segments>=10) then return null;end if;
  if not exists(select 1 from hag_private.campaign_delivery_queue q join hag_private.campaign_send_authorization a on a.review_id=q.review_id where q.channel='sms' and q.state='queued' and q.expires_at>clock_timestamp() and a.authorized and a.channel='sms' and a.expires_at>clock_timestamp() and hag_private.sport_approved_review_eligible(q.review_id,q.method_id) and hag_private.sms_quiet_allowed(q.method_id,clock_timestamp())) then return null;end if;
  u:='https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-campaign-sms';
 end if;
 insert into hag_private.sms_fixed_slots(lane,issued_at) values(p_lane,t) on conflict(lane) do update set issued_at=excluded.issued_at,consumed_at=null where hag_private.sms_fixed_slots.issued_at<=t-interval '60 seconds';
 if not found then return null;end if;
 return net.http_post(url:=u,body:='{}'::jsonb,headers:='{"Content-Type":"application/json"}'::jsonb,timeout_milliseconds:=20000);
end$tick$;
revoke all on function hag_private.sms_fixed_tick(text) from public,anon,authenticated,service_role,hag_sms_dispatch,hag_campaign_sms;
create function public.hag_sms_fixed_machine(p_lane text,p_op text,p_nonce uuid,p_epoch bigint,p_payload text,p_mac text)
returns jsonb language plpgsql security definer set search_path='' as $rpc$
declare v jsonb;w jsonb;n int;
begin
 if not hag_private.sms_fixed_rpc_admit(p_lane,p_op,p_nonce,p_epoch,p_payload,p_mac) then return null;end if;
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
end$rpc$;
revoke all on function public.hag_sms_fixed_machine(text,text,uuid,bigint,text,text) from public,anon,authenticated,service_role;
-- Future cron jobs call sms_fixed_tick('ack') or ('campaign').
-- Never schedule earlier bearer-proof candidates on this platform.
commit;
 then return false;end if;
 k:=decode(encoded_key,'hex');
 expected:=extensions.hmac(convert_to('hag-sms-rpc-v1'||chr(10)||p_lane||chr(10)||p_op||chr(10)||p_nonce::text||chr(10)||p_epoch::text||chr(10)||p_payload,'UTF8'),k,'sha256');
 -- Double-HMAC comparison prevents a caller-controlled prefix comparison oracle.
 if extensions.hmac(expected,k,'sha256')<>extensions.hmac(decode(p_mac,'hex'),k,'sha256') then return false;end if;
 insert into hag_private.sms_fixed_rpc_nonces values(p_lane,p_nonce,t+interval '35 seconds') on conflict do nothing;
 return found;
end$auth$;
revoke all on function hag_private.sms_fixed_rpc_admit(text,text,uuid,bigint,text,text) from public,anon,authenticated,service_role;
-- No public execution until exact ACL, actual Data API scope, verifier provisioning,
-- and signed end-to-end hosted acceptance are separately authorized.

-- Private core copies of accepted SQL, role guard replaced by signed fixed RPC.
create function hag_private.sms_practical_take_rpc_core(p_nonce uuid,p_proof text)
returns jsonb language plpgsql security definer set search_path='' as $take$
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
end$take$;
create function hag_private.sms_practical_finish_rpc_core(p_ticket uuid,p_outcome text,p_sid text,p_error text)
returns boolean language plpgsql security definer set search_path='' as $finish$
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
end$finish$;
create function hag_private.sms_practical_campaign_take_rpc_core(p_nonce uuid,p_proof text)
returns uuid language plpgsql security definer set search_path='' as $take$
declare w hag_private.sms_practical_wakes;j jsonb;t uuid;
begin
 if p_nonce is null or p_proof is null or p_proof !~ '^[a-f0-9]{64}$' then return null;end if;
 perform 1 from hag_private.sms_practical_gate where singleton and enabled for share;if not found then return null;end if;
 select * into w from hag_private.sms_practical_wakes where nonce=p_nonce and lane='campaign' for update;
 if w.nonce is null or w.consumed_at is not null or w.expires_at<=clock_timestamp() or w.proof_hash<>extensions.digest(p_proof,'sha256') then return null;end if;
 update hag_private.sms_practical_wakes set consumed_at=clock_timestamp() where nonce=p_nonce;
 j:=hag_private.campaign_signed_claim('sms',p_nonce,extract(epoch from clock_timestamp())::bigint);
 if j is null then return null;end if;
 t:=(j->>'ticket')::uuid;
 insert into hag_private.sms_practical_campaign_attempts(ticket,wake) values(t,p_nonce);
 return t;
end$take$;
create function hag_private.sms_practical_campaign_start_rpc_core(p_ticket uuid)
returns jsonb language plpgsql security definer set search_path='' as $start$
declare q hag_private.campaign_delivery_queue;a hag_private.sms_practical_campaign_attempts;dest text;rendered text;d date;mon date;lim hag_private.sms_budget_limits;
begin
 perform 1 from hag_private.sms_practical_gate where singleton and enabled for share;if not found then return null;end if;
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket and channel='sms';
 if q.ticket is null then return null;end if;
 select destination into dest from hag_private.hag_contact_methods where id=q.method_id and channel='sms';
 if dest is null then return null;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||dest,0));
 select * into a from hag_private.sms_practical_campaign_attempts where ticket=p_ticket for update;
 if a.ticket is null or a.attempted_at is not null or a.authorized_at is not null or a.outcome is not null then return null;end if;
 update hag_private.sms_practical_campaign_attempts set attempted_at=clock_timestamp() where ticket=p_ticket;
 rendered:='Heartland Athletics Group: '||btrim(q.body,(' '||chr(9)||chr(10)||chr(13)||chr(12)||chr(11)))||' Reply STOP to opt out. HELP for help.';
 if octet_length(rendered)>650 then return null;end if;
 if not hag_private.campaign_start_rendered(p_ticket,q.review_id,q.revision,q.method_id,'sms',dest,rendered,null) then return null;end if;
 if not hag_private.campaign_final_authorize(p_ticket,'sms',null,dest,null,rendered) then
  perform hag_private.campaign_finish(p_ticket,'held',null);
  return null;
 end if;
 -- Existing start budget trigger includes all lanes; also recheck aggregate
 -- reservations under the current locked budget row before committed handoff.
 d:=(clock_timestamp() at time zone 'America/Chicago')::date;mon:=date_trunc('month',d::timestamp)::date;
 select * into lim from hag_private.sms_budget_limits where singleton for update;
 if lim.singleton is null or coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_day=d),0)+coalesce((select sum(segments) from hag_private.sms_cycle_budget_reservations where local_day=d),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_day=d),0)>lim.daily_segments
 or coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_month=mon),0)+coalesce((select sum(segments) from hag_private.sms_cycle_budget_reservations where local_month=mon),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_month=mon),0)>lim.monthly_segments then
  perform hag_private.campaign_finish(p_ticket,'held',null);return null;
 end if;
 update hag_private.sms_practical_campaign_attempts set authorized_at=clock_timestamp() where ticket=p_ticket;
 return jsonb_build_object('ticket',p_ticket,'lane','campaign','destination',dest,'body',rendered);
end$start$;
create function hag_private.sms_practical_campaign_finish_rpc_core(p_ticket uuid,p_outcome text,p_sid text,p_error text)
returns boolean language plpgsql security definer set search_path='' as $finish$
declare a hag_private.sms_practical_campaign_attempts;q hag_private.campaign_delivery_queue;d text;ok boolean;
begin
 if p_outcome is null or p_outcome not in ('accepted','held','provider-blocked')
 or (p_outcome='accepted' and (p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$' or p_error is not null))
 or (p_outcome<>'accepted' and p_sid is not null) or (p_outcome='provider-blocked' and (p_error is null or p_error not in ('21610','30630'))) or (p_outcome='held' and p_error is not null) then return false;end if;
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket and channel='sms';
 if q.ticket is null then return false;end if;
 select destination into d from hag_private.hag_contact_methods where id=q.method_id and channel='sms';
 if d is null then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||d,0));
 select * into a from hag_private.sms_practical_campaign_attempts where ticket=p_ticket for update;
 if a.ticket is null or a.authorized_at is null then return false;end if;
 if a.outcome is not null then return a.outcome=p_outcome and a.provider_sid is not distinct from p_sid and a.error_code is not distinct from p_error;end if;
 ok:=hag_private.campaign_finish_provider(p_ticket,'sms',p_outcome,p_sid);
 if p_outcome='provider-blocked' and not coalesce(ok,false) then perform hag_private.campaign_block_sms(q.method_id,d);ok:=true;end if;
 if not coalesce(ok,false) then return false;end if;
 update hag_private.sms_practical_campaign_attempts set outcome=p_outcome,provider_sid=p_sid,error_code=p_error,finished_at=clock_timestamp() where ticket=p_ticket;
 return true;
end$finish$;
create function hag_private.sms_fixed_campaign_issue()
returns jsonb language plpgsql set search_path='' as $tick$
declare n uuid:=gen_random_uuid();p text:=encode(extensions.gen_random_bytes(32),'hex');t timestamptz:=clock_timestamp();
begin
 perform 1 from hag_private.sms_practical_gate where singleton and enabled for share;if not found then return null;end if;
 if not hag_private.campaign_channel_ready('sms') or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments>=10 and monthly_segments>=10) then return null;end if;
 if not exists(select 1 from hag_private.campaign_delivery_queue q join hag_private.campaign_send_authorization a on a.review_id=q.review_id where q.channel='sms' and q.state='queued' and q.expires_at>clock_timestamp() and a.authorized and a.channel='sms' and a.expires_at>clock_timestamp() and hag_private.sport_approved_review_eligible(q.review_id,q.method_id) and hag_private.sms_quiet_allowed(q.method_id,clock_timestamp())) then return null;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-sms-practical-campaign-wake',0));
 if exists(select 1 from hag_private.sms_practical_wakes where lane='campaign' and issued_at>t-interval '60 seconds') then return null;end if;
 insert into hag_private.sms_practical_wakes(nonce,lane,proof_hash,issued_at,expires_at) values(n,'campaign',extensions.digest(p,'sha256'),t,t+interval '45 seconds');
 return jsonb_build_object('nonce',n,'proof',p);
end$tick$;

revoke all on function hag_private.sms_practical_take_rpc_core(uuid,text),hag_private.sms_practical_finish_rpc_core(uuid,text,text,text),hag_private.sms_practical_campaign_take_rpc_core(uuid,text),hag_private.sms_practical_campaign_start_rpc_core(uuid),hag_private.sms_practical_campaign_finish_rpc_core(uuid,text,text,text),hag_private.sms_fixed_campaign_issue() from public,anon,authenticated,service_role,hag_sms_dispatch,hag_campaign_sms,hag_sms_inbound,hag_sms_receipts,hag_sms_intake;
-- Non-authorizing wake slot: no credential, nonce, MAC, recipient or message
-- placed in pg_net. Spoofed ping cannot mint work or authorize a send.
create table hag_private.sms_fixed_slots(lane text primary key check(lane in ('ack','campaign')),issued_at timestamptz not null,consumed_at timestamptz);
alter table hag_private.sms_fixed_slots enable row level security;
revoke all on hag_private.sms_fixed_slots from public,anon,authenticated,service_role;
create function hag_private.sms_fixed_tick(p_lane text)
returns bigint language plpgsql set search_path='' as $tick$
declare t timestamptz:=clock_timestamp();u text;
begin
 if p_lane not in ('ack','campaign') or p_lane is null then return null;end if;
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton and machine_enabled for share;if not found then return null;end if;
 perform 1 from hag_private.sms_practical_gate where singleton and enabled for share;if not found then return null;end if;
 perform 1 from hag_private.sms_release_gate where singleton and enabled for share;if not found then return null;end if;
 if not exists(select 1 from hag_private.sms_fixed_rpc_verifiers where lane=p_lane) then return null;end if;
 -- Retain replay evidence through the entire accepted timestamp window.
 delete from hag_private.sms_fixed_rpc_nonces where (lane,nonce) in (select lane,nonce from hag_private.sms_fixed_rpc_nonces where expires_at<clock_timestamp() order by expires_at limit 200);
 if p_lane='ack' then
  if not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments>=2 and monthly_segments>=2) then return null;end if;
  if not exists(select 1 from hag_private.sms_confirmation_outbox q where q.state='queued' and q.expires_at>clock_timestamp() and hag_private.sms_quiet_allowed(q.method_id,clock_timestamp())) and not exists(select 1 from hag_private.sms_cycle_ack a where a.state='queued' and hag_private.sms_cycle_send_eligible(a.cycle_id) and exists(select 1 from hag_private.sms_cycle_gate where singleton and enabled)) then return null;end if;
  u:='https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-sms-ack-worker';
 else
  if not hag_private.campaign_channel_ready('sms') or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments>=10 and monthly_segments>=10) then return null;end if;
  if not exists(select 1 from hag_private.campaign_delivery_queue q join hag_private.campaign_send_authorization a on a.review_id=q.review_id where q.channel='sms' and q.state='queued' and q.expires_at>clock_timestamp() and a.authorized and a.channel='sms' and a.expires_at>clock_timestamp() and hag_private.sport_approved_review_eligible(q.review_id,q.method_id) and hag_private.sms_quiet_allowed(q.method_id,clock_timestamp())) then return null;end if;
  u:='https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-campaign-sms';
 end if;
 insert into hag_private.sms_fixed_slots(lane,issued_at) values(p_lane,t) on conflict(lane) do update set issued_at=excluded.issued_at,consumed_at=null where hag_private.sms_fixed_slots.issued_at<=t-interval '60 seconds';
 if not found then return null;end if;
 return net.http_post(url:=u,body:='{}'::jsonb,headers:='{"Content-Type":"application/json"}'::jsonb,timeout_milliseconds:=20000);
end$tick$;
revoke all on function hag_private.sms_fixed_tick(text) from public,anon,authenticated,service_role,hag_sms_dispatch,hag_campaign_sms;
create function public.hag_sms_fixed_machine(p_lane text,p_op text,p_nonce uuid,p_epoch bigint,p_payload text,p_mac text)
returns jsonb language plpgsql security definer set search_path='' as $rpc$
declare v jsonb;w jsonb;n int;
begin
 if not hag_private.sms_fixed_rpc_admit(p_lane,p_op,p_nonce,p_epoch,p_payload,p_mac) then return null;end if;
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
end$rpc$;
revoke all on function public.hag_sms_fixed_machine(text,text,uuid,bigint,text,text) from public,anon,authenticated,service_role;
-- Future cron jobs call sms_fixed_tick('ack') or ('campaign').
-- Never schedule earlier bearer-proof candidates on this platform.
commit;

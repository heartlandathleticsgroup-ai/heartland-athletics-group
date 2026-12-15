-- REVIEW ONLY: successor to bounded pilot integration candidate. Never apply independently.
begin;
do $guard$ begin
 if hag_private.sms_bounded_delivery_ready() or hag_private.sms_active_renewal_release_ready()
 or not exists(select 1 from hag_private.sms_release_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_practical_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_cycle_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_enrollment_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)
 or exists(select 1 from hag_private.sms_native_machine_lanes where lane in ('ack','campaign') and enabled)
 or exists(select 1 from hag_private.sms_bounded_pilot)
 then raise exception 'Closed-state prerequisite failed';end if;
 if not exists(select 1 from pg_proc p where p.oid='hag_private.sms_native_machine_admit(text,text,uuid,bigint,text)'::regprocedure and md5(pg_get_functiondef(p.oid))='80a04dd63a0fb19c914858c80cea09f6' and p.proacl::text='{postgres=X/postgres}' and pg_get_userbyid(p.proowner)='postgres')
 or not exists(select 1 from pg_proc p where p.oid='public.hag_sms_native_machine(text,text,uuid,bigint,text)'::regprocedure and md5(pg_get_functiondef(p.oid))='68864ce0739791e44f092b8074e514da' and p.proacl::text='{postgres=X/postgres,authenticated=X/postgres}' and pg_get_userbyid(p.proowner)='postgres')
 then raise exception 'Native boundary definition drift';end if;
end $guard$;
alter table hag_private.sms_bounded_pilot add column preflight_at timestamptz,
 add check(preflight_at is null or (ticket is not null and preflight_at>=consumed_at and preflight_at<delivery_expires_at));
create function hag_private.sms_bounded_preflight(p_ticket uuid) returns jsonb
language plpgsql set search_path='' as $f$
declare b hag_private.sms_bounded_pilot; d text; m uuid; t timestamptz; ms bigint;
begin
 if not hag_private.sms_bounded_delivery_ready() or session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated' or auth.uid() is null or not exists(select 1 from hag_private.sms_native_machine_lanes where lane='ack' and enabled and user_id=auth.uid()) then return null;end if;
 perform 1 from hag_private.sms_cycle_gate where singleton and enabled for share;if not found then return null;end if;
 perform 1 from hag_private.sms_enrollment_gate where singleton and not enabled for share;if not found then return null;end if;
 perform 1 from hag_private.sms_practical_gate where singleton and enabled for share;if not found then return null;end if;
 perform 1 from hag_private.sms_release_gate where singleton and enabled for share;if not found then return null;end if;
 if not exists(select 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled)
 or exists(select 1 from hag_private.sms_native_machine_lanes where lane='campaign' and enabled)
 or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=2 and monthly_segments=2)
 then return null;end if;
 select x.method_id,cm.destination into m,d from hag_private.sms_bounded_pilot x join hag_private.hag_contact_methods cm on cm.id=x.method_id where x.ticket=p_ticket;
 if d is null then return null;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||d,0));
 select * into b from hag_private.sms_bounded_pilot where ticket=p_ticket for update;
 t:=clock_timestamp();
 if b.preflight_at is not null or b.delivery_expires_at is null or b.delivery_expires_at<=t or b.template_digest is distinct from hag_private.sms_bounded_template_digest() or not hag_private.sms_cycle_send_eligible(b.cycle_id) or not hag_private.sms_quiet_allowed(m,b.delivery_expires_at-interval '1 microsecond')
 or not exists(select 1 from hag_private.sms_recipient_timezone z join hag_private.sms_jurisdiction_policy jp on jp.jurisdiction=z.jurisdiction where z.method_id=m and z.jurisdiction='IL' and z.zone='America/Chicago' and z.verified_at<=t and z.verified_at>t-interval '30 days' and jp.opens_at=time '09:00' and jp.closes_at=time '19:00' and jp.allowed_weekdays @> array[1,2,3,4,5,6,7] and jp.review_expires_at>b.delivery_expires_at)
 or not exists(select 1 from hag_private.sms_consent_cycles c join hag_private.sport_preferences p on p.method_id=c.method_id and p.revision=b.confirmed_revision join hag_private.sms_provider_events e on e.message_sid=b.join_sid and e.destination=d and e.kind='join' where c.id=b.cycle_id and c.method_id=m and c.confirm_sid=b.join_sid and c.request_id=b.request_id)
 or not exists(select 1 from hag_private.sms_practical_attempts a join hag_private.sms_cycle_ack q on q.ticket=a.ticket and q.cycle_id=b.cycle_id and q.method_id=m join hag_private.sms_cycle_budget_reservations z on z.ticket=a.ticket where a.ticket=p_ticket and a.method_id=m and a.lane='cycle' and a.outcome is null and q.state='started' and q.started_at>t-interval '30 seconds' and z.segments=2 and z.local_day=(t at time zone 'America/Chicago')::date)
 then return null;end if;
 -- Bound the lease by remaining DB authorization and original 30s started window.
 select floor(extract(epoch from (least(b.delivery_expires_at,q.started_at+interval '30 seconds')-clock_timestamp()))*1000)::bigint into ms from hag_private.sms_cycle_ack q where q.ticket=p_ticket;
 if ms is null or ms<5000 then return null;end if;
 update hag_private.sms_bounded_pilot set preflight_at=t where ticket=p_ticket and preflight_at is null;
 if not found then return null;end if;
 return jsonb_build_object('ticket',p_ticket,'destination',d,'digest',encode(b.template_digest,'hex'),'remainingMs',ms);
end$f$;
revoke all on function hag_private.sms_bounded_preflight(uuid) from public,anon,authenticated,service_role;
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
 if not coalesce((p_lane='inbound' and p_op='inbound') or (p_lane='receipts' and p_op='receipt') or (p_lane='ack' and p_op in ('ack-pilot-take','ack-preflight','ack-finish')) or (p_lane='campaign' and p_op in ('campaign-take','campaign-start','campaign-finish')),false) then return false;end if;
 t:=to_timestamp(p_epoch);if t<clock_timestamp()-interval '30 seconds' or t>clock_timestamp()+interval '5 seconds' then return false;end if;
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton and machine_enabled for share;if not found then return false;end if;
 perform 1 from hag_private.sms_native_machine_lanes where lane=p_lane and user_id=uid and enabled for share;if not found then return false;end if;
 -- A machine is never an administrative/staff identity, even if mistakenly allowlisted.
 if exists(select 1 from hag_private.hag_staff where user_id=uid) then return false;end if;
 if not exists(select 1 from auth.users u join auth.sessions s on s.user_id=u.id where u.id=uid and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false) and (u.banned_until is null or u.banned_until<=now()) and s.id=sid::uuid and (s.not_after is null or s.not_after>now())) then return false;end if;
 -- Empty unsolicited worker pings cannot create replay state without a scheduled slot.
 if p_op in ('ack-pilot-take','campaign-take') and not exists(select 1 from hag_private.sms_fixed_slots where lane=p_lane and consumed_at is null and issued_at>clock_timestamp()-interval '45 seconds') then return false;end if;
 insert into hag_private.sms_native_machine_nonces values(p_lane,p_nonce,t+interval '35 seconds') on conflict do nothing;
 return found;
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
 elsif p_op in ('ack-pilot-take','campaign-take') and n=0 then
  update hag_private.sms_fixed_slots set consumed_at=clock_timestamp() where lane=p_lane and consumed_at is null and issued_at>clock_timestamp()-interval '45 seconds';
  if not found then return null;end if;
  if p_op='ack-pilot-take' then
   -- Native admission already holds fixed gate/lane; take cycle/enrollment before wake.
   perform 1 from hag_private.sms_cycle_gate where singleton and enabled for share;if not found then return null;end if;
   perform 1 from hag_private.sms_enrollment_gate where singleton and not enabled for share;if not found then return null;end if;
   w:=hag_private.sms_practical_issue_wake();
   if w is null then return null;end if;
   return hag_private.sms_practical_take_rpc_core((w->>'nonce')::uuid,w->>'proof');
  else
   w:=hag_private.sms_fixed_campaign_issue();
   if w is null then return null;end if;
   return to_jsonb(hag_private.sms_practical_campaign_take_rpc_core((w->>'nonce')::uuid,w->>'proof'));
  end if;
 elsif p_op='ack-preflight' and n=1 and (v->>0) ~ '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' then
  return hag_private.sms_bounded_preflight((v->>0)::uuid);
 elsif p_op in ('ack-finish','campaign-start','campaign-finish') and (v->>0) ~ '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' then
  if p_op='ack-finish' and n=4 then return to_jsonb(hag_private.sms_practical_finish_rpc_core((v->>0)::uuid,v->>1,v->>2,v->>3));end if;
  if p_op='campaign-start' and n=1 then return hag_private.sms_practical_campaign_start_rpc_core((v->>0)::uuid);end if;
  if p_op='campaign-finish' and n=4 then return to_jsonb(hag_private.sms_practical_campaign_finish_rpc_core((v->>0)::uuid,v->>1,v->>2,v->>3));end if;
 end if;
 return null;
end$function$;
CREATE OR REPLACE FUNCTION hag_private.sms_owner_reconsent(p_action text, p_method uuid, p_revision bigint, p_request uuid, p_hash text, p_sports text[], p_updates text[], p_adult boolean, p_consent boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '2s'
AS $function$
declare proof jsonb;actor uuid;dest text;r record;v_review_id uuid;t timestamptz;expiry timestamptz;
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated' or auth.uid() is null then raise exception 'Access denied' using errcode='42501';end if;
 proof:=hag_private.gmail_admin_proof();
 if proof is null or proof->>'actor' is distinct from auth.uid()::text then raise exception 'Fresh administrator verification required' using errcode='42501';end if;
 actor:=auth.uid();
 if not coalesce((p_action in ('inspect','inspect-active') and p_method is null and p_revision is null and p_request is null and p_hash is null and p_sports is null and p_updates is null and p_adult=false and p_consent=false) or (p_action in ('stage','stage-active-pilot') and p_method is not null and p_revision>0 and p_request is not null and p_hash ~ '^[a-f0-9]{64}$' and p_adult=true and p_consent=true and hag_private.sport_selection_valid(p_sports,p_updates)),false) then raise exception 'Invalid consent request' using errcode='22023';end if;
 -- Same lock order as reviewed cycle admission. No operational settings modified.
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton and machine_enabled and not intake_enabled for share;if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 perform 1 from hag_private.sms_native_machine_lanes where lane in ('inbound','receipts','ack','campaign') for share;
 perform 1 from hag_private.sms_cycle_gate where singleton for share;
 perform 1 from hag_private.sms_enrollment_gate where singleton for share;
 perform 1 from hag_private.sms_practical_gate where singleton and not enabled for share;if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 perform 1 from hag_private.sms_release_gate where singleton and not enabled for share;if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 perform 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled for share;if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 perform 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0 for share;if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 if not exists(select 1 from hag_private.sms_native_machine_lanes where lane='inbound' and enabled) or exists(select 1 from hag_private.sms_native_machine_lanes where lane in ('ack','campaign') and enabled) then return jsonb_build_object('ok',false,'reason','hold');end if;
 if p_action in ('inspect-active','stage-active-pilot') then return hag_private.sms_owner_active_reconsent(p_action,actor,p_method,p_revision,p_request,p_hash,p_sports,p_updates,p_adult,p_consent);end if;
 -- Only the administrator's exact previously adjudicated review, no arbitrary recipient lookup.
 if (select count(*) from hag_private.sms_invalid_join_review_audit a0 where a0.actor=auth.uid())<>1 then return jsonb_build_object('ok',false,'reason','hold');end if;
 select m.destination into dest from hag_private.sms_invalid_join_review_audit a join hag_private.hag_contact_methods m on m.id=a.method_id where a.actor=auth.uid() and m.channel='sms' and (p_action='inspect' or m.id=p_method);
 if dest is null then return jsonb_build_object('ok',false,'reason','hold');end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||dest,0));
 select m.id as method_id,p.revision,p.sports,p.update_types,a.message_sid,a.blocked_at,a.unblocked_at
 into r from hag_private.sms_invalid_join_review_audit a
 join hag_private.sms_review_queue q on q.message_sid=a.message_sid and q.resolved_at is not null
 join hag_private.hag_contact_methods m on m.id=a.method_id and m.channel='sms' and m.destination=dest
 join hag_private.sport_preferences p on p.method_id=m.id and p.status='withdrawn' and p.revision=a.revision
 join hag_private.sms_provider_blocks b on b.destination=dest and b.blocked_at=a.blocked_at and b.provider_unblocked_at=a.unblocked_at
 where a.actor=auth.uid() and a.decision='invalid-join-not-opt-out'
 and m.verified_at is not null and a.unblocked_at<=clock_timestamp()
 and exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.reason='stop' and s.active)
 and not exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.reason<>'stop' and s.active)
 and not exists(select 1 from hag_private.hag_subscriptions s where s.contact_method_id=m.id and s.status<>'withdrawn')
 and not exists(select 1 from hag_private.sms_review_queue u join hag_private.sms_provider_events e on e.message_sid=u.message_sid where e.destination=dest and u.resolved_at is null)
 and not exists(select 1 from hag_private.sms_join_pending j where j.destination=dest)
 and not exists(select 1 from hag_private.sms_consent_cycles c where c.method_id=m.id and c.revision=p.revision and c.confirmed_at is null and c.expires_at>clock_timestamp())
 and not exists(select 1 from hag_private.sms_confirmation_outbox x where x.method_id=m.id and x.state in ('queued','reserved','started','held'))
 and not exists(select 1 from hag_private.sms_cycle_ack x where x.method_id=m.id and x.state in ('queued','reserved','started','held'))
 and not exists(select 1 from hag_private.campaign_delivery_queue x where x.method_id=m.id and x.channel='sms' and x.state in ('queued','reserved','started','held'))
 for update of m,p,b;
 if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 if p_action='inspect' then return jsonb_build_object('ok',true,'action','inspect','method',r.method_id,'revision',r.revision,'last4',right(dest,4),'sports',r.sports,'updates',r.update_types,'stopRetained',true,'withdrawn',true,'stageAvailable',hag_private.sms_owner_pilot_open(actor,r.method_id,null,null) and not exists(select 1 from hag_private.sms_cycle_review q join hag_private.sms_cycle_gate g on g.singleton where q.reviewer=actor and q.method_id=r.method_id and q.reviewed_at>=g.pilot_started_at));end if;
 if p_method is distinct from r.method_id or p_revision is distinct from r.revision then return jsonb_build_object('ok',false,'reason','hold');end if;
 if not hag_private.sms_owner_pilot_open(actor,r.method_id,null,null) or exists(select 1 from hag_private.sms_cycle_review q join hag_private.sms_cycle_gate g on g.singleton where q.reviewer=actor and q.method_id=r.method_id and q.reviewed_at>=g.pilot_started_at) then return jsonb_build_object('ok',false,'reason','hold');end if;
 -- A new review authorizes only fresh consent staging. Existing signed JOIN is still the sole confirmation path.
 t:=clock_timestamp();
 select least(t+interval '15 minutes',g.pilot_expires_at) into expiry from hag_private.sms_cycle_gate g where g.singleton;
 if expiry is null or expiry<=t then return jsonb_build_object('ok',false,'reason','hold');end if;
 v_review_id:=gen_random_uuid();
 insert into hag_private.sms_cycle_review(id,method_id,revision,blocked_at,unblocked_at,reviewer,reviewed_at,expires_at,evidence_ref)
 values(v_review_id,r.method_id,r.revision,r.blocked_at,r.unblocked_at,actor,t,expiry,'invalid-join-review:'||r.message_sid);
 if not hag_private.sms_cycle_stage(v_review_id,p_request,dest,true,true,'hag-sports-v1',p_sports,p_updates,p_hash) then raise exception 'Consent staging unavailable';end if;
 select c.expires_at into expiry from hag_private.sms_consent_cycles c where c.review_id=v_review_id and c.request_id=p_request;
 if expiry is null then raise exception 'Consent staging unavailable';end if;
 return jsonb_build_object('ok',true,'action','stage','expiresAt',expiry,'stopRetained',true,'withdrawn',true);
end$function$;
-- Existing native endpoint, original ACL, and existing settlement op are preserved.
commit;

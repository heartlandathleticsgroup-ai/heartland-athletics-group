-- Dormant-only candidate: tighten the existing owner consent path. No opening or sending.
begin;
do $guard$ begin
 if not exists(select 1 from hag_private.sms_cycle_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_enrollment_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_fixed_rpc_gate where singleton and not intake_enabled and machine_enabled)
 or not exists(select 1 from hag_private.sms_release_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_practical_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)
 or not exists(select 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled)
 or exists(select 1 from hag_private.sms_native_machine_lanes where lane in ('ack','campaign') and enabled)
 or exists(select 1 from hag_private.sms_join_pending)
 or exists(select 1 from hag_private.sms_consent_cycles where confirmed_at is null and expires_at>clock_timestamp())
 then raise exception 'Closed-state prerequisite failed';end if;
end $guard$;
alter table hag_private.sms_cycle_gate
 add column pilot_actor uuid,
 add column pilot_method uuid,
 add column pilot_started_at timestamptz,
 add column pilot_expires_at timestamptz,
 add constraint sms_cycle_pilot_shape check (
 (not enabled and pilot_actor is null and pilot_method is null and pilot_started_at is null and pilot_expires_at is null)
 or (pilot_actor is not null and pilot_method is not null and pilot_started_at is not null and pilot_expires_at is not null
 and pilot_expires_at>pilot_started_at and pilot_expires_at<=pilot_started_at+interval '15 minutes'));
create function hag_private.sms_owner_pilot_open(p_actor uuid,p_method uuid,p_reviewed_at timestamptz,p_review_expires_at timestamptz)
returns boolean language sql set search_path='' as $$
 select coalesce(exists(select 1 from hag_private.sms_cycle_gate g
 join hag_private.sms_enrollment_gate e on e.singleton and e.enabled
 join hag_private.sms_fixed_rpc_gate f on f.singleton and f.machine_enabled and not f.intake_enabled
 join hag_private.sms_release_gate l on l.singleton and not l.enabled
 join hag_private.sms_practical_gate t on t.singleton and not t.enabled
 join hag_private.sms_budget_limits b on b.singleton and b.daily_segments=0 and b.monthly_segments=0
 join hag_private.campaign_channel_gate c on c.channel='sms' and not c.enabled
 where g.singleton and g.enabled and g.pilot_actor=p_actor and g.pilot_method=p_method
 and g.pilot_started_at<=clock_timestamp() and g.pilot_expires_at>clock_timestamp()
 and exists(select 1 from hag_private.sms_native_machine_lanes where lane='inbound' and enabled)
 and not exists(select 1 from hag_private.sms_native_machine_lanes where lane in ('ack','campaign') and enabled)
 and ((p_reviewed_at is null and p_review_expires_at is null)
 or (p_reviewed_at is not null and p_review_expires_at is not null and p_reviewed_at>=g.pilot_started_at
 and p_reviewed_at<=clock_timestamp() and p_review_expires_at>clock_timestamp() and p_review_expires_at<=g.pilot_expires_at))),false)
$$;
revoke all on function hag_private.sms_owner_pilot_open(uuid,uuid,timestamptz,timestamptz) from public,anon,authenticated,service_role;
create or replace function hag_private.sms_cycle_eligible(p_review uuid,p_dest text)
returns boolean language sql set search_path='' as $$
 select coalesce(exists(
 select 1 from hag_private.sms_cycle_review r join hag_private.hag_contact_methods m on m.id=r.method_id
 join hag_private.sport_preferences p on p.method_id=m.id
 join hag_private.sms_provider_blocks b on b.destination=m.destination
 where r.id=p_review and m.channel='sms' and m.destination=p_dest and p.status='withdrawn' and p.revision=r.revision
 and r.reviewed_at<=clock_timestamp() and r.expires_at>clock_timestamp()
 and hag_private.sms_owner_pilot_open(r.reviewer,r.method_id,r.reviewed_at,r.expires_at)
 and b.blocked_at=r.blocked_at and b.provider_unblocked_at=r.unblocked_at and r.unblocked_at<=r.reviewed_at
 and exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.active and s.reason='stop')
 and not exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.active and s.reason<>'stop')
 and not exists(select 1 from hag_private.hag_subscriptions s where s.contact_method_id=m.id and s.status<>'withdrawn')
 and not exists(select 1 from hag_private.sms_confirmation_outbox q where q.method_id=m.id and q.state in ('queued','reserved','held'))
 and not exists(select 1 from hag_private.sms_cycle_ack q where q.method_id=m.id and q.state in ('queued','reserved','started','held'))
 and not exists(select 1 from hag_private.campaign_delivery_queue q where q.method_id=m.id and q.channel='sms' and q.state in ('queued','reserved','started','held'))
 ),false)
$$;
create or replace function hag_private.sms_owner_reconsent(p_action text,p_method uuid,p_revision bigint,p_request uuid,p_hash text,p_sports text[],p_updates text[],p_adult boolean,p_consent boolean)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='2s' as $body$
declare proof jsonb;actor uuid;dest text;r record;v_review_id uuid;t timestamptz;expiry timestamptz;
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated' or auth.uid() is null then raise exception 'Access denied' using errcode='42501';end if;
 proof:=hag_private.gmail_admin_proof();
 if proof is null or proof->>'actor' is distinct from auth.uid()::text then raise exception 'Fresh administrator verification required' using errcode='42501';end if;
 actor:=auth.uid();
 if not coalesce((p_action='inspect' and p_method is null and p_revision is null and p_request is null and p_hash is null and p_sports is null and p_updates is null and p_adult=false and p_consent=false) or (p_action='stage' and p_method is not null and p_revision>0 and p_request is not null and p_hash ~ '^[a-f0-9]{64}$' and p_adult=true and p_consent=true and hag_private.sport_selection_valid(p_sports,p_updates)),false) then raise exception 'Invalid consent request' using errcode='22023';end if;
 -- Same lock order as reviewed cycle admission. No operational settings modified.
 perform 1 from hag_private.sms_cycle_gate where singleton for share;
 perform 1 from hag_private.sms_enrollment_gate where singleton for share;
 perform 1 from hag_private.sms_release_gate where singleton and not enabled for share;if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 perform 1 from hag_private.sms_practical_gate where singleton and not enabled for share;if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton and machine_enabled and not intake_enabled for share;if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 perform 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled for share;if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 perform 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0 for share;if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 perform 1 from hag_private.sms_native_machine_lanes where lane in ('inbound','receipts','ack','campaign') for share;
 if not exists(select 1 from hag_private.sms_native_machine_lanes where lane='inbound' and enabled) or exists(select 1 from hag_private.sms_native_machine_lanes where lane in ('ack','campaign') and enabled) then return jsonb_build_object('ok',false,'reason','hold');end if;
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
end$body$;
commit;

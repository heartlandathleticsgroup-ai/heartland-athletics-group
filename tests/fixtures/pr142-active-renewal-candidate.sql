-- REVIEW CANDIDATE ONLY: typed consent provenance; do not install separately from the full renewal integration.
-- No grant, gate change, consent request, recipient record or transport change.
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
 then raise exception 'Closed-state prerequisites failed';end if;

 if exists(select 1 from information_schema.columns where table_schema='hag_private' and table_name='sms_cycle_review' and column_name in ('evidence_kind','prior_cycle_id'))
 or (select count(*) from information_schema.columns where table_schema='hag_private' and table_name='sms_cycle_review' and column_name in ('blocked_at','unblocked_at') and is_nullable='NO')<>2
 then raise exception 'Unexpected prior review schema';end if;
 if exists(select 1 from (values ('sms_active_renewal_prior','6e891cad22b20f83e932337b2dd9af4d','{postgres=X/postgres}'),
('sms_cycle_confirm','99c8aa8d73f14291bd09737d0fc3865e','{postgres=X/postgres}'),
('sms_cycle_eligible','f3745a465c388c5414693dd344963b31','{postgres=X/postgres}'),
('sms_cycle_inbound','41fb6f22f8cb5d730b2370f9f61c34dc','{postgres=X/postgres}'),
('sms_cycle_stage','d1a4091344bbfd771de641502587b037','{postgres=X/postgres}'),
('sms_il_renewal_window_ready','0a4d00b3f0703f1cdb87d18a49748e63','{postgres=X/postgres}'),
('sms_owner_pilot_open','bd394cc4c6ba96df1c1ea1cb6ca94c20','{postgres=X/postgres}'),
('sms_owner_reconsent','9eb14457d1a755869d4f8ba763b70bb6','{postgres=X/postgres,authenticated=X/postgres}')) v(name,definition_hash,acl) where not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hag_private' and p.proname=v.name and md5(pg_get_functiondef(p.oid))=v.definition_hash and p.proacl::text=v.acl and pg_get_userbyid(p.proowner)='postgres')) then raise exception 'Reviewed renewal functions changed';end if;
end $guard$;
-- The original review remains a STOP-specific record. An expired acknowledgment review
-- has a real same-method prior consent reference and no claimed block/unblock evidence.
alter table hag_private.sms_consent_cycles add constraint sms_consent_cycles_id_method_unique unique(id,method_id);
alter table hag_private.sms_cycle_review
 add column evidence_kind text not null default 'stop_review',
 add column prior_cycle_id uuid,
 alter column blocked_at drop not null,
 alter column unblocked_at drop not null,
 add constraint sms_cycle_review_evidence_shape check (
  (evidence_kind='stop_review' and prior_cycle_id is null and blocked_at is not null and unblocked_at is not null and unblocked_at>=blocked_at)
  or (evidence_kind='active_expired_ack' and prior_cycle_id is not null and blocked_at is null and unblocked_at is null)),
 add constraint sms_cycle_review_prior_same_method_fk foreign key(prior_cycle_id,method_id) references hag_private.sms_consent_cycles(id,method_id);
-- The schema alone never creates an active review. Existing owner RPC and
-- sms_cycle_eligible still require real STOP review and existing scoped authorization.
-- Non-configurable review hold. A separate reviewed delivery release must replace
-- this predicate; no SQL setting, client flag or existing consent lease can open it.
create function hag_private.sms_active_renewal_release_ready() returns boolean
language sql immutable set search_path='' as $$select false$$;
CREATE FUNCTION hag_private.sms_active_renewal_prior_for_review(p_actor uuid, p_method uuid, p_at timestamp with time zone,p_review uuid)
 RETURNS uuid
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select (array_agg(c.id))[1]
 from hag_private.sms_consent_cycles c
 join hag_private.sms_cycle_review r on r.id=c.review_id and r.method_id=c.method_id
 join hag_private.sms_cycle_ack a on a.cycle_id=c.id and a.method_id=c.method_id
 join hag_private.hag_contact_methods m on m.id=c.method_id
 join hag_private.sport_preferences p on p.method_id=m.id
 where p_actor is not null and p_at is not null and m.id=p_method and r.reviewer=p_actor
 and m.channel='sms' and m.verified_at is not null and hag_private.sms_geography_admitted(m.destination)
 and p.status='active' and p.revision=c.revision+2 and p.sports=c.sports and p.update_types=c.updates
 and c.confirmed_at is not null and c.confirmed_at+interval '15 minutes'<=p_at
 and a.state='cancelled' and a.finished_at>=c.confirmed_at+interval '15 minutes' and a.finished_at<=p_at
 and a.ticket is null and a.reserved_at is null and a.started_at is null and a.provider_sid is null and a.delivery_status is null and not a.review_required
 and exists(select 1 from hag_private.hag_subscriptions x where x.contact_method_id=m.id and x.status='active')
 and not exists(select 1 from hag_private.hag_suppressions x where x.contact_method_id=m.id and x.active)
 and not exists(select 1 from hag_private.sms_provider_blocks x where x.destination=m.destination)
 and not exists(select 1 from hag_private.sms_join_pending x where x.destination=m.destination)
 and p_review is not null
 and not exists(select 1 from hag_private.sms_consent_cycles x where x.method_id=m.id and x.confirmed_at is null and x.expires_at>p_at and x.review_id is distinct from p_review)
 and not exists(select 1 from hag_private.sms_consent_cycles x where x.method_id=m.id and x.review_id=p_review and (x.confirmed_at is not null or x.revision<>p.revision or x.sports is distinct from p.sports or x.updates is distinct from p.update_types))
 and not exists(select 1 from hag_private.sms_confirmation_outbox x where x.method_id=m.id and x.state in ('queued','reserved','started','held'))
 and not exists(select 1 from hag_private.sms_cycle_ack x where x.method_id=m.id and x.state in ('queued','reserved','started','held'))
 and not exists(select 1 from hag_private.campaign_delivery_queue x where x.method_id=m.id and x.channel='sms' and x.state in ('queued','reserved','started','held'))
 having count(*)=1
$function$;
create function hag_private.sms_active_review_eligible(p_review uuid,p_dest text) returns boolean
language sql set search_path='' as $$
 select coalesce(hag_private.sms_active_renewal_release_ready() and exists(
 select 1 from hag_private.sms_cycle_review r join hag_private.hag_contact_methods m on m.id=r.method_id
 join hag_private.sport_preferences p on p.method_id=m.id
 where r.id=p_review and r.evidence_kind='active_expired_ack' and m.channel='sms' and m.destination=p_dest
 and p.status='active' and p.revision=r.revision and r.reviewed_at<=clock_timestamp() and r.expires_at>clock_timestamp()
 and hag_private.sms_owner_pilot_open(r.reviewer,r.method_id,r.reviewed_at,r.expires_at)
 and hag_private.sms_il_renewal_window_ready(r.method_id,clock_timestamp())
 and hag_private.sms_active_renewal_prior_for_review(r.reviewer,r.method_id,clock_timestamp(),r.id)=r.prior_cycle_id
 and not exists(select 1 from hag_private.sms_review_queue u join hag_private.sms_provider_events e on e.message_sid=u.message_sid where e.destination=p_dest and u.resolved_at is null)
 ),false)
$$;
CREATE OR REPLACE FUNCTION hag_private.sms_cycle_eligible(p_review uuid, p_dest text)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 select coalesce(exists(
 select 1 from hag_private.sms_cycle_review r join hag_private.hag_contact_methods m on m.id=r.method_id
 join hag_private.sport_preferences p on p.method_id=m.id
 join hag_private.sms_provider_blocks b on b.destination=m.destination
 where r.id=p_review and r.evidence_kind='stop_review' and hag_private.sms_geography_admitted(p_dest) and m.channel='sms' and m.destination=p_dest and p.status='withdrawn' and p.revision=r.revision
 and r.reviewed_at<=clock_timestamp() and r.expires_at>clock_timestamp()
 and hag_private.sms_owner_pilot_open(r.reviewer,r.method_id,r.reviewed_at,r.expires_at)
 and b.blocked_at=r.blocked_at and b.provider_unblocked_at=r.unblocked_at and r.unblocked_at<=r.reviewed_at
 and exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.active and s.reason='stop')
 and not exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.active and s.reason<>'stop')
 and not exists(select 1 from hag_private.hag_subscriptions s where s.contact_method_id=m.id and s.status<>'withdrawn')
 and not exists(select 1 from hag_private.sms_confirmation_outbox q where q.method_id=m.id and q.state in ('queued','reserved','held'))
 and not exists(select 1 from hag_private.sms_cycle_ack q where q.method_id=m.id and q.state in ('queued','reserved','started','held'))
 and not exists(select 1 from hag_private.campaign_delivery_queue q where q.method_id=m.id and q.channel='sms' and q.state in ('queued','reserved','started','held'))
 ),false) or hag_private.sms_active_review_eligible(p_review,p_dest)
$function$;
CREATE OR REPLACE FUNCTION hag_private.sms_cycle_stage(p_review uuid, p_request uuid, p_dest text, p_adult boolean, p_consent boolean, p_version text, p_sports text[], p_updates text[], p_hash text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare r hag_private.sms_cycle_review; now_at timestamptz;
begin
 perform 1 from hag_private.sms_cycle_gate where singleton and enabled for share;if not found then return false;end if;
 perform 1 from hag_private.sms_enrollment_gate where singleton and enabled for share;if not found then return false;end if;
 if p_review is null or p_request is null or p_dest is null or p_dest !~ '^[+]1[2-9][0-9]{9}$' or p_adult is distinct from true or p_consent is distinct from true or p_version is distinct from 'hag-sports-v1' or p_hash is null or p_hash !~ '^[a-f0-9]{64}$' or not hag_private.sport_selection_valid(p_sports,p_updates) then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||p_dest,0));
 if not hag_private.sms_cycle_eligible(p_review,p_dest) then return false;end if;
 if not hag_private.subscription_issue_budget('sms',p_dest) then return false;end if;
 select * into r from hag_private.sms_cycle_review where id=p_review for update;
 if r.evidence_kind='active_expired_ack' and not exists(select 1 from hag_private.sport_preferences p where p.method_id=r.method_id and p.status='active' and p.revision=r.revision and p.sports=p_sports and p.update_types=p_updates) then return false;end if;
 now_at:=clock_timestamp();
 insert into hag_private.sms_consent_cycles(id,review_id,method_id,revision,request_id,code_hash,sports,updates,version,wording,requested_at,expires_at)
 values(gen_random_uuid(),r.id,r.method_id,r.revision,p_request,decode(p_hash,'hex'),p_sports,p_updates,p_version,hag_private.sport_wording('sms'),now_at,least(r.expires_at,now_at+interval '15 minutes'))
 on conflict do nothing;
 return found;
end$function$;
CREATE OR REPLACE FUNCTION hag_private.sms_cycle_confirm(p_dest text, p_code text, p_sid text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare c hag_private.sms_consent_cycles; active_renewal boolean; m uuid; rev bigint; topics text[]; topic text; sub uuid; ev uuid;
begin
 perform 1 from hag_private.sms_cycle_gate where singleton and enabled for share;if not found then return false;end if;
 perform 1 from hag_private.sms_enrollment_gate where singleton and enabled for share;if not found then return false;end if;
 if p_dest is null or p_dest !~ '^[+]1[2-9][0-9]{9}$' or p_code is null or p_code !~ '^[a-f0-9]{24}$' or p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$' then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||p_dest,0));
 select x.* into c from hag_private.sms_consent_cycles x join hag_private.hag_contact_methods cm on cm.id=x.method_id where cm.channel='sms' and cm.destination=p_dest and x.code_hash=extensions.digest(p_code,'sha256') and x.confirmed_at is null and x.expires_at>clock_timestamp() for update of x;
 if c.id is null or not hag_private.sms_cycle_eligible(c.review_id,p_dest) or not hag_private.sport_selection_valid(c.sports,c.updates) then return false;end if;
 select evidence_kind='active_expired_ack' into active_renewal from hag_private.sms_cycle_review where id=c.review_id;
 if active_renewal is null then return false;end if;
 if active_renewal and not exists(select 1 from hag_private.sport_preferences p where p.method_id=c.method_id and p.status='active' and p.revision=c.revision and p.sports=c.sports and p.update_types=c.updates) then return false;end if;
 -- Existing provider event ledger owns inbound SID deduplication.
 insert into hag_private.sms_provider_events(message_sid,destination,kind) values(p_sid,p_dest,'join') on conflict do nothing;
 if not found then return false;end if;
 m:=c.method_id;
 select array_agg(distinct legacy_topic) into topics from hag_private.sport_update_types where code=any(c.updates);
 if not hag_private.subscription_topics_valid(topics) or cardinality(topics)=0 then raise exception 'Consent topics changed';end if;
 -- Only the reviewed STOP projection is cleared. Review row permanently retains block/unblock evidence.
 if not active_renewal then
  update hag_private.hag_suppressions set active=false where contact_method_id=m and reason='stop' and active;
  delete from hag_private.sms_provider_blocks where destination=p_dest;
 end if;
 update hag_private.subscription_capabilities set used_at=clock_timestamp() where method_id=m and used_at is null and purpose<>'unsubscribe';
 foreach topic in array topics loop
  insert into hag_private.hag_subscriptions(contact_method_id,channel,topic_code,status) values(m,'sms',topic,'pending') on conflict(contact_method_id,topic_code) do update set status='pending',confirmation_event_id=null returning id into sub;
  insert into hag_private.hag_consent_events(subscription_id,event_kind,consent_version,consent_text,source,channel) values(sub,'requested','draft-3c3-v1',hag_private.subscription_wording('sms'),'website','sms');
  insert into hag_private.hag_consent_events(subscription_id,event_kind,consent_version,consent_text,source,channel) values(sub,'confirmed','draft-3c3-v1',hag_private.subscription_wording('sms'),'sms_confirmation','sms') returning id into ev;
  update hag_private.hag_subscriptions set status='active',confirmation_event_id=ev where id=sub;
 end loop;
 update hag_private.sport_preferences set sports=c.sports,update_types=c.updates,status='active',revision=revision+2,updated_at=clock_timestamp() where method_id=m returning revision into rev;
 insert into hag_private.sport_consent_events(method_id,revision,channel,sports,update_types,event_kind,version,wording) values(m,rev-1,'sms',c.sports,c.updates,'requested',c.version,c.wording),(m,rev,'sms',c.sports,c.updates,'confirmed',c.version,c.wording);
 update hag_private.hag_contact_methods set verified_at=clock_timestamp() where id=m;
 update hag_private.sms_consent_cycles set confirmed_at=clock_timestamp(),confirm_sid=p_sid where id=c.id;
 insert into hag_private.sms_cycle_ack(cycle_id,method_id) values(c.id,m);
 return true;
end$function$;
-- Invoked only by the existing authenticated owner RPC after its MFA and closed-gate checks.
create function hag_private.sms_owner_active_reconsent(p_action text,p_actor uuid,p_method uuid,p_revision bigint,p_request uuid,p_hash text,p_sports text[],p_updates text[],p_adult boolean,p_consent boolean) returns jsonb
language plpgsql set search_path='' as $$
declare dest text; m uuid; old_cycle uuid; r record; v_review_id uuid; t timestamptz; expiry timestamptz; available boolean;
begin
 if p_actor is null or p_actor is distinct from auth.uid() or p_action not in ('inspect-active','stage-active') then return jsonb_build_object('ok',false,'reason','hold');end if;
 select (array_agg(cm.id))[1] into m from hag_private.hag_contact_methods cm
 where cm.channel='sms' and hag_private.sms_active_renewal_prior(p_actor,cm.id,clock_timestamp()) is not null
 having count(*)=1;
 if m is null or (p_action='stage-active' and m is distinct from p_method) then return jsonb_build_object('ok',false,'reason','hold');end if;
 select destination into dest from hag_private.hag_contact_methods where id=m and channel='sms';
 if dest is null then return jsonb_build_object('ok',false,'reason','hold');end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||dest,0));
 select p.revision,p.sports,p.update_types into r from hag_private.sport_preferences p join hag_private.hag_contact_methods cm on cm.id=p.method_id where p.method_id=m and cm.destination=dest and cm.channel='sms' and p.status='active' for update of p,cm;
 if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 old_cycle:=hag_private.sms_active_renewal_prior(p_actor,m,clock_timestamp());
 if old_cycle is null or exists(select 1 from hag_private.sms_review_queue u join hag_private.sms_provider_events e on e.message_sid=u.message_sid where e.destination=dest and u.resolved_at is null) then return jsonb_build_object('ok',false,'reason','hold');end if;
 available:=hag_private.sms_active_renewal_release_ready() and hag_private.sms_il_renewal_window_ready(m,clock_timestamp()) and hag_private.sms_owner_pilot_open(p_actor,m,null,null)
 and not exists(select 1 from hag_private.sms_cycle_review q join hag_private.sms_cycle_gate g on g.singleton where q.reviewer=p_actor and q.method_id=m and q.reviewed_at>=g.pilot_started_at);
 if p_action='inspect-active' then
  return jsonb_build_object('ok',true,'action','inspect-active','method',m,'revision',r.revision,'last4',right(dest,4),'sports',r.sports,'updates',r.update_types,'evidenceKind','active_expired_ack','priorRetained',true,'stopRetained',false,'withdrawn',false,'stageAvailable',available);
 end if;
 if not available or p_revision is distinct from r.revision or p_adult is distinct from true or p_consent is distinct from true or p_sports is distinct from r.sports or p_updates is distinct from r.update_types then return jsonb_build_object('ok',false,'reason','hold');end if;
 t:=clock_timestamp();
 select least(t+interval '15 minutes',g.pilot_expires_at) into expiry from hag_private.sms_cycle_gate g where singleton;
 if expiry is null or expiry<=t then return jsonb_build_object('ok',false,'reason','hold');end if;
 v_review_id:=gen_random_uuid();
 insert into hag_private.sms_cycle_review(id,method_id,revision,blocked_at,unblocked_at,reviewer,reviewed_at,expires_at,evidence_ref,evidence_kind,prior_cycle_id)
 values(v_review_id,m,r.revision,null,null,p_actor,t,expiry,'expired-ack-renewal:'||old_cycle::text,'active_expired_ack',old_cycle);
 if not hag_private.sms_cycle_stage(v_review_id,p_request,dest,true,true,'hag-sports-v1',p_sports,p_updates,p_hash) then raise exception 'Consent staging unavailable';end if;
 select c.expires_at into expiry from hag_private.sms_consent_cycles c where c.review_id=v_review_id and c.request_id=p_request;
 if expiry is null then raise exception 'Consent staging unavailable';end if;
 return jsonb_build_object('ok',true,'action','stage-active','expiresAt',expiry,'evidenceKind','active_expired_ack','priorRetained',true,'stopRetained',false,'withdrawn',false);
end
$$;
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
 if not coalesce((p_action in ('inspect','inspect-active') and p_method is null and p_revision is null and p_request is null and p_hash is null and p_sports is null and p_updates is null and p_adult=false and p_consent=false) or (p_action in ('stage','stage-active') and p_method is not null and p_revision>0 and p_request is not null and p_hash ~ '^[a-f0-9]{64}$' and p_adult=true and p_consent=true and hag_private.sport_selection_valid(p_sports,p_updates)),false) then raise exception 'Invalid consent request' using errcode='22023';end if;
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
 if p_action in ('inspect-active','stage-active') then return hag_private.sms_owner_active_reconsent(p_action,actor,p_method,p_revision,p_request,p_hash,p_sports,p_updates,p_adult,p_consent);end if;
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
revoke all on function hag_private.sms_active_renewal_release_ready(),hag_private.sms_active_renewal_prior_for_review(uuid,uuid,timestamptz,uuid),hag_private.sms_active_review_eligible(uuid,text),hag_private.sms_owner_active_reconsent(text,uuid,uuid,bigint,uuid,text,text[],text[],boolean,boolean) from public,anon,authenticated,service_role;
commit;

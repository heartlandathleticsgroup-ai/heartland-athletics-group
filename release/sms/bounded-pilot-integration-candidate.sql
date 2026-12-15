-- REVIEW ONLY: depends on exact PR142 renewal candidate, not independently installable.
-- No live authorization, no scheduler, native admission, provider, credential or gate changes.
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


 if exists(select 1 from (values ('sms_owner_reconsent',$expected$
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
end$expected$,'{postgres=X/postgres,authenticated=X/postgres}'),
('sms_owner_active_reconsent',$expected$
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
$expected$,'{postgres=X/postgres}'),
('sms_cycle_confirm',$expected$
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
end$expected$,'{postgres=X/postgres}')) v(name,body,acl) where not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hag_private' and p.proname=v.name and p.prosrc=v.body and p.proacl::text=v.acl and pg_get_userbyid(p.proowner)='postgres')) then raise exception 'PR142 integration dependency mismatch';end if;
 if not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hag_private' and p.proname='sms_practical_take_rpc_core' and md5(pg_get_functiondef(p.oid))='56ed2b61e32a271cecdf862a17e2bd93' and p.proacl::text='{postgres=X/postgres}' and pg_get_userbyid(p.proowner)='postgres') then raise exception 'Reviewed worker claim changed';end if;
end $guard$;
-- Separate hard hold. The PR142 hard hold also remains false. Neither can be opened
-- through settings, by this migration, or by the existing owner form.
create function hag_private.sms_bounded_delivery_ready() returns boolean language sql immutable set search_path='' as $$select false$$;
create table hag_private.sms_bounded_pilot(
 singleton boolean primary key check(singleton),
 owner_actor uuid not null,
 method_id uuid not null references hag_private.hag_contact_methods(id) on delete restrict,
 review_id uuid not null unique references hag_private.sms_cycle_review(id) on delete restrict,
 request_id uuid not null unique,
 approved_at timestamptz not null,
 approval_expires_at timestamptz not null check(approval_expires_at>approved_at and approval_expires_at<=approved_at+interval '30 minutes'),
 template_digest bytea not null check(octet_length(template_digest)=32),
 segments int not null check(segments=2),
 cycle_id uuid unique references hag_private.sms_consent_cycles(id) on delete restrict,
 join_sid text unique references hag_private.sms_provider_events(message_sid) on delete restrict,
 confirmed_revision bigint,
 delivery_expires_at timestamptz,
 consumed_at timestamptz,
 ticket uuid unique,
 check((join_sid is null and confirmed_revision is null and delivery_expires_at is null) or (join_sid is not null and cycle_id is not null and confirmed_revision is not null and delivery_expires_at is not null and delivery_expires_at<=approval_expires_at and delivery_expires_at>approved_at)),
 check(consumed_at is null or (join_sid is not null and consumed_at>=approved_at and consumed_at<delivery_expires_at)),
 check(ticket is null or consumed_at is not null)
);
alter table hag_private.sms_bounded_pilot enable row level security;
revoke all on hag_private.sms_bounded_pilot from public,anon,authenticated,service_role;
create function hag_private.sms_bounded_template_digest() returns bytea language sql immutable set search_path='' as $$select extensions.digest(convert_to('Heartland Athletics Group: Your text subscription is confirmed! You''ll receive updates based on your selected interests. Msg frequency varies. Msg & data rates may apply. Reply STOP to opt out or HELP for help.','UTF8'),'sha256')$$;
create or replace function hag_private.sms_owner_active_reconsent(p_action text,p_actor uuid,p_method uuid,p_revision bigint,p_request uuid,p_hash text,p_sports text[],p_updates text[],p_adult boolean,p_consent boolean) returns jsonb
language plpgsql set search_path='' as $$
declare dest text; m uuid; old_cycle uuid; r record; v_review_id uuid; t timestamptz; expiry timestamptz; available boolean;
begin
 if p_actor is null or p_actor is distinct from auth.uid() or p_action not in ('inspect-active','stage-active-pilot') then return jsonb_build_object('ok',false,'reason','hold');end if;
 select (array_agg(cm.id))[1] into m from hag_private.hag_contact_methods cm
 where cm.channel='sms' and hag_private.sms_active_renewal_prior(p_actor,cm.id,clock_timestamp()) is not null
 having count(*)=1;
 if m is null or (p_action='stage-active-pilot' and m is distinct from p_method) then return jsonb_build_object('ok',false,'reason','hold');end if;
 select destination into dest from hag_private.hag_contact_methods where id=m and channel='sms';
 if dest is null then return jsonb_build_object('ok',false,'reason','hold');end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||dest,0));
 select p.revision,p.sports,p.update_types into r from hag_private.sport_preferences p join hag_private.hag_contact_methods cm on cm.id=p.method_id where p.method_id=m and cm.destination=dest and cm.channel='sms' and p.status='active' for update of p,cm;
 if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 old_cycle:=hag_private.sms_active_renewal_prior(p_actor,m,clock_timestamp());
 if old_cycle is null or exists(select 1 from hag_private.sms_review_queue u join hag_private.sms_provider_events e on e.message_sid=u.message_sid where e.destination=dest and u.resolved_at is null) then return jsonb_build_object('ok',false,'reason','hold');end if;
 available:=hag_private.sms_bounded_delivery_ready() and not exists(select 1 from hag_private.sms_bounded_pilot) and hag_private.sms_active_renewal_release_ready() and hag_private.sms_il_renewal_window_ready(m,clock_timestamp()) and hag_private.sms_owner_pilot_open(p_actor,m,null,null)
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
 -- Explicit stage-active-pilot action is separate from a plain consent request.
 -- Existing outer RPC enforces fresh MFA; approval is recorded before staging.
 insert into hag_private.sms_bounded_pilot(singleton,owner_actor,method_id,review_id,request_id,approved_at,approval_expires_at,template_digest,segments)
 values(true,p_actor,m,v_review_id,p_request,t,t+interval '30 minutes',hag_private.sms_bounded_template_digest(),2);
 if not hag_private.sms_cycle_stage(v_review_id,p_request,dest,true,true,'hag-sports-v1',p_sports,p_updates,p_hash) then raise exception 'Consent staging unavailable';end if;
 update hag_private.sms_bounded_pilot b set cycle_id=c.id from hag_private.sms_consent_cycles c where b.singleton and b.review_id=v_review_id and b.request_id=p_request and c.review_id=b.review_id and c.request_id=b.request_id and c.method_id=b.method_id and c.requested_at>=b.approved_at and c.confirmed_at is null;
 if not found then raise exception 'Pilot consent binding unavailable';end if;
 select c.expires_at into expiry from hag_private.sms_consent_cycles c where c.review_id=v_review_id and c.request_id=p_request;
 if expiry is null then raise exception 'Consent staging unavailable';end if;
 return jsonb_build_object('ok',true,'action','stage-active-pilot','expiresAt',expiry,'evidenceKind','active_expired_ack','priorRetained',true,'stopRetained',false,'withdrawn',false);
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
 if not coalesce((p_action in ('inspect','inspect-active') and p_method is null and p_revision is null and p_request is null and p_hash is null and p_sports is null and p_updates is null and p_adult=false and p_consent=false) or (p_action in ('stage','stage-active-pilot') and p_method is not null and p_revision>0 and p_request is not null and p_hash ~ '^[a-f0-9]{64}$' and p_adult=true and p_consent=true and hag_private.sport_selection_valid(p_sports,p_updates)),false) then raise exception 'Invalid consent request' using errcode='22023';end if;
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
 if active_renewal and (not hag_private.sms_bounded_delivery_ready() or not exists(select 1 from hag_private.sms_bounded_pilot b join hag_private.sms_cycle_review r on r.id=b.review_id where b.singleton and b.cycle_id=c.id and b.method_id=c.method_id and b.request_id=c.request_id and b.review_id=c.review_id and b.owner_actor=r.reviewer and b.approved_at<=c.requested_at and b.approval_expires_at>clock_timestamp() and b.join_sid is null and b.consumed_at is null and b.template_digest=hag_private.sms_bounded_template_digest())) then return false;end if;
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
 if active_renewal then
  update hag_private.sms_bounded_pilot b set join_sid=p_sid,confirmed_revision=rev,delivery_expires_at=least(b.approval_expires_at,x.confirmed_at+interval '15 minutes')
  from hag_private.sms_consent_cycles x where b.singleton and b.cycle_id=x.id and x.id=c.id and b.join_sid is null and b.consumed_at is null and x.confirm_sid=p_sid and x.confirmed_at is not null;
  if not found then raise exception 'Pilot JOIN binding unavailable';end if;
 end if;
 return true;
end$function$;
CREATE OR REPLACE FUNCTION hag_private.sms_practical_take_rpc_core(p_nonce uuid, p_proof text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare w hag_private.sms_practical_wakes; b hag_private.sms_bounded_pilot; c uuid;t uuid;m uuid;d text; now_at timestamptz;
begin
 if not hag_private.sms_bounded_delivery_ready() then return null;end if;
 -- Existing authenticated native RPC and private wake are still required.
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated' or auth.uid() is null or not exists(select 1 from hag_private.sms_native_machine_lanes where lane='ack' and enabled and user_id=auth.uid()) then return null;end if;
 if p_nonce is null or p_proof is null or p_proof !~ '^[a-f0-9]{64}$' then return null;end if;
 perform 1 from hag_private.sms_cycle_gate where singleton and enabled for share;if not found then return null;end if;
 perform 1 from hag_private.sms_enrollment_gate where singleton and not enabled for share;if not found then return null;end if;
 perform 1 from hag_private.sms_release_gate where singleton and enabled for share;if not found then return null;end if;
 perform 1 from hag_private.sms_practical_gate where singleton and enabled for share;if not found then return null;end if;
 if not exists(select 1 from hag_private.sms_fixed_rpc_gate where singleton and machine_enabled and not intake_enabled)
 or not exists(select 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled)
 or exists(select 1 from hag_private.sms_native_machine_lanes where lane='campaign' and enabled)
 or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=2 and monthly_segments=2) then return null;end if;
 select * into w from hag_private.sms_practical_wakes where nonce=p_nonce and lane='ack' for update;
 if w.nonce is null or w.consumed_at is not null or w.expires_at<=clock_timestamp() or w.proof_hash<>extensions.digest(p_proof,'sha256') then return null;end if;
 update hag_private.sms_practical_wakes set consumed_at=clock_timestamp() where nonce=p_nonce;
 -- Never scan the queue or fall back to a legacy recipient. Read exact scope,
 -- then use the existing recipient lock order before locking authorization.
 select x.method_id,cm.destination into m,d from hag_private.sms_bounded_pilot x join hag_private.hag_contact_methods cm on cm.id=x.method_id where x.singleton and x.consumed_at is null;
 if m is null or d is null then return null;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||d,0));
 select * into b from hag_private.sms_bounded_pilot where singleton and method_id=m for update;
 now_at:=clock_timestamp();
 if b.cycle_id is null or b.join_sid is null or b.consumed_at is not null or b.delivery_expires_at is null or b.delivery_expires_at<=now_at or b.template_digest is distinct from hag_private.sms_bounded_template_digest() then return null;end if;
 select x.id into c from hag_private.sms_consent_cycles x
 join hag_private.sms_cycle_review r on r.id=x.review_id and r.method_id=x.method_id and r.reviewer=b.owner_actor and r.evidence_kind='active_expired_ack'
 join hag_private.sms_cycle_ack a on a.cycle_id=x.id and a.method_id=x.method_id
 join hag_private.sport_preferences p on p.method_id=x.method_id and p.revision=b.confirmed_revision
 join hag_private.sms_provider_events j on j.message_sid=b.join_sid and j.destination=d and j.kind='join'
 where x.id=b.cycle_id and x.method_id=m and x.review_id=b.review_id and x.request_id=b.request_id and x.confirm_sid=b.join_sid
 and b.approved_at<=x.requested_at and x.confirmed_at>=x.requested_at and x.confirmed_at<=now_at
 and b.confirmed_revision=x.revision+2 and b.delivery_expires_at<=x.confirmed_at+interval '15 minutes'
 and p.status='active' and p.sports=x.sports and p.update_types=x.updates
 and a.state='queued' and a.ticket is null and a.reserved_at is null and a.started_at is null and a.provider_sid is null and not a.review_required
 and hag_private.sms_cycle_send_eligible(x.id)
 and hag_private.sms_quiet_allowed(m,now_at) and hag_private.sms_quiet_allowed(m,b.delivery_expires_at-interval '1 microsecond')
 and exists(select 1 from hag_private.sms_recipient_timezone z join hag_private.sms_jurisdiction_policy jp on jp.jurisdiction=z.jurisdiction where z.method_id=m and z.jurisdiction='IL' and z.zone='America/Chicago' and jp.opens_at=time '09:00' and jp.closes_at=time '19:00' and jp.allowed_weekdays @> array[1,2,3,4,5,6,7] and jp.review_expires_at>b.delivery_expires_at)
 and not exists(select 1 from hag_private.sms_consent_cycles n where n.method_id=m and n.revision>x.revision)
 and not exists(select 1 from hag_private.sms_practical_attempts x where x.method_id=m);
 if c is null or not hag_private.subscription_allow('sms-ack-minute','all',1,1) then return null;end if;
 -- Consume before reserve/start: failure is terminal for this pilot, not a retry.
 update hag_private.sms_bounded_pilot set consumed_at=clock_timestamp() where singleton and consumed_at is null and delivery_expires_at>clock_timestamp();
 if not found then return null;end if;
 t:=hag_private.sms_cycle_claim(c);
 if t is null or not hag_private.sms_cycle_start(t) then return null;end if;
 update hag_private.sms_bounded_pilot set ticket=t where singleton;
 insert into hag_private.sms_practical_attempts(ticket,lane,method_id,wake) values(t,'cycle',m,p_nonce);
 -- Do not return a ticket after scope expiry even if the reservation succeeded.
 if clock_timestamp()>=b.delivery_expires_at or not hag_private.sms_quiet_allowed(m,clock_timestamp()) then
  perform hag_private.sms_practical_finish_rpc_core(t,'held',null,null);
  return null;
 end if;
 return jsonb_build_object('ticket',t,'lane','cycle','destination',d);
end$function$;
revoke all on function hag_private.sms_bounded_delivery_ready(),hag_private.sms_bounded_template_digest() from public,anon,authenticated,service_role;
commit;

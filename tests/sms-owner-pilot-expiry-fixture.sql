-- New admission-fence tests only; disposable synthetic catalog.
create role authenticator nologin;create role authenticated nologin;create role anon nologin;create role service_role nologin;
grant authenticated,anon to authenticator;
create schema hag_private;create schema auth;grant usage on schema hag_private,auth to authenticated;
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('fixture.uid',true),'')::uuid$$;
create function hag_private.gmail_admin_proof() returns jsonb language sql stable as $$select case when current_setting('fixture.fresh',true)='yes' then jsonb_build_object('actor',auth.uid()) end$$;
create function hag_private.sport_selection_valid(text[],text[]) returns boolean language sql as $$select true$$;
create function hag_private.sms_cycle_stage(uuid,uuid,text,boolean,boolean,text,text[],text[],text) returns boolean language sql as $$select false$$;
create table hag_private.sms_cycle_gate(singleton boolean primary key,enabled boolean not null);
create table hag_private.sms_enrollment_gate(singleton boolean,enabled boolean);
create table hag_private.sms_fixed_rpc_gate(singleton boolean,intake_enabled boolean,machine_enabled boolean);
create table hag_private.sms_release_gate(singleton boolean,enabled boolean);
create table hag_private.sms_practical_gate(singleton boolean,enabled boolean);
create table hag_private.sms_budget_limits(singleton boolean,daily_segments integer,monthly_segments integer);
create table hag_private.campaign_channel_gate(channel text,enabled boolean);
create table hag_private.sms_native_machine_lanes(lane text,enabled boolean);
create table hag_private.sms_invalid_join_review_audit(actor uuid,method_id uuid,message_sid text,revision bigint,blocked_at timestamptz,unblocked_at timestamptz,decision text);
create table hag_private.sms_review_queue(message_sid text,resolved_at timestamptz);
create table hag_private.hag_contact_methods(id uuid,channel text,destination text,verified_at timestamptz);
create table hag_private.sport_preferences(method_id uuid,status text,revision bigint,sports text[],update_types text[]);
create table hag_private.sms_provider_blocks(destination text,blocked_at timestamptz,provider_unblocked_at timestamptz);
create table hag_private.hag_suppressions(contact_method_id uuid,reason text,active boolean);
create table hag_private.hag_subscriptions(contact_method_id uuid,status text);
create table hag_private.sms_provider_events(message_sid text,destination text);
create table hag_private.sms_join_pending(destination text);
create table hag_private.sms_cycle_review(id uuid,method_id uuid,revision bigint,blocked_at timestamptz,unblocked_at timestamptz,reviewer uuid,reviewed_at timestamptz,expires_at timestamptz,evidence_ref text);
create table hag_private.sms_consent_cycles(method_id uuid,revision bigint,confirmed_at timestamptz,expires_at timestamptz,review_id uuid,request_id uuid);
create table hag_private.sms_confirmation_outbox(method_id uuid,state text);
create table hag_private.sms_cycle_ack(method_id uuid,state text);
create table hag_private.campaign_delivery_queue(method_id uuid,channel text,state text);
insert into hag_private.sms_cycle_gate values(true,false);
insert into hag_private.sms_enrollment_gate values(true,false);
insert into hag_private.sms_fixed_rpc_gate values(true,false,true);
insert into hag_private.sms_release_gate values(true,false);
insert into hag_private.sms_practical_gate values(true,false);
insert into hag_private.sms_budget_limits values(true,0,0);
insert into hag_private.campaign_channel_gate values('sms',false);
insert into hag_private.sms_native_machine_lanes values('inbound',true),('receipts',true),('ack',false),('campaign',false);
insert into hag_private.hag_contact_methods values('00000000-0000-4000-8000-000000000001','sms','+12025550100',now());
insert into hag_private.sport_preferences values('00000000-0000-4000-8000-000000000001','withdrawn',3,array['basketball'],array['general']);
insert into hag_private.sms_invalid_join_review_audit values('00000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001','synthetic',3,now()-interval '2 hours',now()-interval '1 hour','invalid-join-not-opt-out');
insert into hag_private.sms_review_queue values('synthetic',now());
insert into hag_private.sms_provider_blocks select '+12025550100',blocked_at,unblocked_at from hag_private.sms_invalid_join_review_audit;
insert into hag_private.hag_suppressions values('00000000-0000-4000-8000-000000000001','stop',true);
\ir ../release/sms/owner-pilot-expiry-candidate.sql
-- All fixture gate modifications below are synthetic.
do $$begin
 if has_function_privilege('authenticated','hag_private.sms_owner_pilot_open(uuid,uuid,timestamptz,timestamptz)','EXECUTE') or has_function_privilege('anon','hag_private.sms_owner_pilot_open(uuid,uuid,timestamptz,timestamptz)','EXECUTE') then raise exception 'unexpected grant';end if;
 begin update hag_private.sms_cycle_gate set enabled=true;raise exception 'unscoped activation accepted';exception when check_violation then null;end;
end$$;
update hag_private.sms_enrollment_gate set enabled=true;
update hag_private.sms_cycle_gate set enabled=true,pilot_actor='00000000-0000-4000-8000-000000000002',pilot_method='00000000-0000-4000-8000-000000000001',pilot_started_at=now()-interval '1 minute',pilot_expires_at=now()+interval '10 minutes';
insert into hag_private.sms_cycle_review select '00000000-0000-4000-8000-000000000003',method_id,revision,blocked_at,unblocked_at,actor,now(),now()+interval '5 minutes','synthetic' from hag_private.sms_invalid_join_review_audit;
do $$declare a uuid:='00000000-0000-4000-8000-000000000002';m uuid:='00000000-0000-4000-8000-000000000001';r uuid:='00000000-0000-4000-8000-000000000003';begin
 if not hag_private.sms_owner_pilot_open(a,m,null,null) or not hag_private.sms_cycle_eligible(r,'+12025550100') then raise exception 'bounded fixture denied';end if;
 if hag_private.sms_owner_pilot_open(m,a,null,null) or hag_private.sms_owner_pilot_open(a,m,now()-interval '2 minutes',now()+interval '5 minutes') or hag_private.sms_owner_pilot_open(a,m,now(),now()+interval '20 minutes') then raise exception 'scope fence failed';end if;
end$$;
grant execute on function hag_private.sms_owner_reconsent(text,uuid,bigint,uuid,text,text[],text[],boolean,boolean) to authenticated;
set session authorization authenticator;set role authenticated;set fixture.uid='00000000-0000-4000-8000-000000000002';set fixture.fresh='yes';
-- Existing review consumes the lease; no second stage allowed.
do $$begin if hag_private.sms_owner_reconsent('inspect',null,null,null,null,null,null,false,false)->>'stageAvailable' is distinct from 'false' then raise exception 'second request admitted';end if;end$$;
reset role;reset session authorization;
update hag_private.sms_cycle_gate set pilot_started_at=now()-interval '15 minutes',pilot_expires_at=now()-interval '1 second';
do $$begin if hag_private.sms_cycle_eligible('00000000-0000-4000-8000-000000000003','+12025550100') or hag_private.sms_owner_pilot_open('00000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001',null,null) then raise exception 'expired lease admitted';end if;end$$;
do $$begin if not exists(select 1 from hag_private.hag_suppressions where active and reason='stop') or exists(select 1 from hag_private.sms_consent_cycles) or exists(select 1 from hag_private.sms_cycle_ack) then raise exception 'unexpected consent mutation';end if;end$$;
\echo PASS: scoped hard expiry and single-request owner admission fences

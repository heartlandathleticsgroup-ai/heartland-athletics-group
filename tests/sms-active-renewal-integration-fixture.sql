-- Synthetic disposable PostgreSQL; no real recipients, provider requests or sends.
create role anon nologin;create role authenticated nologin;create role service_role nologin;
create schema hag_private;
create table hag_private.sms_cycle_gate(singleton boolean,enabled boolean);
create table hag_private.sms_enrollment_gate(singleton boolean,enabled boolean);
create table hag_private.sms_fixed_rpc_gate(singleton boolean,intake_enabled boolean,machine_enabled boolean);
create table hag_private.sms_release_gate(singleton boolean,enabled boolean);
create table hag_private.sms_practical_gate(singleton boolean,enabled boolean);
create table hag_private.sms_budget_limits(singleton boolean,daily_segments int,monthly_segments int);
create table hag_private.campaign_channel_gate(channel text,enabled boolean);
create table hag_private.sms_native_machine_lanes(lane text,enabled boolean);
create table hag_private.sms_join_pending(destination text);
create table hag_private.sms_consent_cycles(id uuid,method_id uuid,review_id uuid,revision bigint,sports text[],updates text[],confirmed_at timestamptz,expires_at timestamptz);
create table hag_private.sms_cycle_review(id uuid,method_id uuid,reviewer uuid);
create table hag_private.sms_cycle_ack(cycle_id uuid,method_id uuid,state text,finished_at timestamptz,ticket uuid,reserved_at timestamptz,started_at timestamptz,provider_sid text,delivery_status text,review_required boolean);
create table hag_private.hag_contact_methods(id uuid,channel text,destination text,verified_at timestamptz);
create table hag_private.sport_preferences(method_id uuid,status text,revision bigint,sports text[],update_types text[]);
create table hag_private.hag_subscriptions(contact_method_id uuid,status text);
create table hag_private.hag_suppressions(contact_method_id uuid,active boolean);
create table hag_private.sms_provider_blocks(destination text);
create table hag_private.sms_confirmation_outbox(method_id uuid,state text);
create table hag_private.campaign_delivery_queue(ticket uuid,method_id uuid,channel text,state text);
create table hag_private.campaign_send_authorization(dummy int);
create table hag_private.campaign_unit_reservations(dummy int);
create table hag_private.subscription_email_limits(dummy int);
create table hag_private.gmail_connection(dummy int);
create table hag_private.campaign_email_sender_review(dummy int);
create table hag_private.sms_recipient_timezone(method_id uuid,zone text,jurisdiction text,verified_by uuid,verified_at timestamptz);
create table hag_private.sms_jurisdiction_policy(jurisdiction text,opens_at time,closes_at time,allowed_weekdays int[],review_expires_at timestamptz);
create table hag_private.sport_campaign_reviews(id uuid,draft_id uuid,draft_revision bigint,state text);
create table hag_private.sport_campaign_plans(id uuid,channel text,targets jsonb);
create table hag_private.sport_announcement_drafts(id uuid,revision bigint,channel text,targets jsonb);
create table hag_private.sport_campaign_plan_recipients(campaign_id uuid,method_id uuid,preference_revision bigint);
create function hag_private.sport_audience_union(jsonb,text) returns table(method_id uuid) language sql as $$select id from hag_private.hag_contact_methods where channel=$2$$;
create function hag_private.sms_geography_admitted(text) returns boolean language sql as $$select $1 like '+1217%'$$;
create function hag_private.sms_us_jurisdiction(text) returns boolean language sql as $$select $1='IL'$$;
insert into hag_private.sms_cycle_gate values(true,false);
insert into hag_private.sms_enrollment_gate values(true,false);
insert into hag_private.sms_fixed_rpc_gate values(true,false,true);
insert into hag_private.sms_release_gate values(true,false);
insert into hag_private.sms_practical_gate values(true,false);
insert into hag_private.sms_budget_limits values(true,0,0);
insert into hag_private.campaign_channel_gate values('sms',false);
insert into hag_private.sms_native_machine_lanes values('inbound',true),('receipts',true),('ack',false),('campaign',false);
-- Only prior migrations are installed into the disposable fixture, not their previous test suites.
create role authenticator nologin;grant authenticated to authenticator;
create schema auth;grant usage on schema auth,hag_private to authenticated;
create schema extensions;create extension pgcrypto with schema extensions;
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('fixture.uid',true),'')::uuid$$;
create function hag_private.gmail_admin_proof() returns jsonb language sql stable as $$select case when current_setting('fixture.fresh',true)='yes' then jsonb_build_object('actor',auth.uid()) end$$;
alter table hag_private.sms_cycle_gate add column pilot_actor uuid,add column pilot_method uuid,add column pilot_started_at timestamptz,add column pilot_expires_at timestamptz;
alter table hag_private.sms_cycle_review add primary key(id),alter column method_id set not null,add column revision bigint not null,add column blocked_at timestamptz not null,add column unblocked_at timestamptz not null,add column reviewed_at timestamptz not null,add column expires_at timestamptz not null,add column evidence_ref text not null,add check(unblocked_at>=blocked_at),add check(expires_at>reviewed_at);
alter table hag_private.sms_consent_cycles add primary key(id),alter column method_id set not null,alter column review_id set not null,add unique(review_id),add foreign key(review_id) references hag_private.sms_cycle_review(id),add column request_id uuid unique,add column code_hash bytea unique,add column version text,add column wording text,add column requested_at timestamptz,add column confirm_sid text unique;
alter table hag_private.sms_cycle_ack add primary key(cycle_id),alter column state set default 'queued',alter column review_required set default false;
alter table hag_private.sport_preferences add column updated_at timestamptz;
alter table hag_private.hag_suppressions add column reason text;
alter table hag_private.hag_subscriptions add column id uuid default gen_random_uuid(),add column channel text,add column topic_code text,add column confirmation_event_id uuid,add unique(contact_method_id,topic_code);
alter table hag_private.sms_provider_blocks add column blocked_at timestamptz,add column provider_unblocked_at timestamptz;
create table hag_private.sms_provider_events(message_sid text primary key,destination text,kind text);
create table hag_private.sms_review_queue(message_sid text,resolved_at timestamptz);
create table hag_private.sms_invalid_join_review_audit(actor uuid,method_id uuid,message_sid text,revision bigint,blocked_at timestamptz,unblocked_at timestamptz,decision text);
create table hag_private.sport_update_types(code text,legacy_topic text);
create table hag_private.subscription_capabilities(method_id uuid,purpose text,used_at timestamptz);
create table hag_private.hag_consent_events(id uuid default gen_random_uuid(),subscription_id uuid,event_kind text,consent_version text,consent_text text,source text,channel text);
create table hag_private.sport_consent_events(method_id uuid,revision bigint,channel text,sports text[],update_types text[],event_kind text,version text,wording text);
create function hag_private.sport_selection_valid(text[],text[]) returns boolean language sql as $$select cardinality($1)>0 and cardinality($2)>0$$;
create function hag_private.subscription_issue_budget(text,text) returns boolean language sql as $$select true$$;
create function hag_private.sport_wording(text) returns text language sql as $$select 'synthetic sport wording'::text$$;
create function hag_private.subscription_wording(text) returns text language sql as $$select 'synthetic subscription wording'::text$$;
create function hag_private.subscription_topics_valid(text[]) returns boolean language sql as $$select cardinality($1)>0$$;
create function hag_private.sms_inbound_event(text,text,text,text,text) returns boolean language sql as $$select false$$;
\ir sms-fresh-renewal-baseline.sql
\ir ../release/sms/fresh-renewal-preparation-candidate.sql
\ir sms-active-renewal-integration-baseline.sql
\ir ../release/sms/active-renewal-integration-candidate.sql
insert into hag_private.hag_contact_methods values('00000000-0000-4000-8000-000000000001','sms','+12175550123',now()-interval '2 hours');
insert into hag_private.sport_preferences(method_id,status,revision,sports,update_types) values('00000000-0000-4000-8000-000000000001','active',5,array['basketball'],array['general']);
insert into hag_private.sms_cycle_review(id,method_id,reviewer,revision,blocked_at,unblocked_at,reviewed_at,expires_at,evidence_ref) values('00000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000099',3,now()-interval '3 hours',now()-interval '2 hours',now()-interval '2 hours',now()-interval '105 minutes','synthetic original');
insert into hag_private.sms_consent_cycles(id,method_id,review_id,revision,sports,updates,confirmed_at,expires_at,request_id,code_hash) values('00000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003',3,array['basketball'],array['general'],now()-interval '110 minutes',now()-interval '105 minutes',gen_random_uuid(),extensions.digest('old synthetic code','sha256'));
insert into hag_private.sms_cycle_ack(cycle_id,method_id,state,finished_at) values('00000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000001','cancelled',now()-interval '90 minutes');
insert into hag_private.hag_subscriptions(contact_method_id,status,channel,topic_code) values('00000000-0000-4000-8000-000000000001','active','sms','general');
insert into hag_private.hag_suppressions(contact_method_id,active,reason) values('00000000-0000-4000-8000-000000000001',false,'stop');
insert into hag_private.sport_update_types values('general','general');
update hag_private.sms_enrollment_gate set enabled=true;
update hag_private.sms_cycle_gate set enabled=true,pilot_actor='00000000-0000-4000-8000-000000000099',pilot_method='00000000-0000-4000-8000-000000000001',pilot_started_at=clock_timestamp()-interval '1 minute',pilot_expires_at=clock_timestamp()+interval '10 minutes';
select set_config('fixture.hash',encode(extensions.digest('abcdef1234567890abcdef12','sha256'),'hex'),false);
set session authorization authenticator;set role authenticated;set fixture.uid='00000000-0000-4000-8000-000000000099';set fixture.fresh='yes';
do $$declare v jsonb;begin
 v:=hag_private.sms_owner_reconsent('inspect-active',null,null,null,null,null,null,false,false);
 if v->>'ok' is distinct from 'true' or v->>'stageAvailable' is distinct from 'false' or v->>'evidenceKind' is distinct from 'active_expired_ack' then raise exception 'Dormant review not held';end if;
 if hag_private.sms_owner_reconsent('stage-active',(v->>'method')::uuid,(v->>'revision')::bigint,gen_random_uuid(),current_setting('fixture.hash'),array['basketball'],array['general'],true,true)->>'ok' is distinct from 'false' then raise exception 'Hard hold bypassed';end if;
end$$;
reset role;reset session authorization;
-- Test ONLY: synthetic policy and delivery prerequisite substitution inside the isolated DB.
-- The shipped migration permanently returns false; neither fixture helper is a live deployment.
create or replace function hag_private.sms_active_renewal_release_ready() returns boolean language sql immutable set search_path='' as $$select true$$;
create or replace function hag_private.sms_il_renewal_window_ready(p_method uuid,p_at timestamptz) returns boolean language sql stable set search_path='' as $$select true$$;
set session authorization authenticator;set role authenticated;set fixture.uid='00000000-0000-4000-8000-000000000099';set fixture.fresh='yes';
do $$declare v jsonb;w jsonb;begin
 v:=hag_private.sms_owner_reconsent('inspect-active',null,null,null,null,null,null,false,false);
 if v->>'stageAvailable' is distinct from 'true' then raise exception 'Synthetic active review denied';end if;
 begin perform hag_private.sms_owner_reconsent('stage-active',(v->>'method')::uuid,5,gen_random_uuid(),current_setting('fixture.hash'),array['basketball'],array['general'],true,false);raise exception 'Consent omitted';exception when invalid_parameter_value then null;end;
 if hag_private.sms_owner_reconsent('stage-active',(v->>'method')::uuid,5,gen_random_uuid(),current_setting('fixture.hash'),array['basketball'],array['enforcers'],true,true)->>'ok' is distinct from 'false' then raise exception 'Changed topics admitted';end if;
 w:=hag_private.sms_owner_reconsent('stage-active',(v->>'method')::uuid,5,gen_random_uuid(),current_setting('fixture.hash'),array['basketball'],array['general'],true,true);
 if w->>'ok' is distinct from 'true' or w->>'withdrawn' is distinct from 'false' then raise exception 'Synthetic stage failed';end if;
end$$;
reset role;reset session authorization;
do $$begin
 if (select count(*) from hag_private.sms_consent_cycles where confirmed_at is null)<>1 or (select count(*) from hag_private.sms_cycle_ack)<>1 or exists(select 1 from hag_private.sms_cycle_review where evidence_kind='active_expired_ack' and (blocked_at is not null or unblocked_at is not null)) then raise exception 'Staging changed original history';end if;
end$$;
-- Isolated database boundary of the existing signed inbound adapter; no provider request.
begin;
insert into hag_private.hag_suppressions(contact_method_id,active,reason) values('00000000-0000-4000-8000-000000000001',true,'stop');
do $$begin if hag_private.sms_cycle_confirm('+12175550123','abcdef1234567890abcdef12','SM'||repeat('9',32)) then raise exception 'Revocation race admitted';end if;end$$;
rollback;
do $$begin
 if not hag_private.sms_cycle_inbound('SM'||repeat('a',32),'+12175550123','join','abcdef1234567890abcdef12',null) then raise exception 'Synthetic JOIN failed';end if;
 if not hag_private.sms_cycle_inbound('SM'||repeat('a',32),'+12175550123','join','abcdef1234567890abcdef12',null) then raise exception 'Idempotent replay denied';end if;
 if (select count(*) from hag_private.sms_consent_cycles where confirmed_at is not null)<>2 or (select count(*) from hag_private.sms_cycle_ack where state='queued')<>1 or (select count(*) from hag_private.sms_cycle_ack where state='cancelled')<>1 or (select count(*) from hag_private.sport_consent_events)<>2 or (select revision from hag_private.sport_preferences)<>7 or (select count(*) from hag_private.hag_suppressions where not active and reason='stop')<>1 then raise exception 'New consent or original history mismatch';end if;
 if hag_private.sms_marketing_confirmation_complete('00000000-0000-4000-8000-000000000001') then raise exception 'Undelivered new ack permitted marketing';end if;
 if has_function_privilege('authenticated','hag_private.sms_owner_active_reconsent(text,uuid,uuid,bigint,uuid,text,text[],text[],boolean,boolean)','EXECUTE') then raise exception 'Unexpected helper grant';end if;
end$$;
\echo PASS: dormant release hold, synthetic active consent, same interests, revocation race, one new JOIN/ack and preserved history

\ir initial-location.sql
\ir subscriber-intake.sql
\ir sms-private-confirmation.sql
-- Synthetic disposable PostgreSQL; no real recipients, provider requests or sends.
-- The CI cluster hosts independent databases; roles are cluster-wide.
do $$begin
 if not exists(select 1 from pg_roles where rolname='anon') then create role anon nologin;end if;
 if not exists(select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin;end if;
 if not exists(select 1 from pg_roles where rolname='service_role') then create role service_role nologin;end if;
 if not exists(select 1 from pg_roles where rolname='authenticator') then create role authenticator nologin;end if;
end$$;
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
grant authenticated to authenticator;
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
\ir fixtures/pr142-active-renewal-baseline.sql
\ir fixtures/pr142-active-renewal-candidate.sql
insert into hag_private.hag_contact_methods values('00000000-0000-4000-8000-000000000001','sms','+12175550123',now()-interval '2 hours');
insert into hag_private.sport_preferences(method_id,status,revision,sports,update_types) values('00000000-0000-4000-8000-000000000001','active',5,array['basketball'],array['general']);
insert into hag_private.sms_cycle_review(id,method_id,reviewer,revision,blocked_at,unblocked_at,reviewed_at,expires_at,evidence_ref) values('00000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000099',3,now()-interval '3 hours',now()-interval '2 hours',now()-interval '2 hours',now()-interval '105 minutes','synthetic original');
insert into hag_private.sms_consent_cycles(id,method_id,review_id,revision,sports,updates,confirmed_at,expires_at,request_id,code_hash) values('00000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003',3,array['basketball'],array['general'],now()-interval '110 minutes',now()-interval '105 minutes',gen_random_uuid(),extensions.digest('old synthetic code','sha256'));
insert into hag_private.sms_cycle_ack(cycle_id,method_id,state,finished_at) values('00000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000001','cancelled',now()-interval '90 minutes');
insert into hag_private.hag_subscriptions(contact_method_id,status,channel,topic_code) values('00000000-0000-4000-8000-000000000001','active','sms','general');
insert into hag_private.hag_suppressions(contact_method_id,active,reason) values('00000000-0000-4000-8000-000000000001',false,'stop');
insert into hag_private.sport_update_types values('general','general');

-- Additional hosted-shaped relations for existing native claim and settlement.
alter table hag_private.hag_contact_methods add primary key(id);
alter table hag_private.sms_confirmation_outbox add column expires_at timestamptz,add column provider_sid text;
alter table hag_private.campaign_delivery_queue add column receipt text;
alter table hag_private.campaign_unit_reservations add column channel text,add column local_day date,add column local_month date,add column units int;
alter table hag_private.sms_native_machine_lanes add column user_id uuid;
create table hag_private.sms_cycle_budget_reservations(ticket uuid primary key,local_day date,local_month date,segments int);
create table hag_private.sms_budget_reservations(ticket uuid primary key,local_day date,local_month date,segments int);
create table hag_private.sms_practical_wakes(nonce uuid primary key,lane text,proof_hash bytea,issued_at timestamptz,expires_at timestamptz,consumed_at timestamptz);
create table hag_private.sms_practical_attempts(ticket uuid primary key,lane text,method_id uuid,wake uuid,outcome text,provider_sid text,error_code text,finished_at timestamptz);
create table hag_private.sms_fixed_slots(lane text primary key,issued_at timestamptz,consumed_at timestamptz);
create table hag_private.sms_native_machine_nonces(lane text,nonce uuid,expires_at timestamptz,primary key(lane,nonce));
create table hag_private.hag_staff(user_id uuid);
create table auth.users(id uuid primary key,email_confirmed_at timestamptz,is_anonymous boolean,banned_until timestamptz);
create table auth.sessions(id uuid primary key,user_id uuid,not_after timestamptz);
create function auth.jwt() returns jsonb language sql stable as $$select jsonb_build_object('session_id',current_setting('fixture.sid',true))$$;
create function hag_private.subscription_allow(text,text,int,int) returns boolean language sql as $$select true$$;
create function hag_private.campaign_block_sms(uuid,text) returns void language sql as $$select null::void$$;
create function hag_private.sms_finish_reconcile(uuid,text,text) returns boolean language sql as $$select false$$;
\ir fixtures/bounded-worker-hosted-baseline.sql
revoke all on function hag_private.sms_practical_take_rpc_core(uuid,text),hag_private.sms_practical_issue_wake(),hag_private.sms_cycle_claim(uuid),hag_private.sms_cycle_start(uuid),hag_private.sms_cycle_send_eligible(uuid),hag_private.sms_native_machine_admit(text,text,uuid,bigint,text),hag_private.sms_practical_finish_rpc_core(uuid,text,text,text),hag_private.sms_cycle_finish(uuid,text,text) from public,anon,authenticated,service_role;
revoke all on function public.hag_sms_native_machine(text,text,uuid,bigint,text) from public,anon,authenticated,service_role;
grant execute on function public.hag_sms_native_machine(text,text,uuid,bigint,text) to authenticated;
\ir ../release/sms/bounded-pilot-integration-candidate.sql
\if :{?preflight_setup}
\ir ../release/sms/bounded-pilot-preflight-candidate.sql
\endif
insert into hag_private.sms_recipient_timezone values('00000000-0000-4000-8000-000000000001','America/Chicago','IL','00000000-0000-4000-8000-000000000099',clock_timestamp()-interval '1 hour');
insert into hag_private.sms_jurisdiction_policy values('IL','09:00','19:00',array[1,2,3,4,5,6,7],clock_timestamp()+interval '1 day');
update hag_private.sms_enrollment_gate set enabled=true;
update hag_private.sms_cycle_gate set enabled=true,pilot_actor='00000000-0000-4000-8000-000000000099',pilot_method='00000000-0000-4000-8000-000000000001',pilot_started_at=clock_timestamp()-interval '1 minute',pilot_expires_at=clock_timestamp()+interval '10 minutes';
select set_config('fixture.hash',encode(extensions.digest('abcdef1234567890abcdef12','sha256'),'hex'),false);
set session authorization authenticator;set role authenticated;set fixture.uid='00000000-0000-4000-8000-000000000099';set fixture.fresh='yes';
do $$begin
 if hag_private.sms_owner_reconsent('stage-active-pilot','00000000-0000-4000-8000-000000000001',5,gen_random_uuid(),current_setting('fixture.hash'),array['basketball'],array['general'],true,true)->>'ok' is distinct from 'false' then raise exception 'Hard hold failed';end if;
end$$;
reset role;reset session authorization;
-- Real RPC authentication shape in synthetic fixture: no fresh MFA, no review.
set session authorization authenticator;set role authenticated;set fixture.uid='00000000-0000-4000-8000-000000000099';set fixture.fresh='no';
do $$begin
 begin perform hag_private.sms_owner_reconsent('inspect-active',null,null,null,null,null,null,false,false);
 raise exception 'Stale MFA admitted';exception when insufficient_privilege then null;end;
end$$;
reset role;reset session authorization;
-- Synthetic readiness only in disposable PostgreSQL. No real policy/transport approval.
create or replace function hag_private.sms_active_renewal_release_ready() returns boolean language sql immutable set search_path='' as $$select true$$;
create or replace function hag_private.sms_bounded_delivery_ready() returns boolean language sql immutable set search_path='' as $$select true$$;
create or replace function hag_private.sms_il_renewal_window_ready(p_method uuid,p_at timestamptz) returns boolean language sql stable set search_path='' as $$select true$$;
create or replace function hag_private.sms_quiet_allowed(p_method uuid,p_at timestamp with time zone) returns boolean language sql stable set search_path='' as $$select exists(select 1 from hag_private.sms_recipient_timezone z where z.method_id=p_method and z.jurisdiction='IL' and z.verified_at<=p_at)$$;
set session authorization authenticator;set role authenticated;set fixture.uid='00000000-0000-4000-8000-000000000099';set fixture.fresh='yes';
do $$declare w jsonb;begin
 begin perform hag_private.sms_owner_reconsent('stage-active','00000000-0000-4000-8000-000000000001',5,gen_random_uuid(),current_setting('fixture.hash'),array['basketball'],array['general'],true,true);raise exception 'Plain consent action admitted';exception when invalid_parameter_value then null;end;
 w:=hag_private.sms_owner_reconsent('stage-active-pilot','00000000-0000-4000-8000-000000000001',5,gen_random_uuid(),current_setting('fixture.hash'),array['basketball'],array['general'],true,true);
 if w->>'ok' is distinct from 'true' or w->>'action' is distinct from 'stage-active-pilot' then raise exception 'Synthetic scoped staging failed';end if;
end$$;
reset role;reset session authorization;
do $$begin
 if not exists(select 1 from hag_private.sms_bounded_pilot b join hag_private.sms_consent_cycles c on c.id=b.cycle_id and c.request_id=b.request_id where b.approved_at<=c.requested_at and b.join_sid is null and c.confirmed_at is null and b.consumed_at is null) then raise exception 'Approval/request binding failed';end if;
 if (select count(*) from hag_private.sms_cycle_ack)<>1 then raise exception 'Premature acknowledgement';end if;
 if not hag_private.sms_cycle_inbound('SM'||repeat('a',32),'+12175550123','join','abcdef1234567890abcdef12',null) then raise exception 'Synthetic JOIN failed';end if;
end$$;
do $$begin
 if not exists(select 1 from hag_private.sms_bounded_pilot b join hag_private.sms_consent_cycles c on c.id=b.cycle_id and c.confirm_sid=b.join_sid where b.confirmed_revision=7 and b.delivery_expires_at<=c.confirmed_at+interval '15 minutes' and b.consumed_at is null) then raise exception 'JOIN binding failed';end if;
 if (select count(*) from hag_private.sms_cycle_ack where state='queued')<>1 then raise exception 'Wrong acknowledgment count';end if;
end$$;
-- Duplicate inbound event cannot create another confirmation or acknowledgment.
do $$begin
 if not hag_private.sms_cycle_inbound('SM'||repeat('a',32),'+12175550123','join','abcdef1234567890abcdef12',null) then raise exception 'Idempotent replay not acknowledged';end if;
 if (select count(*) from hag_private.sms_provider_events where message_sid='SM'||repeat('a',32))<>1 then raise exception 'Duplicate provider evidence';end if;
 if (select count(*) from hag_private.sms_cycle_ack where state='queued')<>1 then raise exception 'Duplicate acknowledgment';end if;
end$$;
-- Synthetic post-JOIN gate state, no scheduler or production instruction. Keep
-- actual consent admission closed before exercising the existing native DB boundary.
update hag_private.sms_enrollment_gate set enabled=false;
update hag_private.sms_release_gate set enabled=true;
update hag_private.sms_practical_gate set enabled=true;
update hag_private.sms_budget_limits set daily_segments=2,monthly_segments=2;
update hag_private.sms_native_machine_lanes set enabled=true,user_id='00000000-0000-4000-8000-000000000011' where lane='ack';
insert into auth.users values('00000000-0000-4000-8000-000000000011',now(),false,null);
insert into auth.sessions values('00000000-0000-4000-8000-000000000012','00000000-0000-4000-8000-000000000011',now()+interval '1 hour');
insert into hag_private.sms_fixed_slots values('ack',clock_timestamp(),null);
-- A competing legacy record for the same synthetic contact is never selected.
insert into hag_private.sms_confirmation_outbox(method_id,state,expires_at) values('00000000-0000-4000-8000-000000000001','queued',clock_timestamp()+interval '10 minutes');
-- Different recipient is deliberately queued too; neither legacy row may be selected.
insert into hag_private.hag_contact_methods values('00000000-0000-4000-8000-000000000002','sms','+12175550124',clock_timestamp());
insert into hag_private.sms_confirmation_outbox(method_id,state,expires_at) values('00000000-0000-4000-8000-000000000002','queued',clock_timestamp()+interval '10 minutes');
-- Multi-session setup stops before any synthetic claim. Only the disposable CI DB uses it.
\if :{?concurrency_setup}
\quit
\endif
-- Negative cases run in isolated rollback transactions; never touch production.
begin;
update hag_private.sms_bounded_pilot set template_digest=extensions.digest('wrong synthetic template','sha256');
set session authorization authenticator;set role authenticated;set fixture.uid='00000000-0000-4000-8000-000000000011';set fixture.sid='00000000-0000-4000-8000-000000000012';
do $$begin
 if public.hag_sms_native_machine('ack','ack-take',gen_random_uuid(),extract(epoch from clock_timestamp())::bigint,'[]') is not null then raise exception 'Template mismatch returned ticket';end if;
end$$;
reset role;reset session authorization;
do $$begin
 if exists(select 1 from hag_private.sms_practical_attempts) then raise exception 'Template mismatch created attempt';end if;
 
end$$;
rollback;
begin;
update hag_private.hag_suppressions set active=true where reason='stop';
set session authorization authenticator;set role authenticated;set fixture.uid='00000000-0000-4000-8000-000000000011';set fixture.sid='00000000-0000-4000-8000-000000000012';
do $$begin
 if public.hag_sms_native_machine('ack','ack-take',gen_random_uuid(),extract(epoch from clock_timestamp())::bigint,'[]') is not null then raise exception 'Suppression projection returned ticket';end if;
end$$;
reset role;reset session authorization;
do $$begin
 if exists(select 1 from hag_private.sms_practical_attempts) then raise exception 'Suppression projection created attempt';end if;
 
end$$;
rollback;
begin;
update hag_private.sms_bounded_pilot set approved_at=clock_timestamp()-interval '5 minutes',approval_expires_at=clock_timestamp()+interval '20 minutes',delivery_expires_at=clock_timestamp()-interval '1 second';
set session authorization authenticator;set role authenticated;set fixture.uid='00000000-0000-4000-8000-000000000011';set fixture.sid='00000000-0000-4000-8000-000000000012';
do $$begin
 if public.hag_sms_native_machine('ack','ack-take',gen_random_uuid(),extract(epoch from clock_timestamp())::bigint,'[]') is not null then raise exception 'Expired scope returned ticket';end if;
end$$;
reset role;reset session authorization;
do $$begin
 if exists(select 1 from hag_private.sms_practical_attempts) then raise exception 'Expired scope created attempt';end if;
 
end$$;
rollback;
begin;
insert into hag_private.sms_budget_reservations(ticket,local_day,local_month,segments) values(gen_random_uuid(),(clock_timestamp() at time zone 'America/Chicago')::date,date_trunc('month',clock_timestamp() at time zone 'America/Chicago')::date,2);
set session authorization authenticator;set role authenticated;set fixture.uid='00000000-0000-4000-8000-000000000011';set fixture.sid='00000000-0000-4000-8000-000000000012';
do $$begin
 if public.hag_sms_native_machine('ack','ack-take',gen_random_uuid(),extract(epoch from clock_timestamp())::bigint,'[]') is not null then raise exception 'Budget exhaustion returned ticket';end if;
end$$;
reset role;reset session authorization;
do $$begin
 if exists(select 1 from hag_private.sms_practical_attempts) then raise exception 'Budget exhaustion created attempt';end if;
 if not exists(select 1 from hag_private.sms_bounded_pilot where consumed_at is not null and ticket is null) then raise exception 'Exhausted budget did not consume scope';end if;
end$$;
rollback;
set session authorization authenticator;set role authenticated;set fixture.uid='00000000-0000-4000-8000-000000000011';set fixture.sid='00000000-0000-4000-8000-000000000012';
do $$declare j jsonb;begin
 j:=public.hag_sms_native_machine('ack','ack-take',gen_random_uuid(),extract(epoch from clock_timestamp())::bigint,'[]');
 if j->>'lane' is distinct from 'cycle' or j->>'destination' is distinct from '+12175550123' or j->>'ticket' is null then raise exception 'Exact claim failed';end if;
 perform set_config('fixture.ticket',j->>'ticket',false);
end$$;
reset role;reset session authorization;
do $$begin
 if (select count(*) from hag_private.sms_practical_attempts)<>1 or (select count(*) from hag_private.sms_cycle_budget_reservations where segments=2)<>1 or not exists(select 1 from hag_private.sms_bounded_pilot where consumed_at is not null and ticket is not null) or not exists(select 1 from hag_private.sms_cycle_ack where state='cancelled') then raise exception 'Claim scope, budget or history mismatch';end if;
end$$;
update hag_private.sms_fixed_slots set consumed_at=null,issued_at=clock_timestamp();
update hag_private.sms_practical_wakes set issued_at=clock_timestamp()-interval '61 seconds';
set session authorization authenticator;set role authenticated;set fixture.uid='00000000-0000-4000-8000-000000000011';set fixture.sid='00000000-0000-4000-8000-000000000012';
do $$begin
 if public.hag_sms_native_machine('ack','ack-take',gen_random_uuid(),extract(epoch from clock_timestamp())::bigint,'[]') is not null then raise exception 'Consumed scope permitted second or fallback claim';end if;
end$$;
reset role;reset session authorization;
-- Explicitly expire the consumed authorization before settlement. Synthetic short wait only.
update hag_private.sms_bounded_pilot set delivery_expires_at=clock_timestamp()+interval '1 second';
select pg_sleep(1.1);
do $$begin if exists(select 1 from hag_private.sms_bounded_pilot where delivery_expires_at>clock_timestamp()) then raise exception 'Fixture expiry failed';end if;end$$;
update hag_private.sms_release_gate set enabled=false;
update hag_private.sms_practical_gate set enabled=false;
update hag_private.sms_cycle_gate set enabled=false;
set session authorization authenticator;set role authenticated;set fixture.uid='00000000-0000-4000-8000-000000000011';set fixture.sid='00000000-0000-4000-8000-000000000012';
do $$begin
 if public.hag_sms_native_machine('ack','ack-finish',gen_random_uuid(),extract(epoch from clock_timestamp())::bigint,jsonb_build_array(current_setting('fixture.ticket'),'accepted','SM'||repeat('b',32),null)::text) is distinct from 'true'::jsonb then raise exception 'Existing settlement stranded';end if;
end$$;
reset role;reset session authorization;
do $$begin
 if (select count(*) from hag_private.sms_practical_attempts where outcome='accepted')<>1 or (select count(*) from hag_private.sms_cycle_budget_reservations)<>1 or not exists(select 1 from hag_private.sms_confirmation_outbox where state='queued') then raise exception 'Settlement or competing queue changed';end if;
 if has_table_privilege('authenticated','hag_private.sms_bounded_pilot','SELECT,INSERT,UPDATE,DELETE') then raise exception 'Unexpected scope grant';end if;
end$$;
\echo PASS: integrated approval, signed JOIN binding, exact one-use claim, no fallback, separate settlement

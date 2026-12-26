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
-- Fixture boundary: actual hosted sport signup, sport confirm, sport initial,
-- inbound and receipt functions; primitive subscription token/budget adapters are
-- synthetic local stand-ins. No Auth session, signed HTTP request or provider traffic.
create schema extensions;create extension pgcrypto with schema extensions;
alter table hag_private.hag_contact_methods add primary key(id),add unique(channel,destination);
alter table hag_private.sport_preferences add primary key(method_id),add column channel text,alter column revision set default 1,add column updated_at timestamptz;
alter table hag_private.hag_subscriptions add column id uuid default gen_random_uuid();
alter table hag_private.hag_suppressions add column reason text,add unique(contact_method_id,reason);
alter table hag_private.sms_provider_blocks add primary key(destination),add column blocked_at timestamptz default clock_timestamp(),add column provider_unblocked_at timestamptz;
alter table hag_private.sms_join_pending add column request_id uuid primary key,add column display_name text,add column sports text[],add column updates text[],add column code_hash bytea,add column expires_at timestamptz,add column version text;
alter table hag_private.sms_confirmation_outbox add primary key(method_id),alter column state set default 'queued',add column created_at timestamptz default clock_timestamp(),add column expires_at timestamptz default (clock_timestamp()+interval '15 minutes'),add column ticket uuid unique,add column started_at timestamptz,add column finished_at timestamptz,add column provider_sid text unique;
create table hag_private.sms_provider_events(message_sid text primary key,destination text,kind text);
create table hag_private.sport_consent_events(id uuid primary key default gen_random_uuid(),method_id uuid,revision bigint,channel text,sports text[],update_types text[],event_kind text,version text,wording text);
create table hag_private.sms_delivery_state(provider_sid text primary key,status text,review_required boolean not null default false,updated_at timestamptz default clock_timestamp());
create table hag_private.sms_delivery_receipts(provider_sid text,status text,error_code text,received_at timestamptz default clock_timestamp(),primary key(provider_sid,status,error_code));
create table hag_private.sms_budget_reservations(ticket uuid primary key,segments int);
create table hag_private.subscription_issue_keys(request_id uuid,channel text,primary key(request_id,channel));
create table hag_private.sport_sms_confirmation(token_hash bytea primary key,method_id uuid,revision bigint);
create table hag_private.sport_update_types(code text,legacy_topic text);
create table hag_private.hag_consent_events(subscription_id uuid,event_kind text,consent_version text,consent_text text,source text,channel text);
create table hag_private.subscription_capabilities(method_id uuid,purpose text,used_at timestamptz);
create table hag_private.sms_review_queue(message_sid text,reply_text text);
create table hag_private.fixture_capability(raw text primary key,method_id uuid);
create function hag_private.sport_selection_valid(text[],text[]) returns boolean language sql as $$select $1=array['basketball'] and $2=array['general']$$;
create function hag_private.subscription_destination_valid(text,text) returns boolean language sql as $$select $1='sms' and hag_private.sms_geography_admitted($2)$$;
create function hag_private.subscription_issue_budget(text,text) returns boolean language sql as $$select true$$;
create function hag_private.sport_wording(text) returns text language sql as $$select 'synthetic wording'::text$$;
create function hag_private.subscription_request(p_name text,p_adult boolean,p_channel text,p_destination text,p_topics text[],p_consent boolean,p_version text) returns text language plpgsql as $$
declare m uuid:=gen_random_uuid(); raw text:=encode(extensions.digest(m::text,'sha256'),'hex');
begin
 if not p_adult or not p_consent or p_channel<>'sms' then return null;end if;
 insert into hag_private.hag_contact_methods values(m,p_channel,p_destination,null);
 insert into hag_private.hag_subscriptions(contact_method_id,status) values(m,'pending');
 insert into hag_private.fixture_capability values(raw,m);
 return raw;
end$$;
create function hag_private.subscription_redeem(p_raw text,p_action text) returns jsonb language plpgsql as $$
declare m uuid;
begin
 delete from hag_private.fixture_capability where raw=p_raw returning method_id into m;
 if m is null or p_action<>'confirm' then return jsonb_build_object('ok',false);end if;
 update hag_private.hag_subscriptions set status='active' where contact_method_id=m;
 update hag_private.hag_contact_methods set verified_at=clock_timestamp() where id=m;
 return jsonb_build_object('ok',true);
end$$;
insert into hag_private.sport_update_types values('general','general');
\ir sms-initial-join-evidence-baseline.sql
\ir ../release/sms/initial-join-evidence-candidate.sql
-- Hard release hold, even when the signed adapter has accepted a synthetic event.
insert into hag_private.sms_join_pending values('+12175550123',gen_random_uuid(),'Synthetic',array['basketball'],array['general'],extensions.digest('abcdef1234567890abcdef12','sha256'),clock_timestamp()+interval '15 minutes','hag-sports-v1');
do $$begin
 if not hag_private.sms_record_inbound('SM'||repeat('1',32),'+12175550123','join','abcdef1234567890abcdef12',null) then raise exception 'Held JOIN not handled';end if;
 if exists(select 1 from hag_private.hag_contact_methods) or exists(select 1 from hag_private.sms_initial_ack_evidence) or exists(select 1 from hag_private.sms_confirmation_outbox) then raise exception 'Hard hold failed';end if;
 if has_table_privilege('authenticated','hag_private.sms_initial_ack_evidence','SELECT,INSERT,UPDATE,DELETE') or has_function_privilege('anon','hag_private.sms_initial_confirmation_evidence(uuid)','EXECUTE') then raise exception 'Unexpected evidence access';end if;
end$$;
-- ONLY in disposable database, replace the release predicate to exercise positive path.
create or replace function hag_private.sms_launch_initial_release_ready() returns boolean language sql immutable set search_path='' as $$select true$$;
do $$declare m uuid;begin
 if not hag_private.sms_record_inbound('SM'||repeat('2',32),'+12175550123','join','000000000000000000000000',null) or exists(select 1 from hag_private.hag_contact_methods) then raise exception 'Wrong code accepted';end if;
 if not hag_private.sms_record_inbound('SM'||repeat('3',32),'+12175550123','join','abcdef1234567890abcdef12',null) then raise exception 'Valid synthetic JOIN failed';end if;
 if not hag_private.sms_record_inbound('SM'||repeat('3',32),'+12175550123','join','abcdef1234567890abcdef12',null) then raise exception 'Duplicate inbound not idempotent';end if;
 select id into m from hag_private.hag_contact_methods;
 if m is null or (select count(*) from hag_private.sms_initial_ack_evidence)<>1 or (select count(*) from hag_private.sms_confirmation_outbox)<>1 or (select count(*) from hag_private.sport_consent_events)<>2 or (select revision from hag_private.sport_preferences)<>2 or exists(select 1 from hag_private.sms_join_pending) then raise exception 'Atomic first JOIN evidence mismatch';end if;
 if hag_private.sms_marketing_confirmation_complete(m) then raise exception 'Queued ack allowed marketing';end if;
end$$;
-- Synthetic provider acceptance and quota reservation only; actual receipt logic below.
update hag_private.sms_confirmation_outbox set state='accepted',ticket=gen_random_uuid(),started_at=clock_timestamp(),provider_sid='SM'||repeat('a',32),finished_at=clock_timestamp();
insert into hag_private.sms_budget_reservations select ticket,2 from hag_private.sms_confirmation_outbox;
do $$declare m uuid;begin
 select id into m from hag_private.hag_contact_methods;
 if hag_private.sms_record_delivery('SM'||repeat('a',32),'+12175550124','delivered',null) then raise exception 'Wrong recipient receipt accepted';end if;
 if not hag_private.sms_record_delivery('SM'||repeat('a',32),'+12175550123','sent',null) then raise exception 'Sent receipt denied';end if;
 if hag_private.sms_marketing_confirmation_complete(m) then raise exception 'Sent treated as delivered';end if;
 if not hag_private.sms_record_delivery('SM'||repeat('a',32),'+12175550123','delivered',null) then raise exception 'Delivered receipt denied';end if;
 if hag_private.sms_marketing_confirmation_complete(m) then raise exception 'Unverified timezone allowed';end if;
end$$;
insert into hag_private.sms_recipient_timezone select id,'America/Chicago','IL',gen_random_uuid(),clock_timestamp() from hag_private.hag_contact_methods;
insert into hag_private.sms_jurisdiction_policy values('IL','09:00','19:00',array[1,2,3,4,5,6,7],clock_timestamp()+interval '1 day');
do $$declare m uuid;begin
 select id into m from hag_private.hag_contact_methods;
 if not hag_private.sms_marketing_confirmation_complete(m) then raise exception 'Current signed receipt evidence denied';end if;
 if not hag_private.sms_record_delivery('SM'||repeat('a',32),'+12175550123','delivered',null) or (select count(*) from hag_private.sms_delivery_receipts where status='delivered')<>1 then raise exception 'Receipt duplicate';end if;
 update hag_private.sport_preferences set revision=3;
 if hag_private.sms_marketing_confirmation_complete(m) then raise exception 'Stale revision accepted';end if;
 update hag_private.sport_preferences set revision=2;
 update hag_private.sms_recipient_timezone set verified_at=clock_timestamp()-interval '31 days';
 if hag_private.sms_marketing_confirmation_complete(m) then raise exception 'Stale zone accepted';end if;
 update hag_private.sms_recipient_timezone set verified_at=clock_timestamp();
 if not hag_private.sms_record_delivery('SM'||repeat('a',32),'+12175550123','failed',null) then raise exception 'Conflicting receipt not recorded';end if;
 if hag_private.sms_marketing_confirmation_complete(m) then raise exception 'Conflicting receipt accepted';end if;
 if not hag_private.sms_record_inbound('SM'||repeat('4',32),'+12175550123','stop',null,null) then raise exception 'STOP not processed';end if;
 if hag_private.sms_marketing_confirmation_complete(m) or not exists(select 1 from hag_private.hag_suppressions where active and reason='stop') then raise exception 'STOP regression';end if;
end$$;
\echo PASS: actual first JOIN and receipt functions, held admission, exact revision, timezone, duplicate and STOP safeguards

-- Disposable synthetic catalog. Exercise new country fences, not earlier acceptance tests.
create role anon nologin;create role authenticated nologin;create role service_role nologin;
create schema hag_private;create schema extensions;create extension pgcrypto with schema extensions;
create table hag_private.sms_cycle_gate(singleton boolean,enabled boolean);
create table hag_private.sms_enrollment_gate(singleton boolean,enabled boolean);
create table hag_private.sms_fixed_rpc_gate(singleton boolean,intake_enabled boolean,machine_enabled boolean);
create table hag_private.sms_release_gate(singleton boolean,enabled boolean);
create table hag_private.sms_practical_gate(singleton boolean,enabled boolean);
create table hag_private.sms_budget_limits(singleton boolean,daily_segments int,monthly_segments int);
create table hag_private.campaign_channel_gate(channel text,enabled boolean);
create table hag_private.sms_native_machine_lanes(lane text,enabled boolean);
create table hag_private.sms_join_pending(request_id uuid,destination text,display_name text,sports text[],updates text[],code_hash bytea,version text,expires_at timestamptz);
create table hag_private.sms_consent_cycles(id uuid,method_id uuid,confirmed_at timestamptz,expires_at timestamptz);
create table hag_private.hag_contact_methods(id uuid,channel text,destination text,verified_at timestamptz);
create table hag_private.sport_preferences(method_id uuid,channel text,status text,revision bigint,sports text[],update_types text[],updated_at timestamptz);
create table hag_private.sms_cycle_review(id uuid,method_id uuid,revision bigint,reviewer uuid,reviewed_at timestamptz,expires_at timestamptz,blocked_at timestamptz,unblocked_at timestamptz);
create table hag_private.sms_provider_blocks(destination text primary key,blocked_at timestamptz default now(),provider_unblocked_at timestamptz);
create table hag_private.hag_suppressions(contact_method_id uuid,reason text,active boolean);
create table hag_private.hag_subscriptions(contact_method_id uuid,status text);
create table hag_private.sms_confirmation_outbox(method_id uuid,state text,finished_at timestamptz);
create table hag_private.sms_cycle_ack(method_id uuid,state text);
create table hag_private.campaign_delivery_queue(method_id uuid,channel text,state text);
create table hag_private.sms_provider_events(message_sid text primary key,destination text,kind text);
create table hag_private.sms_recipient_timezone(method_id uuid primary key,zone text,verified_at timestamptz,jurisdiction text,verified_by uuid);
create table hag_private.sms_jurisdiction_policy(jurisdiction text,opens_at time,closes_at time,allowed_weekdays integer[],review_expires_at timestamptz);
create table hag_private.sport_sms_confirmation(token_hash bytea,method_id uuid,revision bigint);
create function hag_private.sms_owner_pilot_open(uuid,uuid,timestamptz,timestamptz) returns boolean language sql as $$select true$$;
create function hag_private.sport_selection_valid(text[],text[]) returns boolean language sql as $$select true$$;
create function hag_private.subscription_destination_valid(text,text) returns boolean language sql as $$select true$$;
create function hag_private.gmail_admin_proof() returns jsonb language sql as $$select '{"actor":"00000000-0000-4000-8000-000000000099"}'::jsonb$$;
insert into hag_private.sms_cycle_gate values(true,false);
insert into hag_private.sms_enrollment_gate values(true,false);
insert into hag_private.sms_fixed_rpc_gate values(true,false,true);
insert into hag_private.sms_release_gate values(true,false);
insert into hag_private.sms_practical_gate values(true,false);
insert into hag_private.sms_budget_limits values(true,0,0);
insert into hag_private.campaign_channel_gate values('sms',false);
insert into hag_private.sms_native_machine_lanes values('inbound',true),('receipts',true),('ack',false),('campaign',false);
\ir sms-us-eligibility-baseline.sql
\ir ../release/sms/us-eligibility-candidate.sql
\ir ../release/sms/ca-geography-candidate.sql
do $$begin
 if exists(select 1 from unnest(string_to_array('204 226 236 249 250 257 263 289 306 343 354 365 367 368 382 403 416 418 428 431 437 438 450 468 474 506 514 519 548 579 581 584 587 604 613 639 647 672 683 705 709 742 753 778 780 782 807 819 825 867 873 879 902 905 942',' ')) c where hag_private.sms_number_country('+1'||c||'5550123') is distinct from 'CA') then raise exception 'Canadian classification failed';end if;
 if hag_private.sms_number_country('+12175550123') is distinct from 'US' or hag_private.sms_number_country('+12425550123') is not null or hag_private.sms_number_country('+12735550123') is not null then raise exception 'Geographic classification fence failed';end if;
 if hag_private.sms_geography_admitted('+14165550123') or not hag_private.sms_geography_admitted('+12175550123') then raise exception 'Canadian hold failed';end if;
 if hag_private.sms_jurisdiction_country('ON') is distinct from 'CA' or hag_private.sms_jurisdiction_country('IL') is distinct from 'US' or hag_private.sms_jurisdiction_country('XX') is not null or not hag_private.sms_ca_timezone_prepared('NL','America/St_Johns') or hag_private.sms_ca_timezone_prepared('ON','America/St_Johns') then raise exception 'Jurisdiction registry failed';end if;
 if hag_private.sms_stage_join(gen_random_uuid(),'Synthetic',true,'+14165550123',array['basketball'],array['general'],true,'hag-sports-v1',repeat('a',64)) then raise exception 'Canada admitted before review';end if;
 if hag_private.sms_admin_timezone('+14165550123','America/Toronto','ON',true)->>'ok' is distinct from 'false' then raise exception 'Canadian timezone write admitted';end if;
 if not hag_private.sms_record_inbound('SM'||repeat('3',32),'+14165550123','stop',null,null) then raise exception 'Canadian STOP denied';end if;
 if not exists(select 1 from hag_private.sms_provider_blocks where destination='+14165550123') then raise exception 'Canadian STOP missing';end if;
 if has_function_privilege('authenticated','hag_private.sms_geography_admitted(text)','EXECUTE') or has_function_privilege('anon','hag_private.sms_number_country(text)','EXECUTE') then raise exception 'Unexpected grant';end if;
end$$;
\echo PASS: Canada classification, independent hold, jurisdiction registry and STOP preservation

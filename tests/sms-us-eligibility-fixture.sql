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
do $$begin
 if not hag_private.sms_us_geographic_number('+12175550123') or not hag_private.sms_us_geographic_number('+18085550123') or not hag_private.sms_us_geographic_number('+12025550123') then raise exception 'US denied';end if;
 if exists(select 1 from unnest(array[null,'','2175550123','+14165550123','+12425550123','+18765550123','+18335550123','+442079460123','+12171550123','+17875550123','+16845550123']) d where hag_private.sms_us_geographic_number(d)) then raise exception 'Non-US or malformed admitted';end if;
 if not hag_private.sms_us_jurisdiction('IL') or not hag_private.sms_us_jurisdiction('DC') or hag_private.sms_us_jurisdiction('ON') or hag_private.sms_us_jurisdiction(null) then raise exception 'Jurisdiction fence failed';end if;
 if has_function_privilege('authenticated','hag_private.sms_us_geographic_number(text)','EXECUTE') or has_function_privilege('anon','hag_private.sms_us_jurisdiction(text)','EXECUTE') or has_function_privilege('service_role','hag_private.sms_us_geographic_number(text)','EXECUTE') then raise exception 'Unexpected application grant';end if;
 if hag_private.sms_stage_join(gen_random_uuid(),'Synthetic',true,'+14165550123',array['basketball'],array['general'],true,'hag-sports-v1',repeat('a',64)) then raise exception 'Non-US intake admitted';end if;
 if hag_private.sport_sms_signup(gen_random_uuid(),'Synthetic',true,'+14165550123',array['basketball'],array['general'],true,'hag-sports-v1') is not null then raise exception 'Non-US legacy signup admitted';end if;
 if hag_private.sms_admin_timezone('+14165550123','America/Chicago','IL',true)->>'ok' is distinct from 'false' or hag_private.sms_admin_timezone('+12175550123','America/Chicago','ON',true)->>'ok' is distinct from 'false' then raise exception 'Timezone scope failed';end if;
 -- The existing provider ledger still acknowledges excluded +1 JOIN without consent creation, and STOP remains accepted.
 if not hag_private.sms_record_inbound('SM'||repeat('1',32),'+14165550123','join',repeat('a',24),null) then raise exception 'Excluded join not acknowledged';end if;
 if not hag_private.sms_record_inbound('SM'||repeat('2',32),'+14165550123','stop',null,null) then raise exception 'STOP rejected';end if;
 if not exists(select 1 from hag_private.sms_provider_blocks where destination='+14165550123') then raise exception 'STOP missing';end if;
end$$;
insert into hag_private.hag_contact_methods values('00000000-0000-4000-8000-000000000001','sms','+12175550123',now()),('00000000-0000-4000-8000-000000000002','sms','+14165550123',now()),('00000000-0000-4000-8000-000000000003','sms','+12025550123',now());
insert into hag_private.sms_recipient_timezone select id,'America/Chicago','2026-12-13T18:00:00Z'::timestamptz,case when destination='+12025550123' then 'ON' else 'IL' end,'00000000-0000-4000-8000-000000000099' from hag_private.hag_contact_methods;
insert into hag_private.sms_jurisdiction_policy values('IL','09:00','19:00',array[1,2,3,4,5,6,7],'2027-01-01'),('ON','09:00','19:00',array[1,2,3,4,5,6,7],'2027-01-01');
insert into hag_private.sport_sms_confirmation values(extensions.digest(repeat('b',64),'sha256'),'00000000-0000-4000-8000-000000000002',1);
do $$begin
 if not hag_private.sms_quiet_allowed('00000000-0000-4000-8000-000000000001','2026-12-14T18:00:00Z') then raise exception 'US delivery fence denied valid fixture';end if;
 if hag_private.sms_quiet_allowed('00000000-0000-4000-8000-000000000002','2026-12-14T18:00:00Z') or hag_private.sms_quiet_allowed('00000000-0000-4000-8000-000000000003','2026-12-14T18:00:00Z') then raise exception 'Non-US delivery admitted';end if;
 if hag_private.sport_sms_confirm(repeat('b',64)) then raise exception 'Non-US legacy confirm admitted';end if;
 if exists(select 1 from hag_private.sms_join_pending) or exists(select 1 from hag_private.sport_preferences) then raise exception 'Unexpected consent mutation';end if;
end$$;
\echo PASS: server-side geographic checks on enrollment, confirmation, timezone and delivery, independent STOP

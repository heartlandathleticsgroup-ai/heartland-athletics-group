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
\ir sms-fresh-renewal-baseline.sql
\ir ../release/sms/fresh-renewal-preparation-candidate.sql
-- Fixed synthetic clock anchors: seven-day schedule and 30-day verification.
insert into hag_private.hag_contact_methods values('00000000-0000-4000-8000-000000000001','sms','+12175550123','2026-12-14 18:00Z'),('00000000-0000-4000-8000-000000000002','email','synthetic@example.invalid',null);
insert into hag_private.sport_preferences values('00000000-0000-4000-8000-000000000001','active',5,array['basketball'],array['general']),('00000000-0000-4000-8000-000000000002','active',1,array['basketball'],array['general']);
insert into hag_private.sms_cycle_review values('00000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000099');
insert into hag_private.sms_consent_cycles values('00000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003',3,array['basketball'],array['general'],'2026-12-14 18:00Z','2026-12-14 18:10Z');
insert into hag_private.sms_cycle_ack(cycle_id,method_id,state,finished_at,review_required) values('00000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000001','cancelled','2026-12-14 18:16Z',false);
insert into hag_private.hag_subscriptions values('00000000-0000-4000-8000-000000000001','active');
insert into hag_private.sms_recipient_timezone values('00000000-0000-4000-8000-000000000001','America/Chicago','IL','00000000-0000-4000-8000-000000000099','2026-12-14 18:20Z');
insert into hag_private.sms_jurisdiction_policy values('IL','09:00','19:00',array[1,2,3,4,5,6,7],'2027-01-01Z');
insert into hag_private.sport_campaign_reviews values('00000000-0000-4000-8000-000000000010','00000000-0000-4000-8000-000000000011',1,'approved'),('00000000-0000-4000-8000-000000000020','00000000-0000-4000-8000-000000000021',1,'approved');
insert into hag_private.sport_campaign_plans values('00000000-0000-4000-8000-000000000010','sms','[]'),('00000000-0000-4000-8000-000000000020','email','[]');
insert into hag_private.sport_announcement_drafts values('00000000-0000-4000-8000-000000000011',1,'sms','[]'),('00000000-0000-4000-8000-000000000021',1,'email','[]');
insert into hag_private.sport_campaign_plan_recipients values('00000000-0000-4000-8000-000000000010','00000000-0000-4000-8000-000000000001',5),('00000000-0000-4000-8000-000000000020','00000000-0000-4000-8000-000000000002',1);
do $$declare m uuid:='00000000-0000-4000-8000-000000000001';actor uuid:='00000000-0000-4000-8000-000000000099';begin
 if hag_private.sms_active_renewal_prior(actor,m,'2026-12-14 18:30Z') is distinct from '00000000-0000-4000-8000-000000000004'::uuid then raise exception 'Renewal evidence denied';end if;
 if hag_private.sms_active_renewal_prior(m,m,'2026-12-14 18:30Z') is not null or hag_private.sms_active_renewal_prior(actor,m,'2026-12-14 18:14Z') is not null then raise exception 'Actor/expiry fence failed';end if;
 if hag_private.sms_marketing_confirmation_complete(m) or hag_private.sport_approved_review_eligible('00000000-0000-4000-8000-000000000010',m) then raise exception 'Cancelled ack allowed marketing';end if;
 if not hag_private.sport_approved_review_eligible('00000000-0000-4000-8000-000000000020','00000000-0000-4000-8000-000000000002') then raise exception 'Email incorrectly held';end if;
 if exists(select 1 from generate_series('2026-12-15 16:00Z'::timestamptz,'2026-12-21 16:00Z'::timestamptz,interval '1 day') t where not hag_private.sms_il_renewal_window_ready(m,t)) then raise exception 'Seven-day window failed';end if;
 if hag_private.sms_il_renewal_window_ready(m,'2026-12-15 00:30Z') or hag_private.sms_il_renewal_window_ready(m,'2026-12-15 14:59Z') then raise exception 'Quiet-hour margin failed';end if;
 if has_function_privilege('authenticated','hag_private.sms_active_renewal_prior(uuid,uuid,timestamptz)','EXECUTE') or has_function_privilege('anon','hag_private.sms_marketing_confirmation_complete(uuid)','EXECUTE') then raise exception 'Unexpected public grant';end if;
end$$;
-- Synthetic-only delivery states: accepted is not delivered, and newer consent invalidates old receipt.
update hag_private.sms_cycle_ack set state='accepted',started_at='2026-12-14 18:01Z',provider_sid='SM'||repeat('a',32),delivery_status='sent';
do $$begin if hag_private.sms_marketing_confirmation_complete('00000000-0000-4000-8000-000000000001') then raise exception 'Sent without receipt allowed';end if;end$$;
update hag_private.sms_cycle_ack set delivery_status='delivered';
do $$begin if not hag_private.sms_marketing_confirmation_complete('00000000-0000-4000-8000-000000000001') then raise exception 'Delivered matching cycle denied';end if;end$$;
insert into hag_private.hag_suppressions values('00000000-0000-4000-8000-000000000001',true);
do $$begin if hag_private.sms_marketing_confirmation_complete('00000000-0000-4000-8000-000000000001') then raise exception 'Suppression bypass';end if;end$$;
delete from hag_private.hag_suppressions;
update hag_private.sport_preferences set revision=7 where method_id='00000000-0000-4000-8000-000000000001';
do $$begin if hag_private.sms_marketing_confirmation_complete('00000000-0000-4000-8000-000000000001') then raise exception 'Old receipt authorized new revision';end if;end$$;
\echo PASS: expired acknowledgment evidence, delivery-receipt marketing hold, email unaffected and seven-day timing

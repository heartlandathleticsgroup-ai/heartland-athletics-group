-- Disposable catalog only. Check new typed provenance without replaying an accepted consent test.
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
create table hag_private.sms_cycle_review(id uuid primary key,method_id uuid not null,revision bigint not null,blocked_at timestamptz not null,unblocked_at timestamptz not null,reviewer uuid not null,reviewed_at timestamptz not null,expires_at timestamptz not null,evidence_ref text not null,check(unblocked_at>=blocked_at),check(expires_at>reviewed_at));
create table hag_private.sms_consent_cycles(id uuid primary key,method_id uuid not null,review_id uuid not null unique references hag_private.sms_cycle_review(id),confirmed_at timestamptz,expires_at timestamptz not null);
insert into hag_private.sms_cycle_gate values(true,false);
insert into hag_private.sms_enrollment_gate values(true,false);
insert into hag_private.sms_fixed_rpc_gate values(true,false,true);
insert into hag_private.sms_release_gate values(true,false);
insert into hag_private.sms_practical_gate values(true,false);
insert into hag_private.sms_budget_limits values(true,0,0);
insert into hag_private.campaign_channel_gate values('sms',false);
insert into hag_private.sms_native_machine_lanes values('inbound',true),('receipts',true),('ack',false),('campaign',false);
insert into hag_private.sms_cycle_review values('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002',3,'2026-12-14T16:00Z','2026-12-14T16:01Z','00000000-0000-4000-8000-000000000099','2026-12-14T16:02Z','2026-12-14T16:17Z','synthetic-stop-review');
insert into hag_private.sms_consent_cycles values('00000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001','2026-12-14T16:05Z','2026-12-14T16:17Z');
\ir ../release/sms/active-renewal-provenance-candidate.sql
do $$begin
 if not exists(select 1 from hag_private.sms_cycle_review where evidence_kind='stop_review' and prior_cycle_id is null and blocked_at='2026-12-14T16:00Z' and unblocked_at='2026-12-14T16:01Z') then raise exception 'Original review changed';end if;
 -- Synthetic shape tests only. These rows never authorize live consent or sending.
 insert into hag_private.sms_cycle_review(id,method_id,revision,blocked_at,unblocked_at,reviewer,reviewed_at,expires_at,evidence_ref,evidence_kind,prior_cycle_id)
 values('00000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000002',5,null,null,'00000000-0000-4000-8000-000000000099','2026-12-14T17:00Z','2026-12-14T17:15Z','synthetic-expired-ack','active_expired_ack','00000000-0000-4000-8000-000000000003');
 begin update hag_private.sms_cycle_review set blocked_at='2026-12-14T16:00Z' where evidence_kind='active_expired_ack';raise exception 'Fabricated STOP evidence accepted';exception when check_violation then null;end;
 begin update hag_private.sms_cycle_review set method_id='00000000-0000-4000-8000-000000000005' where evidence_kind='active_expired_ack';raise exception 'Cross-recipient prior accepted';exception when foreign_key_violation then null;end;
 begin update hag_private.sms_cycle_review set prior_cycle_id=null where evidence_kind='active_expired_ack';raise exception 'Missing prior accepted';exception when check_violation then null;end;
 begin update hag_private.sms_cycle_review set blocked_at=null where evidence_kind='stop_review';raise exception 'Original STOP requirements weakened';exception when check_violation then null;end;
 if (select count(*) from hag_private.sms_consent_cycles)<>1 then raise exception 'Consent mutated';end if;
end$$;
\echo PASS: distinct renewal provenance, same-recipient reference, no synthetic STOP and historical review preserved

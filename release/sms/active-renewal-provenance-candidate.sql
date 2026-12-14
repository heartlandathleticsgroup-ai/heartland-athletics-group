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
commit;

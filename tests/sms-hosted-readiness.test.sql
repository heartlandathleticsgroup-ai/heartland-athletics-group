\set ON_ERROR_STOP on
begin;
-- Only synthetic reserved fictitious numbers and synthetic request ids.
do $$declare h text:=encode(extensions.digest('1234567890abcdef12345678','sha256'),'hex');begin
 if hag_private.sms_intake_stage('00000000-0000-4000-8000-000000000101','Fixture',true,'+12025550131',array['basketball'],array['general','enforcers'],true,'hag-sports-v1',h) then raise exception 'locked intake';end if;
end$$;
update hag_private.sms_enrollment_gate set enabled=true;
do $$declare h text:=encode(extensions.digest('1234567890abcdef12345678','sha256'),'hex');begin
 if hag_private.sms_intake_stage('00000000-0000-4000-8000-000000000101','Fixture',true,'+12025550131',array['basketball'],array['general'],false,'hag-sports-v1',h) then raise exception 'no consent';end if;
 if hag_private.sms_intake_stage('00000000-0000-4000-8000-000000000101','Fixture',false,'+12025550131',array['basketball'],array['general'],true,'hag-sports-v1',h) then raise exception 'adult missing';end if;
 if not hag_private.sms_intake_stage('00000000-0000-4000-8000-000000000101','Fixture',true,'+12025550131',array['basketball'],array['general','enforcers'],true,'hag-sports-v1',h) then raise exception 'stage failed';end if;
 if exists(select 1 from hag_private.hag_contact_methods) then raise exception 'stage prematurely enrolled';end if;
 perform hag_private.sms_inbound_event('SM'||repeat('1',32),'+12025550132','join','1234567890abcdef12345678',null);
 if exists(select 1 from hag_private.hag_contact_methods) then raise exception 'wrong number enrolled';end if;
 if not hag_private.sms_inbound_event('SM'||repeat('2',32),'+12025550131','join','1234567890abcdef12345678',null) then raise exception 'join failed';end if;
 perform hag_private.sms_inbound_event('SM'||repeat('2',32),'+12025550131','join','1234567890abcdef12345678',null);
 if (select count(*) from hag_private.hag_subscriptions where status='active' and confirmation_event_id is not null)<>2 or (select count(*) from hag_private.hag_consent_events where event_kind='requested')<>2 or (select count(*) from hag_private.hag_consent_events where event_kind='confirmed')<>2 or (select count(*) from hag_private.sport_consent_events where event_kind='confirmed')<>1 then raise exception 'actual consent ledger mismatch';end if;
 if not exists(select 1 from hag_private.hag_contact_methods where verified_at is not null) or (select count(*) from hag_private.sms_confirmation_outbox)<>1 or exists(select 1 from hag_private.sms_join_pending) then raise exception 'confirmation atomicity';end if;
end$$;
-- Quiet-time and budget tests deliberately use a fictitious reviewed policy.
-- Fixed UTC timestamps prove the actual local-time implementation independently of CI wall clock.
insert into hag_private.sms_jurisdiction_policy values('fixture',time '08:00',time '19:00',array[1,2,3,4,5,6,7],now()+interval '60 days');
insert into hag_private.sms_recipient_timezone select id,'America/Chicago',now()-interval '1 day','fixture','00000000-0000-4000-8000-000000000111' from hag_private.hag_contact_methods;
do $$declare m uuid; d date:=(now() at time zone 'America/Chicago')::date; a timestamptz; b timestamptz;begin
 select id into m from hag_private.hag_contact_methods;
 a:=(d+time '09:00') at time zone 'America/Chicago';b:=(d+time '20:00') at time zone 'America/Chicago';
 if not hag_private.sms_quiet_allowed(m,a) or hag_private.sms_quiet_allowed(m,b) then raise exception 'quiet hours wrong';end if;
 if hag_private.sms_worker_claim(gen_random_uuid(),extract(epoch from now())::bigint) is not null then raise exception 'disabled claim';end if;
end$$;
-- Exercise the actual budget/start logic directly in this isolated fixture. No provider transport.
update hag_private.sms_release_gate set enabled=true;
update hag_private.sms_confirmation_outbox set state='reserved',ticket='00000000-0000-4000-8000-000000000112',reserved_at=clock_timestamp();
do $$begin
 if hag_private.sms_ack_start('00000000-0000-4000-8000-000000000112') then raise exception 'zero budget start';end if;
 if not exists(select 1 from hag_private.sms_confirmation_outbox where state='held') then raise exception 'budget failure not held';end if;
end$$;
-- Synthetic independent reserved attempt; never retry a held attempt in production.
update hag_private.sms_budget_limits set daily_segments=2,monthly_segments=2;
update hag_private.sms_confirmation_outbox set state='reserved',ticket='00000000-0000-4000-8000-000000000113',reserved_at=clock_timestamp(),started_at=null,finished_at=null;
do $$begin
 if not hag_private.sms_ack_start('00000000-0000-4000-8000-000000000113') then raise exception 'budgeted start failed';end if;
 if hag_private.sms_ack_start('00000000-0000-4000-8000-000000000113') then raise exception 'duplicate start';end if;
 if (select sum(segments) from hag_private.sms_budget_reservations)<>2 then raise exception 'budget not durable';end if;
 if not hag_private.sms_receive_receipt('SM'||repeat('a',32),'+12025550131','delivered',null) then raise exception 'early callback lost';end if;
 if not hag_private.sms_finish_reconcile('00000000-0000-4000-8000-000000000113','accepted','SM'||repeat('a',32)) then raise exception 'reconcile failed';end if;
 if exists(select 1 from hag_private.sms_early_receipts) or not exists(select 1 from hag_private.sms_delivery_state where status='delivered') then raise exception 'early reconciliation mismatch';end if;
 if hag_private.sms_finish_reconcile('00000000-0000-4000-8000-000000000113','accepted','SM'||repeat('a',32)) then raise exception 'duplicate finish';end if;
end$$;
-- STOP then START cannot restore consent; fresh automated re-enrollment remains denied.
select hag_private.sms_inbound_event('SM'||repeat('3',32),'+12025550131','stop',null,null);
select hag_private.sms_inbound_event('SM'||repeat('4',32),'+12025550131','start',null,null);
do $$declare h text:=encode(extensions.digest('abcdef1234567890abcdef12','sha256'),'hex');begin
 if hag_private.sms_intake_stage('00000000-0000-4000-8000-000000000102','Fixture',true,'+12025550131',array['basketball'],array['general'],true,'hag-sports-v1',h) then raise exception 'unsafe reconsent';end if;
 if exists(select 1 from hag_private.hag_subscriptions where status='active') or not exists(select 1 from hag_private.sms_provider_blocks where provider_unblocked_at is not null) or not exists(select 1 from hag_private.sport_preferences where status='withdrawn') then raise exception 'START restored consent';end if;
 if (select count(*) from hag_private.hag_consent_events where event_kind='withdrawn')<>2 then raise exception 'withdrawal audit';end if;
 if has_function_privilege('hag_sms_dispatch','hag_private.sms_ack_start(uuid)','EXECUTE') or has_function_privilege('hag_sms_intake','hag_private.sms_worker_claim(uuid,bigint)','EXECUTE') then raise exception 'quiet fence bypass';end if;
end$$;
rollback;
\echo PASS: actual JOIN staging, capability redemption and consent evidence; quiet-hours and zero-budget denial, durable reservation, early reconciliation, replay and fail-closed reconsent

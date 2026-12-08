\set ON_ERROR_STOP on
begin;
-- Real existing intake and confirmation, synthetic data only.
update hag_private.sms_enrollment_gate set enabled=true;
select hag_private.sms_intake_stage('00000000-0000-4000-8000-000000000201','Fixture',true,'+12025550141',array['basketball'],array['general'],true,'hag-sports-v1',encode(extensions.digest('1234567890abcdef12345678','sha256'),'hex'));
select hag_private.sms_inbound_event('SM'||repeat('1',32),'+12025550141','join','1234567890abcdef12345678',null);
update hag_private.sms_confirmation_outbox set state='accepted',provider_sid='SM'||repeat('a',32),finished_at=clock_timestamp();
select hag_private.sms_inbound_event('SM'||repeat('2',32),'+12025550141','stop',null,null);
select hag_private.sms_inbound_event('SM'||repeat('3',32),'+12025550141','start',null,null);
insert into hag_private.sms_cycle_review(id,method_id,revision,blocked_at,unblocked_at,reviewer,expires_at,evidence_ref)
select '00000000-0000-4000-8000-000000000202',m.id,p.revision,b.blocked_at,b.provider_unblocked_at,'00000000-0000-4000-8000-000000000211',now()+interval '10 minutes','synthetic-owner-review' from hag_private.hag_contact_methods m join hag_private.sport_preferences p on p.method_id=m.id join hag_private.sms_provider_blocks b on b.destination=m.destination;
do $$begin
 if hag_private.sms_cycle_stage('00000000-0000-4000-8000-000000000202','00000000-0000-4000-8000-000000000203','+12025550141',true,true,'hag-sports-v1',array['basketball'],array['enforcers'],encode(extensions.digest('abcdef1234567890abcdef12','sha256'),'hex')) then raise exception 'locked reconsent';end if;
end$$;
update hag_private.sms_cycle_gate set enabled=true;
-- A distinct manual/complaint suppression must never be cleared.
insert into hag_private.hag_suppressions(contact_method_id,reason,active) select id,'manual',true from hag_private.hag_contact_methods;
do $$begin
 if hag_private.sms_cycle_eligible('00000000-0000-4000-8000-000000000202','+12025550141') then raise exception 'manual suppression overridden';end if;
end$$;
-- Remove only this synthetic test row to restore independent fixture baseline.
delete from hag_private.hag_suppressions where reason='manual';
do $$begin
 if not hag_private.sms_cycle_stage('00000000-0000-4000-8000-000000000202','00000000-0000-4000-8000-000000000203','+12025550141',true,true,'hag-sports-v1',array['basketball'],array['enforcers'],encode(extensions.digest('abcdef1234567890abcdef12','sha256'),'hex')) then raise exception 'fresh stage failed';end if;
 if hag_private.sms_cycle_confirm('+12025550142','abcdef1234567890abcdef12','SM'||repeat('4',32)) then raise exception 'wrong number';end if;
 if hag_private.sms_cycle_confirm('+12025550141','000000000000000000000000','SM'||repeat('4',32)) then raise exception 'wrong code';end if;
 if not hag_private.sms_cycle_inbound('SM'||repeat('4',32),'+12025550141','join','abcdef1234567890abcdef12',null) then raise exception 'fresh confirmation failed';end if;
 if hag_private.sms_cycle_confirm('+12025550141','abcdef1234567890abcdef12','SM'||repeat('4',32)) then raise exception 'replay accepted';end if;
 if (select count(*) from hag_private.hag_subscriptions where status='active' and topic_code='enforcers-updates')<>1 or exists(select 1 from hag_private.hag_subscriptions where topic_code='hag-announcements' and status<>'withdrawn') then raise exception 'old topic resurrected';end if;
 if (select count(*) from hag_private.sms_cycle_ack)<>1 or not exists(select 1 from hag_private.sms_confirmation_outbox where provider_sid='SM'||repeat('a',32) and state='accepted') then raise exception 'legacy acknowledgment lost';end if;
end$$;
-- Simulate independently accepted first cycle attempt, never a live send.
update hag_private.sms_cycle_ack set state='accepted',provider_sid='SM'||repeat('b',32),finished_at=clock_timestamp();
select hag_private.sms_cycle_receipt_route('SM'||repeat('b',32),'+12025550141','delivered',null);
select hag_private.sms_cycle_receipt_route('SM'||repeat('b',32),'+12025550141','sent',null);
select hag_private.sms_cycle_receipt_route('SM'||repeat('b',32),'+12025550141','delivered',null);
select hag_private.sms_inbound_event('SM'||repeat('5',32),'+12025550141','stop',null,null);
select hag_private.sms_inbound_event('SM'||repeat('6',32),'+12025550141','start',null,null);
insert into hag_private.sms_cycle_review(id,method_id,revision,blocked_at,unblocked_at,reviewer,expires_at,evidence_ref)
select '00000000-0000-4000-8000-000000000204',m.id,p.revision,b.blocked_at,b.provider_unblocked_at,'00000000-0000-4000-8000-000000000211',now()+interval '10 minutes','synthetic-second-review' from hag_private.hag_contact_methods m join hag_private.sport_preferences p on p.method_id=m.id join hag_private.sms_provider_blocks b on b.destination=m.destination;
do $$begin
 if not hag_private.sms_cycle_stage('00000000-0000-4000-8000-000000000204','00000000-0000-4000-8000-000000000205','+12025550141',true,true,'hag-sports-v1',array['basketball'],array['general'],encode(extensions.digest('112233445566778899aabbcc','sha256'),'hex')) then raise exception 'second stage failed';end if;
 if not hag_private.sms_cycle_inbound('SM'||repeat('7',32),'+12025550141','join','112233445566778899aabbcc',null) then raise exception 'second confirmation failed';end if;
 if (select count(*) from hag_private.sms_cycle_ack)<>2 or (select count(*) from hag_private.sms_cycle_ack_receipts)<>2 or not exists(select 1 from hag_private.sms_cycle_ack where provider_sid='SM'||repeat('b',32) and delivery_status='delivered') then raise exception 'cycle history lost';end if;
 if hag_private.sms_cycle_receipt_route('SM'||repeat('b',32),'+12025550142','failed','21610') then raise exception 'misattributed receipt';end if;
 if not hag_private.sms_cycle_receipt_route('SM'||repeat('b',32),'+12025550141','failed','21610') then raise exception 'provider opt-out lost';end if;
 if not exists(select 1 from hag_private.sms_cycle_ack where state='cancelled') or exists(select 1 from hag_private.hag_subscriptions where status='active') then raise exception 'old receipt failed to suppress new cycle';end if;
 if (select count(*) from hag_private.sms_cycle_review)<>2 or (select count(*) from hag_private.sms_consent_cycles where confirmed_at is not null)<>2 then raise exception 'consent history lost';end if;
 if has_function_privilege('hag_sms_inbound','hag_private.sms_cycle_confirm(text,text,text)','EXECUTE') or has_table_privilege('authenticated','hag_private.sms_cycle_review','SELECT') then raise exception 'candidate prematurely accessible';end if;
end$$;

do $cycle$begin
 if not hag_private.sms_cycle_inbound('SM'||repeat('7',32),'+12025550141','join','112233445566778899aabbcc',null) then raise exception 'valid retry not acknowledged';end if;
 if hag_private.sms_cycle_inbound('SM'||repeat('7',32),'+12025550142','join','112233445566778899aabbcc',null) then raise exception 'cross-destination replay acknowledged';end if;
 if hag_private.sms_cycle_inbound('SM'||repeat('7',32),'+12025550141','stop',null,null) then raise exception 'cross-kind replay acknowledged';end if;
 if has_function_privilege('hag_sms_inbound','hag_private.sms_cycle_inbound(text,text,text,text,text)','EXECUTE') or has_function_privilege('hag_sms_receipts','hag_private.sms_cycle_receipt_route(text,text,text,text)','EXECUTE') then raise exception 'candidate router prematurely granted';end if;
 if (select count(*) from hag_private.sms_cycle_ack)<>2 then raise exception 'replay created extra acknowledgment';end if;
end$cycle$;

rollback;
\echo PASS: isolated multi-cycle reviewed re-consent, old topic exclusion, duplicate protection, separate acknowledgment history, old-cycle provider suppression and locked privileges

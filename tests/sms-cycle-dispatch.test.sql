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

-- Choose a real timezone whose local hour is within the allowed window.
-- This is a synthetic verification row, not an inferred customer timezone.
insert into hag_private.sms_jurisdiction_policy(jurisdiction,opens_at,closes_at,allowed_weekdays,review_expires_at)
values('IL',time '08:00',time '19:00',array[1,2,3,4,5,6,7],clock_timestamp()+interval '1 day');
insert into hag_private.sms_recipient_timezone(method_id,zone,verified_at,jurisdiction,verified_by)
select m.id,z.name,clock_timestamp(),'IL','00000000-0000-4000-8000-000000000211'
from hag_private.hag_contact_methods m cross join lateral
(select name from pg_timezone_names where (clock_timestamp() at time zone name)::time between time '11:00' and time '14:00' order by name limit 1) z;
savepoint dispatch_baseline;
do $test$
declare c uuid;t uuid;
begin
 select cycle_id into c from hag_private.sms_cycle_ack;
 if hag_private.sms_cycle_claim(c) is not null then raise exception 'release gate bypass';end if;
 update hag_private.sms_release_gate set enabled=true;
 if hag_private.sms_cycle_claim(c) is not null then raise exception 'zero budget bypass';end if;
 update hag_private.sms_budget_limits set daily_segments=2,monthly_segments=2;
 update hag_private.sms_recipient_timezone set verified_at=clock_timestamp()-interval '31 days';
 if hag_private.sms_cycle_claim(c) is not null then raise exception 'stale timezone bypass';end if;
 update hag_private.sms_recipient_timezone set verified_at=clock_timestamp();
 t:=hag_private.sms_cycle_claim(c);
 if t is null or hag_private.sms_cycle_claim(c) is not null then raise exception 'claim not single use';end if;
 if hag_private.sms_cycle_finish(t,'accepted','SM'||repeat('d',32)) then raise exception 'finish without start';end if;
 if not hag_private.sms_cycle_start(t) or hag_private.sms_cycle_start(t) then raise exception 'start not single use';end if;
 if (select segments from hag_private.sms_cycle_budget_reservations where ticket=t) is distinct from 2 then raise exception 'budget not reserved';end if;
 if not hag_private.sms_cycle_receipt_route('SM'||repeat('d',32),'+12025550141','delivered',null) then raise exception 'early cycle receipt not quarantined';end if;
 if not exists(select 1 from hag_private.sms_cycle_unbound_receipts where provider_sid='SM'||repeat('d',32)) or exists(select 1 from hag_private.sms_cycle_ack_receipts) then raise exception 'early cycle receipt attributed before binding';end if;
 if not hag_private.sms_cycle_finish(t,'accepted','SM'||repeat('d',32)) then raise exception 'finish failed';end if;
 if not exists(select 1 from hag_private.sms_cycle_ack where ticket=t and delivery_status='delivered') then raise exception 'early cycle receipt not reconciled';end if;
 if not hag_private.sms_cycle_finish(t,'accepted','SM'||repeat('d',32)) or hag_private.sms_cycle_finish(t,'accepted','SM'||repeat('e',32)) then raise exception 'finish identity changed';end if;
 if not hag_private.sms_cycle_receipt_route('SM'||repeat('d',32),'+12025550141','delivered',null) then raise exception 'known receipt not routed';end if;
 if not exists(select 1 from hag_private.sms_cycle_ack where ticket=t and state='accepted' and delivery_status='delivered') then raise exception 'delivery not recorded';end if;

 -- All lanes share the cap. Synthetic reservation should be rejected before insertion.
 begin
  insert into hag_private.sms_budget_reservations(ticket,local_day,local_month,segments)
  values(gen_random_uuid(),(clock_timestamp() at time zone 'America/Chicago')::date,date_trunc('month',clock_timestamp() at time zone 'America/Chicago')::date,2);
  raise exception 'legacy overrun accepted';
 exception when raise_exception then
  if sqlerrm<>'SMS shared quota denied' then raise;end if;
 end;
 begin
  insert into hag_private.campaign_unit_reservations(ticket,channel,local_day,local_month,units)
  values(gen_random_uuid(),'sms',(clock_timestamp() at time zone 'America/Chicago')::date,date_trunc('month',clock_timestamp() at time zone 'America/Chicago')::date,1);
  raise exception 'campaign overrun accepted';
 exception when raise_exception then
  if sqlerrm<>'SMS shared quota denied' then raise;end if;
 end;

 -- A late legacy finish must not bind the SID already owned by the cycle.
 begin
  update hag_private.sms_confirmation_outbox set provider_sid='SM'||repeat('D',32) where state='accepted';
  raise exception 'cross-lane SID collision accepted';
 exception when raise_exception then
  if sqlerrm<>'SMS provider SID collision' then raise;end if;
 end;
 if not exists(select 1 from hag_private.sms_confirmation_outbox where provider_sid='SM'||repeat('a',32)) then raise exception 'legacy history changed';end if;
 if has_function_privilege('hag_sms_dispatch','hag_private.sms_cycle_start(uuid)','EXECUTE') or has_function_privilege('authenticated','hag_private.sms_cycle_claim(uuid)','EXECUTE') then raise exception 'candidate exposed';end if;
end$test$;

rollback to dispatch_baseline;
savepoint stop_before_start;
do $stop$
declare c uuid;t uuid;
begin
 update hag_private.sms_release_gate set enabled=true;
 update hag_private.sms_budget_limits set daily_segments=2,monthly_segments=2;
 select cycle_id into c from hag_private.sms_cycle_ack;
 t:=hag_private.sms_cycle_claim(c);
 if t is null then raise exception 'STOP test claim failed';end if;
 if not hag_private.sms_cycle_inbound('SM'||repeat('8',32),'+12025550141','stop',null,null) then raise exception 'STOP routing failed';end if;
 if hag_private.sms_cycle_start(t) or hag_private.sms_cycle_claim(c) is not null then raise exception 'STOP did not fence start';end if;
 if not exists(select 1 from hag_private.sms_cycle_ack where ticket=t and state='cancelled') or exists(select 1 from hag_private.sms_cycle_budget_reservations where ticket=t) then raise exception 'cancelled attempt budget or state wrong';end if;
end$stop$;
rollback to stop_before_start;
do $stop$
declare c uuid;t uuid;
begin
 update hag_private.sms_release_gate set enabled=true;
 update hag_private.sms_budget_limits set daily_segments=2,monthly_segments=2;
 select cycle_id into c from hag_private.sms_cycle_ack;
 t:=hag_private.sms_cycle_claim(c);
 if t is null or not hag_private.sms_cycle_start(t) then raise exception 'late STOP test start failed';end if;
 if not hag_private.sms_cycle_inbound('SM'||repeat('9',32),'+12025550141','stop',null,null) then raise exception 'late STOP routing failed';end if;
 if hag_private.sms_cycle_finish(t,'accepted','SM'||repeat('f',32)) or hag_private.sms_cycle_start(t) or hag_private.sms_cycle_claim(c) is not null then raise exception 'held attempt silently revived';end if;
 if not exists(select 1 from hag_private.sms_cycle_ack where ticket=t and state='held') or not exists(select 1 from hag_private.sms_cycle_budget_reservations where ticket=t and segments=2) then raise exception 'ambiguous attempt or quota history lost';end if;
 if not hag_private.sms_cycle_finish(t,'held',null) then raise exception 'held outcome not recorded';end if;
 if not exists(select 1 from hag_private.sms_cycle_ack where ticket=t and review_required) then raise exception 'held review required missing';end if;
 if not hag_private.sms_cycle_receipt_route('SM'||repeat('f',32),'+12025550141','delivered',null) then raise exception 'late receipt not quarantined';end if;
 if hag_private.sms_cycle_review_late_acceptance(t,'SM'||repeat('a',32),'00000000-0000-4000-8000-000000000211','synthetic-collision-review',clock_timestamp()) then raise exception 'late acceptance stole legacy SID';end if;
 if not hag_private.sms_cycle_review_late_acceptance(t,'SM'||repeat('f',32),'00000000-0000-4000-8000-000000000211','synthetic-ticket-bound-provider-review',clock_timestamp()) then raise exception 'reviewed late acceptance not recorded';end if;
 if not exists(select 1 from hag_private.sms_cycle_ack where ticket=t and state='accepted' and review_required and delivery_status='delivered') or not exists(select 1 from hag_private.sms_cycle_late_acceptance_evidence where ticket=t) then raise exception 'late evidence lost';end if;
 if exists(select 1 from hag_private.hag_subscriptions where status='active') or not exists(select 1 from hag_private.hag_suppressions where active and reason='stop') or not exists(select 1 from hag_private.sms_cycle_budget_reservations where ticket=t and segments=2) then raise exception 'late acceptance resurrected consent or refunded quota';end if;
 if has_function_privilege('hag_sms_dispatch','hag_private.sms_cycle_review_late_acceptance(uuid,text,uuid,text,timestamptz)','EXECUTE') then raise exception 'unreviewed late acceptance privilege';end if;

end$stop$;

rollback;
\echo PASS: cycle dispatch gates, local policy, shared segment ledger, single-use start, SID identity, receipt and role fences

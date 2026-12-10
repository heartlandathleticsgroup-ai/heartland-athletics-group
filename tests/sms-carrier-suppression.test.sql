\set ON_ERROR_STOP on
begin;
-- Same disposable enrollment/consent setup as cycle tests is performed by runner.
do $test$
declare c uuid;t uuid; ts timestamptz:=clock_timestamp()-interval '1 day'; blocked timestamptz; rev bigint; method uuid; reviewer uuid:='00000000-0000-4000-8000-000000000211'; reviewed timestamptz; draft uuid:='00000000-0000-4000-8000-000000000501'; plan uuid:='00000000-0000-4000-8000-000000000502'; ct uuid;
begin
 select cycle_id,method_id into c,method from hag_private.sms_cycle_ack;
 if c is null then raise exception 'missing synthetic cycle';end if;
 update hag_private.sms_release_gate set enabled=true;
 update hag_private.sms_budget_limits set daily_segments=10,monthly_segments=10;
 if hag_private.sms_carrier_dispatch_fresh() then raise exception 'default hold lost';end if;
 t:=hag_private.sms_cycle_claim(c);
 if t is null then raise exception 'claim fixture failed';end if;
 begin
  if hag_private.sms_cycle_start(t) then raise exception 'stale feed authorized cycle';end if;
 exception when raise_exception then
  if sqlerrm<>'SMS carrier synchronization unavailable' then raise;end if;
 end;
 if exists(select 1 from hag_private.sms_cycle_budget_reservations where ticket=t) then raise exception 'denied start consumed budget';end if;
 if hag_private.sms_carrier_review_lease('00000000-0000-4000-8000-000000000211','fixture',clock_timestamp(),clock_timestamp()+interval '6 minutes') then raise exception 'long lease accepted';end if;
 if not hag_private.sms_carrier_review_lease('00000000-0000-4000-8000-000000000211','fixture',clock_timestamp(),clock_timestamp()+interval '4 minutes') then raise exception 'lease failed';end if;
 if not hag_private.sms_carrier_dispatch_fresh() then raise exception 'fresh fixture denied';end if;
 -- Force actual expiry in disposable fixture, not a mocked clock.
 update hag_private.sms_carrier_health set reviewed_at=clock_timestamp()-interval '5 minutes',healthy_until=clock_timestamp()-interval '1 second';
 if hag_private.sms_carrier_dispatch_fresh() then raise exception 'expired lease allowed';end if;
 begin
  perform hag_private.sms_cycle_start(t);
  raise exception 'expired lease authorized cycle';
 exception when raise_exception then
  if sqlerrm<>'SMS carrier synchronization unavailable' then raise;end if;
 end;
 select reviewed_at into reviewed from hag_private.sms_carrier_health where singleton;
 perform hag_private.sms_carrier_hold();
 if hag_private.sms_carrier_review_lease(reviewer,'old evidence',reviewed,clock_timestamp()+interval '30 seconds') then raise exception 'pre-hold evidence replay accepted';end if;
 if hag_private.sms_carrier_dispatch_fresh() then raise exception 'hold not effective';end if;
 -- Legacy outbox start mutation must also be denied, without changing history.
 begin
  update hag_private.sms_confirmation_outbox set started_at=clock_timestamp() where method_id=method;
  raise exception 'legacy start allowed during hold';
 exception when raise_exception then
  if sqlerrm<>'SMS carrier synchronization unavailable' then raise;end if;
 end;
 -- Actual campaign schema with foreign-key closure; no provider sends.
 insert into hag_private.sport_announcement_drafts(id,channel,subject,body,targets,created_by,updated_by) values(draft,'sms','Fixture','Fixture','{}',reviewer,reviewer);
 insert into hag_private.sport_campaign_plans(id,channel,targets) values(plan,'sms','{}');
 insert into hag_private.sport_campaign_reviews(id,draft_id,draft_revision,reviewed_by,state) values(plan,draft,1,reviewer,'reviewed');
 insert into hag_private.campaign_send_authorization(review_id,channel,expires_at,max_units) values(plan,'sms',clock_timestamp()+interval '1 hour',1);
 insert into hag_private.campaign_delivery_queue(review_id,method_id,revision,channel,subject,body,expires_at) values(plan,method,1,'sms','Fixture','Fixture',clock_timestamp()+interval '1 hour') returning ticket into ct;
 begin
  update hag_private.campaign_delivery_queue set started_at=clock_timestamp() where ticket=ct;
  raise exception 'campaign start allowed during hold';
 exception when raise_exception then
  if sqlerrm<>'SMS carrier synchronization unavailable' then raise;end if;
 end;
 -- A synthetic bound accepted receipt is inserted without setting a new start;
 -- only callback behavior, not a real dispatch, is being exercised.
 update hag_private.campaign_delivery_queue set state='accepted',receipt='SM'||repeat('d',32),delivery_status='accepted' where ticket=ct;
 if hag_private.campaign_sms_receipt('SM'||repeat('d',32),'+12025550142','failed','30630') then raise exception 'campaign wrong destination accepted';end if;
 if not hag_private.sms_cycle_receipt_route('SM'||repeat('d',32),'+12025550141','failed','30630') then raise exception 'campaign 30630 not recorded';end if;
 if not exists(select 1 from hag_private.campaign_sms_receipts where ticket=ct and error_code='30630') then raise exception 'campaign raw error missing';end if;
 select blocked_at into blocked from hag_private.sms_provider_blocks where destination='+12025550141';
 if not hag_private.sms_cycle_receipt_route('SM'||repeat('d',32),'+12025550141','failed','30630') then raise exception 'campaign replay denied';end if;
 if (select blocked_at from hag_private.sms_provider_blocks where destination='+12025550141') is distinct from blocked then raise exception 'campaign replay reapplied suppression';end if;
 -- Existing signed legacy callback must preserve raw provider code and suppress.
 if hag_private.sms_receive_receipt('SM'||repeat('a',32),'+12025550142','failed','30630') then raise exception 'wrong destination accepted';end if;
 if not hag_private.sms_receive_receipt('SM'||repeat('a',32),'+12025550141','failed','30630') then raise exception 'legacy 30630 not recorded';end if;
 if not exists(select 1 from hag_private.sms_delivery_receipts where provider_sid='SM'||repeat('a',32) and error_code='30630') or not exists(select 1 from hag_private.sms_provider_blocks where destination='+12025550141') then raise exception 'legacy block evidence missing';end if;
 -- Delayed STOP is applied even after newer consent; its replay must not
 -- rewrite the block timestamp or create a second withdrawal.
 if not hag_private.sms_carrier_record_stop('NO'||repeat('1',32),'SM'||repeat('B',32),'+12025550141',ts) then raise exception 'delayed STOP failed';end if;
 select blocked_at into blocked from hag_private.sms_provider_blocks where destination='+12025550141';
 select revision into rev from hag_private.sport_preferences where method_id=method;
 if not hag_private.sms_carrier_record_stop('NO'||repeat('1',32),'SM'||repeat('b',32),'+12025550141',ts) then raise exception 'event replay failed';end if;
 if not hag_private.sms_cycle_inbound('SM'||repeat('B',32),'+12025550141','stop',null,null) then raise exception 'cross-route duplicate rejected';end if;
 if not hag_private.sms_carrier_record_stop('EZ'||repeat('2',32),'SM'||repeat('b',32),'+12025550141',ts) then raise exception 'second event same SID failed';end if;
 if (select count(*) from hag_private.sms_provider_events where lower(message_sid)=lower('SM'||repeat('b',32)))<>1 or (select count(*) from hag_private.sms_carrier_stop_evidence)<>2 then raise exception 'deduplication failed';end if;
 if (select blocked_at from hag_private.sms_provider_blocks where destination='+12025550141')<>blocked or (select revision from hag_private.sport_preferences where method_id=method)<>rev then raise exception 'duplicate changed consent';end if;
 if hag_private.sms_carrier_dispatch_fresh() then raise exception 'event auto-renewed feed lease';end if;
 if not hag_private.sms_carrier_review_lease('00000000-0000-4000-8000-000000000211','fixture',clock_timestamp(),clock_timestamp()+interval '4 minutes') then raise exception 'second lease failed';end if;
 if hag_private.sms_carrier_record_stop('NO'||repeat('1',32),'SM'||repeat('c',32),'+12025550142',ts) then raise exception 'conflicting event accepted';end if;
 if hag_private.sms_carrier_dispatch_fresh() then raise exception 'conflicting event failed to hold feed';end if;
 if exists(select 1 from hag_private.hag_subscriptions where status='active') then raise exception 'consent restored';end if;
 if has_function_privilege('hag_sms_inbound','hag_private.sms_carrier_stop_entry(text,text,text,timestamptz)','EXECUTE') or has_function_privilege('hag_sms_dispatch','hag_private.sms_carrier_review_lease(uuid,text,timestamptz,timestamptz)','EXECUTE') then raise exception 'candidate prematurely granted';end if;
end$test$;
rollback;
\echo PASS: durable carrier event and SID deduplication, delayed STOP, conflict hold, default-deny freshness, legacy 30630 and no premature grants

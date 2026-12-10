\set ON_ERROR_STOP on
begin;
-- All destinations are reserved fictitious numbers and all SIDs synthetic.
insert into hag_private.sms_join_pending values
 ('00000000-0000-4000-8000-000000000001','+12025550123','Fixture',array['basketball'],array['general'],extensions.digest('1234567890abcdef12345678','sha256'),'hag-sports-v1',now()+interval '15 minutes'),
 ('00000000-0000-4000-8000-000000000002','+12025550124','Expired',array['basketball'],array['general'],extensions.digest('1234567890abcdef12345678','sha256'),'hag-sports-v1',now()-interval '1 minute');
do $$begin
 if not hag_private.sms_inbound_event('SM'||repeat('1',32),'+12025550123','join','1234567890abcdef12345678',null) then raise exception 'locked JOIN return';end if;
 if exists(select 1 from hag_private.hag_contact_methods) then raise exception 'locked JOIN enrolled';end if;
end$$;
-- Only the disposable fixture enables enrollment. No hosted gate change.
update hag_private.sms_enrollment_gate set enabled=true;
do $$begin
 perform hag_private.sms_inbound_event('SM'||repeat('2',32),'+12025550124','join','1234567890abcdef12345678',null);
 perform hag_private.sms_inbound_event('SM'||repeat('3',32),'+12025550125','join','1234567890abcdef12345678',null);
 perform hag_private.sms_inbound_event('SM'||repeat('4',32),'+12025550123','join','000000000000000000000000',null);
 if exists(select 1 from hag_private.hag_contact_methods) then raise exception 'invalid or expired JOIN enrolled';end if;
end$$;
set local role hag_sms_inbound;
select hag_private.sms_inbound_event('SM'||repeat('5',32),'+12025550123','join','1234567890abcdef12345678',null);
select hag_private.sms_inbound_event('SM'||repeat('5',32),'+12025550123','join','1234567890abcdef12345678',null);
reset role;
do $$begin
 if (select count(*) from hag_private.hag_contact_methods)<>1 or (select count(*) from hag_private.sms_confirmation_outbox)<>1 or not exists(select 1 from hag_private.sport_preferences where status='active') then raise exception 'JOIN not atomic/idempotent';end if;
 if exists(select 1 from hag_private.sms_join_pending where destination='+12025550123') then raise exception 'JOIN code not consumed';end if;
end$$;
insert into hag_private.hag_contact_methods(channel,destination) values('email','fixture@example.invalid');
insert into hag_private.hag_subscriptions(contact_method_id,status) select id,'active' from hag_private.hag_contact_methods where channel='email';
update hag_private.sms_enrollment_gate set enabled=false;
set local role hag_sms_inbound;
select hag_private.sms_inbound_event('SM'||repeat('6',32),'+12025550123','stop',null,null);
select hag_private.sms_inbound_event('SM'||repeat('6',32),'+12025550123','stop',null,null);
select hag_private.sms_inbound_event('SM'||repeat('7',32),'+12025550123','start',null,null);
select hag_private.sms_inbound_event('SM'||repeat('8',32),'+12025550123','help',null,null);
reset role;
do $$begin
 if not exists(select 1 from hag_private.sms_provider_blocks where destination='+12025550123' and provider_unblocked_at is not null) or not exists(select 1 from hag_private.sport_preferences where status='withdrawn') or not exists(select 1 from hag_private.hag_suppressions where active) then raise exception 'STOP/START safety';end if;
 if (select count(*) from hag_private.hag_consent_events where event_kind='withdrawn')<>1 or (select count(*) from hag_private.sport_consent_events where event_kind='withdrawn')<>1 then raise exception 'duplicate consent events';end if;
 if not exists(select 1 from hag_private.sms_confirmation_outbox where state='cancelled') then raise exception 'outbox not cancelled';end if;
 if not exists(select 1 from hag_private.hag_subscriptions s join hag_private.hag_contact_methods m on m.id=s.contact_method_id where m.channel='email' and s.status='active') then raise exception 'email affected';end if;
end$$;
-- Unknown language opts out conservatively even with enrollment disabled.
select hag_private.sms_inbound_event('SM'||repeat('9',32),'+12025550126','review',null,'Please do not text me');
do $$begin if not exists(select 1 from hag_private.sms_provider_blocks where destination='+12025550126') or (select count(*) from hag_private.sms_review_queue)<>1 then raise exception 'manual review unsafe';end if;end$$;
-- Receipt tests use two synthetic accepted attempts and an early callback.
insert into hag_private.hag_contact_methods(channel,destination) values('sms','+12025550127'),('sms','+12025550128'),('sms','+12025550129');
insert into hag_private.hag_subscriptions(contact_method_id,status) select id,'active' from hag_private.hag_contact_methods where destination in ('+12025550127','+12025550128','+12025550129');
insert into hag_private.sport_preferences(method_id,status,revision,channel,sports,update_types) select id,'active',1,'sms',array['basketball'],array['general'] from hag_private.hag_contact_methods where destination in ('+12025550127','+12025550128','+12025550129');
insert into hag_private.sms_confirmation_outbox(method_id,state,provider_sid) select id,'accepted','SM'||repeat('a',32) from hag_private.hag_contact_methods where destination='+12025550127';
insert into hag_private.campaign_delivery_queue(ticket,method_id,channel,state,receipt,delivery_status) select gen_random_uuid(),id,'sms','accepted','SM'||repeat('b',32),'accepted' from hag_private.hag_contact_methods where destination='+12025550128';
insert into hag_private.campaign_delivery_queue(ticket,method_id,channel,state,started_at,rendered_digest) select '00000000-0000-4000-8000-000000000009',id,'sms','started',now(),'fixture-digest' from hag_private.hag_contact_methods where destination='+12025550129';
insert into hag_private.campaign_unit_reservations values('00000000-0000-4000-8000-000000000009');
set local role hag_sms_receipts;
do $$begin
 if hag_private.sms_webhook_receipt('SM'||repeat('a',32),'+12025550128','delivered',null) then raise exception 'wrong destination accepted';end if;
 if not hag_private.sms_webhook_receipt('SM'||repeat('a',32),'+12025550127','delivered',null) then raise exception 'ack receipt rejected';end if;
 perform hag_private.sms_webhook_receipt('SM'||repeat('a',32),'+12025550127','sent',null);
 perform hag_private.sms_webhook_receipt('SM'||repeat('a',32),'+12025550127','failed','21610');
 perform hag_private.sms_webhook_receipt('SM'||repeat('a',32),'+12025550127','failed','21610');
 if not hag_private.sms_webhook_receipt('SM'||repeat('b',32),'+12025550128','delivered',null) then raise exception 'campaign receipt rejected';end if;
 perform hag_private.sms_webhook_receipt('SM'||repeat('b',32),'+12025550128','failed','21610');
 if not hag_private.sms_webhook_receipt('SM'||repeat('c',32),'+12025550129','failed','21610') then raise exception 'early receipt rejected';end if;
 if hag_private.sms_webhook_receipt('SM'||repeat('d',32),'+12025550130','delivered',null) then raise exception 'unknown receipt accepted';end if;
end$$;
reset role;
do $$begin
 if not exists(select 1 from hag_private.sms_delivery_state where provider_sid='SM'||repeat('a',32) and status='delivered' and review_required) then raise exception 'terminal ack regressed';end if;
 if not exists(select 1 from hag_private.campaign_delivery_queue where receipt='SM'||repeat('b',32) and delivery_status='delivered' and review_required) then raise exception 'terminal campaign regressed';end if;
 if (select count(*) from hag_private.sms_provider_blocks where destination in ('+12025550127','+12025550128','+12025550129'))<>3 then raise exception '21610 failed to suppress';end if;
 if (select count(*) from hag_private.sms_delivery_receipts where provider_sid='SM'||repeat('a',32) and status='failed')<>1 then raise exception 'receipt dedupe failed';end if;
 if (select count(*) from hag_private.campaign_early_receipts)<>1 then raise exception 'early receipt quarantine failed';end if;
 if has_function_privilege('anon','hag_private.sms_webhook_receipt(text,text,text,text)','EXECUTE') or has_function_privilege('authenticated','hag_private.sms_webhook_receipt(text,text,text,text)','EXECUTE') or has_function_privilege('service_role','hag_private.sms_webhook_receipt(text,text,text,text)','EXECUTE') or has_function_privilege('hag_sms_inbound','hag_private.sms_webhook_receipt(text,text,text,text)','EXECUTE') or has_table_privilege('hag_sms_receipts','hag_private.hag_contact_methods','SELECT') then raise exception 'receipt privilege leak';end if;
end$$;
rollback;
\echo PASS: isolated PostgreSQL JOIN, gate, replay, STOP/START/HELP, consent audit, email isolation, known and early receipt handling, 21610 suppression and role boundaries

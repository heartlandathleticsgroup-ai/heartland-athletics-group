begin;
do $qa$
declare d uuid:=gen_random_uuid(); r uuid; m uuid; raw text; j jsonb; t uuid; rules jsonb:='[{"sport":"basketball","update":"camps-clinics"}]'; z text:='+12025550123'; g bigint; nonce uuid:=gen_random_uuid(); epoch bigint:=floor(extract(epoch from clock_timestamp())); sid text:='SM'||repeat('9',32); ack uuid:=gen_random_uuid(); am uuid; rendered text:='Heartland Athletics Group: Body Reply STOP to opt out. HELP for help.';
begin
 if exists(select 1 from hag_private.campaign_channel_gate where enabled or provider_reviewed or daily_units<>0 or monthly_units<>0) then raise exception 'initial gates';end if;
 if has_function_privilege('authenticated','hag_private.campaign_stage(uuid,timestamptz)','execute') or has_function_privilege('hag_sms_dispatch','hag_private.campaign_claim(text)','execute') or has_function_privilege('hag_gmail_dispatch','hag_private.campaign_claim(text)','execute') or has_table_privilege('anon','hag_private.campaign_delivery_queue','select') then raise exception 'queue privilege leak';end if;
 raw:=hag_private.sport_sms_signup(gen_random_uuid(),'Fixture',true,z,array['basketball'],array['camps-clinics'],true,'hag-sports-v1');
 if raw is null or not hag_private.sport_sms_confirm(raw) then raise exception 'fixture signup';end if;
 select id into m from hag_private.hag_contact_methods where destination=z;
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
 perform set_config('request.jwt.claims','{"session_id":"00000000-0000-4000-8000-000000000002","aal":"aal2"}',true);
 perform set_config('hag.fixture.gate','authorized',true);
 insert into auth.mfa_amr_claims(session_id,created_at,updated_at,authentication_method) values('00000000-0000-4000-8000-000000000002',now(),now(),'totp');
 execute 'set local role authenticated';
 j:=public.hag_sport_admin_drafts('save',d,0,'Fixture','Body',rules,'sms');if j->>'ok'<>'true' then raise exception 'draft';end if;
 j:=public.hag_sport_admin_campaign_review('review',d,1);r:=(j->>'reviewId')::uuid;
 execute 'reset role';
 if hag_private.campaign_stage(r,clock_timestamp()+interval '1 hour')<>0 then raise exception 'unapproved stage';end if;
 execute 'set local role authenticated';
 j:=public.hag_sport_admin_campaign_review('approve',d,1,r);if j->>'state'<>'approved' then raise exception 'approval';end if;
 execute 'reset role';
 if hag_private.campaign_stage(r,clock_timestamp()+interval '1 hour')<>1 then raise exception 'stage';end if;
 if hag_private.campaign_stage(r,clock_timestamp()+interval '1 hour')<>0 then raise exception 'duplicate stage';end if;
 if hag_private.campaign_claim('sms') is not null or hag_private.campaign_claim('email') is not null then raise exception 'disabled claim';end if;
 update hag_private.campaign_channel_gate set provider_reviewed=true,enabled=true,daily_units=10,monthly_units=10 where channel='sms';
 if hag_private.campaign_channel_ready('sms') or hag_private.campaign_channel_ready('email') then raise exception 'separate global gates';end if;
 update hag_private.sms_release_gate set enabled=true;
 update hag_private.sms_budget_limits set daily_segments=10,monthly_segments=10;
 if hag_private.campaign_claim('sms') is not null then raise exception 'no campaign authorization';end if;
 update hag_private.campaign_send_authorization set authorized=true,max_units=10 where review_id=r;
 if hag_private.campaign_claim('sms') is not null then raise exception 'unknown timezone';end if;
 -- Deterministic time-dependent fixture: select a reviewed zone currently inside 08:00–19:00.
 -- Disposable rollback transaction: extra synthetic zone covers all CI hours.
 alter table hag_private.sms_recipient_timezone drop constraint sms_recipient_timezone_zone_check;
 insert into hag_private.sms_jurisdiction_policy values('IL','08:00','19:00',array[1,2,3,4,5,6,7],clock_timestamp()+interval '1 day');
 insert into hag_private.sms_recipient_timezone(method_id,zone,verified_at,jurisdiction,verified_by)
 select m,v,clock_timestamp(),'IL','00000000-0000-4000-8000-000000000001' from unnest(array['America/New_York','America/Chicago','America/Denver','America/Los_Angeles','America/Phoenix','America/Anchorage','America/Adak','Pacific/Honolulu','America/Puerto_Rico','America/Indiana/Indianapolis','Pacific/Guam','Pacific/Pago_Pago','Asia/Kolkata']) v where (clock_timestamp() at time zone v)::time between time '08:05' and time '18:55' limit 1;
 if not hag_private.sms_quiet_allowed(m,clock_timestamp()) then raise exception 'fixture timezone';end if;
 if hag_private.campaign_signed_claim('sms',nonce,epoch-120) is not null then raise exception 'stale nonce';end if;
 j:=hag_private.campaign_signed_claim('sms',nonce,epoch);t:=(j->>'ticket')::uuid;if t is null or j->>'body'<>'Body' then raise exception 'signed claim';end if;
 if hag_private.campaign_signed_claim('sms',nonce,epoch) is not null then raise exception 'nonce replay';end if;
 if hag_private.campaign_start_rendered(t,r,1,m,'sms',z,'tampered',null) then raise exception 'render tampering';end if;
 if hag_private.campaign_claim('sms') is not null or hag_private.campaign_claim('email') is not null then raise exception 'duplicate or cross-channel claim';end if;
 if hag_private.campaign_start(t,r,1,m,'sms',z,'Fixture','tampered') then raise exception 'tampered body';end if;
 update hag_private.campaign_channel_gate set daily_units=9 where channel='sms';
 if hag_private.campaign_start(t,r,1,m,'sms',z,'Fixture','Body') then raise exception 'budget bypass';end if;
 update hag_private.campaign_channel_gate set daily_units=10 where channel='sms';
 update hag_private.sms_budget_limits set daily_segments=9 where singleton;
 if hag_private.campaign_start_rendered(t,r,1,m,'sms',z,rendered,null) then raise exception 'shared provider cap bypass';end if;
 update hag_private.sms_budget_limits set daily_segments=10 where singleton;
 if not hag_private.campaign_start_rendered(t,r,1,m,'sms',z,rendered,null) then raise exception 'rendered start';end if;
 if hag_private.campaign_start(t,r,1,m,'sms',z,'Fixture','Body') then raise exception 'duplicate start';end if;
 -- Both lanes have a plausible started attempt for the same recipient.
 update hag_private.sms_budget_limits set daily_segments=12,monthly_segments=12 where singleton;
 insert into hag_private.sms_confirmation_outbox(method_id,state,ticket,reserved_at,started_at) values(m,'reserved',ack,clock_timestamp(),clock_timestamp());
 if not hag_private.sms_reserve_ack_segments(ack) then raise exception 'ack reservation';end if;
 if not hag_private.campaign_receive_receipt(sid,z,'delivered',null) then raise exception 'early overlap';end if;
 if not hag_private.sms_finish_reconcile(ack,'accepted',sid) then raise exception 'ack binding';end if;
 if not exists(select 1 from hag_private.sms_delivery_state where provider_sid=sid and status='delivered') or exists(select 1 from hag_private.campaign_early_receipts where provider_sid=sid) then raise exception 'ack cross-lane reconcile';end if;
 if hag_private.campaign_finish_provider(t,'sms','accepted',sid) then raise exception 'duplicate SID across lanes';end if;
 -- Receipt originally quarantined by acknowledgment adapter for another SID.
 -- Fixture inserts evidence captured before acknowledgment binding; no guessed attach.
 insert into hag_private.sms_early_receipts(ticket,provider_sid,status) values(ack,'SM'||repeat('8',32),'sent');
 if not hag_private.campaign_finish_provider(t,'sms','accepted','SM'||repeat('8',32)) then raise exception 'campaign binding';end if;
 if not exists(select 1 from hag_private.campaign_delivery_queue where ticket=t and delivery_status='sent') or exists(select 1 from hag_private.sms_early_receipts where provider_sid='SM'||repeat('8',32)) then raise exception 'campaign cross-lane reconcile';end if;
 if not exists(select 1 from hag_private.sms_confirmation_outbox where ticket=ack and provider_sid=sid) then raise exception 'ack binding changed';end if;
end $qa$;
rollback;
select 'PASS: cross-lane early receipts reconcile only by exact accepted SID and method; duplicate provider ID rejected' as result;

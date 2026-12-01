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
 -- Disposable cloned race database only, dropped by the race runner.
 alter table hag_private.sms_recipient_timezone drop constraint sms_recipient_timezone_zone_check;
 insert into hag_private.sms_jurisdiction_policy values('IL','08:00','19:00',array[1,2,3,4,5,6,7],clock_timestamp()+interval '1 day');
 insert into hag_private.sms_recipient_timezone(method_id,zone,verified_at,jurisdiction,verified_by)
 select m,v,clock_timestamp(),'IL','00000000-0000-4000-8000-000000000001' from unnest(array['America/New_York','America/Chicago','America/Denver','America/Los_Angeles','America/Phoenix','America/Anchorage','America/Adak','Pacific/Honolulu','America/Puerto_Rico','America/Indiana/Indianapolis','Pacific/Guam','Pacific/Pago_Pago','Asia/Kolkata']) v where (clock_timestamp() at time zone v)::time between time '08:05' and time '18:55' limit 1;
 if not hag_private.sms_quiet_allowed(m,clock_timestamp()) then raise exception 'fixture timezone';end if;
 if hag_private.campaign_signed_claim('sms',nonce,epoch-120) is not null then raise exception 'stale nonce';end if;
 j:=hag_private.campaign_signed_claim('sms',nonce,epoch);t:=(j->>'ticket')::uuid;if t is null or j->>'body'<>'Body' then raise exception 'signed claim';end if;
 if hag_private.campaign_signed_claim('sms',nonce,epoch) is not null then raise exception 'nonce replay';end if;
 if not hag_private.sms_stage_join(gen_random_uuid(),'Fixture Ack',true,'+12025550124',array['basketball'],array['general'],true,'hag-sports-v1',encode(extensions.digest(repeat('a',24),'sha256'),'hex')) or not hag_private.sms_record_inbound('SM'||repeat('1',32),'+12025550124','join',repeat('a',24)) then raise exception 'ack fixture';end if;
 select id into am from hag_private.hag_contact_methods where destination='+12025550124';
 update hag_private.sms_confirmation_outbox set state='reserved',ticket=ack,reserved_at=clock_timestamp() where method_id=am;
end $qa$;
commit;

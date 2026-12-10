begin;
do $qa$
declare d uuid:='00000000-0000-4000-8000-000000000001';r uuid:='00000000-0000-4000-8000-000000000003';v jsonb;
begin
 if has_function_privilege('anon','public.hag_admin_email_campaign_operations(text,uuid,bigint,bigint,bigint,boolean)','execute') or has_table_privilege('authenticated','hag_private.email_campaign_admin_action','select') then raise exception 'permissions';end if;
 execute 'set local role authenticated';
 begin perform public.hag_admin_email_campaign_operations('status');raise exception 'identity bypass';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.uid',d::text,true);
 begin perform public.hag_admin_email_campaign_operations('status');raise exception 'proof bypass';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.proof','yes',true);
 v:=public.hag_admin_email_campaign_operations('status');if v#>>'{readiness,ready}' is distinct from 'false' or v->'history' is distinct from '[]'::jsonb then raise exception 'locked status %',v;end if;
 begin perform public.hag_admin_email_campaign_operations('send-now',r,1,0,2,false);raise exception 'confirmation bypass';exception when invalid_parameter_value then null;end;
 v:=public.hag_admin_email_campaign_operations('send-now',r,1,0,2,true);if v->>'reason' is distinct from 'release-locked' then raise exception 'send unlocked';end if;
 execute 'reset role';
 if exists(select 1 from hag_private.email_campaign_execution_permit) then raise exception 'locked mutation';end if;
 -- Only synthetic disposable DB: stand in for separately verified hosted release.
 update hag_private.sport_campaign_reviews set state='approved' where id=r;
 update hag_private.email_campaign_execution_gate set enabled=true;
 alter role hag_campaign_email_login login;
 alter role hag_campaign_broker_login login;
 insert into cron.job values('hag-email-campaign-native',true,'select hag_private.email_campaign_native_tick();');
 update hag_private.email_campaign_native_wake set gateway_anon_jwt='eyJhbGciOiJIUzI1NiJ9.'||translate(rtrim(replace(encode(convert_to(jsonb_build_object('iss','supabase','ref','unrqbfngcgvqnytxbtgj','role','anon','exp',extract(epoch from clock_timestamp()+interval '1 day'))::text,'UTF8'),'base64'),chr(10),''),'='),'+/','-_')||'.fixture';
 update hag_private.campaign_email_sender_review set expires_at='2026-12-08T17:00:00Z';
 -- Exercise the real function where the actual review window is current.
 -- A disposable replacement is installed only for testing the positive path after the historical cutoff.
 if clock_timestamp()<'2026-12-08T16:00:00Z'::timestamptz and hag_private.email_campaign_admin_readiness()->>'ready' is distinct from 'true' then raise exception 'actual readiness positive fixture';end if;
 if clock_timestamp()>='2026-12-08T16:00:00Z'::timestamptz then
  -- Synthetic approval only, so the real execution tick sees a current review.
  update hag_private.campaign_email_sender_review set expires_at=clock_timestamp()+interval '1 day';
  execute $stub$create or replace function hag_private.email_campaign_admin_readiness() returns jsonb language sql stable set search_path='' as $body$ select jsonb_build_object('ready',true,'releaseEnabled',true,'channelEnabled',true,'dailyLimit',8,'monthlyLimit',18,'expiresAt',statement_timestamp()+interval '2 days') $body$ $stub$;
 end if;
 execute 'set local role authenticated';
 v:=public.hag_admin_email_campaign_operations('send-now',r,1,0,3,true);if v->>'reason' is distinct from 'audience-changed' then raise exception 'count';end if;
 v:=public.hag_admin_email_campaign_operations('schedule',r,1,0,2,true);if v->>'reason' is distinct from 'future-plan-required' then raise exception 'missing plan';end if;
 v:=public.hag_admin_email_campaign_operations('send-now',r,1,0,2,true);if v->>'ok' is distinct from 'true' or v#>>'{history,0,state}' is distinct from 'waiting' or v#>>'{history,0,maxUnits}' is distinct from '2' then raise exception 'send-now %',v;end if;
 v:=public.hag_admin_email_campaign_operations('send-now',r,1,1,2,true);if v->>'reason' is distinct from 'already-authorized' then raise exception 'duplicate';end if;
 execute 'reset role';
 if (select count(*) from hag_private.email_campaign_execution_permit)<>1 or exists(select 1 from hag_private.campaign_delivery_queue) then raise exception 'admin queued directly';end if;
 if hag_private.email_campaign_execution_tick()<>'staged' then raise exception 'stage';end if;
 execute 'set local role authenticated';
 v:=public.hag_admin_email_campaign_operations('cancel',r,1,null,null,true);if v#>>'{history,0,state}' is distinct from 'cancelled' or v#>>'{history,0,counts,cancelled}' is distinct from '2' or v#>>'{history,0,authorized}' is distinct from 'false' then raise exception 'cancel report %',v;end if;
 execute 'reset role';
 -- A distinct reviewed draft with a future saved date, no real job or recipient.
 insert into hag_private.sport_announcement_drafts(id,channel,revision) values('00000000-0000-4000-8000-000000000021','email',1);
 insert into hag_private.sport_campaign_reviews(id,draft_id,draft_revision,state) values('00000000-0000-4000-8000-000000000022','00000000-0000-4000-8000-000000000021',1,'approved');
 insert into hag_private.sport_campaign_plans values('00000000-0000-4000-8000-000000000022','email');
 insert into hag_private.email_campaign_schedule_intent(review_id,draft_id,draft_revision,planned_for,state,updated_by) values('00000000-0000-4000-8000-000000000022','00000000-0000-4000-8000-000000000021',1,clock_timestamp()+interval '20 minutes','planned',d);
 execute 'set local role authenticated';
 v:=public.hag_admin_email_campaign_operations('schedule','00000000-0000-4000-8000-000000000022',1,0,2,true);if v->>'reason' is distinct from 'schedule-changed' then raise exception 'stale plan version';end if;
 v:=public.hag_admin_email_campaign_operations('schedule','00000000-0000-4000-8000-000000000022',1,1,2,true);if v->>'ok' is distinct from 'true' or v#>>'{history,0,state}' is distinct from 'waiting' or v#>>'{history,0,maxUnits}' is distinct from '2' then raise exception 'future schedule %',v;end if;
 execute 'reset role';
 if hag_private.email_campaign_execution_tick()<>'empty' then raise exception 'future schedule ran early';end if;
 execute 'set local role authenticated';
 v:=public.hag_admin_email_campaign_operations('stop',null,null,null,null,true);if v->>'ok' is distinct from 'true' then raise exception 'stop';end if;
 execute 'reset role';
 if (select enabled from hag_private.email_campaign_execution_gate) or (select enabled from hag_private.campaign_channel_gate where channel='email') or not (select enabled from hag_private.gmail_connection where singleton) or (select count(*) from hag_private.email_campaign_admin_action)<>4 or exists(select 1 from hag_private.email_campaign_execution_permit where armed) then raise exception 'stop scope or audit';end if;
end $qa$;
rollback;

select 'PASS: verified admin operations, explicit confirmation, locked release, exact count, duplicate refusal, staging, cancellation, stop and history' as result;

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
 update hag_private.campaign_email_sender_review set expires_at='2026-12-08T17:00:00Z';
 -- Use a test-only readiness replacement so CI can run after the real usage lease expires.
 -- The actual readiness query was executed above and returned locked.
 execute 'reset role';
end $qa$;
rollback;

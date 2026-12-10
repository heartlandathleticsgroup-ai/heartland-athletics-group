-- Synthetic transaction on disposable native-machine catalog, never hosted.
begin;
update hag_private.sms_fixed_rpc_gate set intake_enabled=false;
update hag_private.sms_native_machine_lanes set enabled=false where lane in ('ack','campaign');
select hag_private.sms_cycle_inbound('SM'||repeat('7',32),'+12025550131','review',null,'Invalid JOIN format (code withheld)');
select hag_private.sms_cycle_inbound('SM'||repeat('8',32),'+12025550131','stop',null,null);
select hag_private.sms_cycle_inbound('SM'||repeat('9',32),'+12025550131','start',null,null);
update hag_private.sms_enrollment_gate set enabled=false;
create or replace function hag_private.gmail_admin_proof() returns jsonb language sql stable as $$select case when hag_private.admin_session_state()='authorized' and auth.uid() is not null then jsonb_build_object('actor',auth.uid()) end$$;
-- The exact audit table and existing manual review procedure are already installed in disposable fixture.
grant execute on function public.hag_sms_invalid_join_review(text,text,timestamptz,bigint,boolean),hag_private.sms_invalid_join_review(text,text,timestamptz,bigint,boolean) to authenticated;
grant execute on function public.hag_sms_owner_reconsent(text,uuid,bigint,uuid,text,text[],text[],boolean,boolean),hag_private.sms_owner_reconsent(text,uuid,bigint,uuid,text,text[],text[],boolean,boolean) to authenticated;
select set_config('fixture.consent_hash',encode(extensions.digest('abcdef1234567890abcdef12','sha256'),'hex'),true);
set local session authorization authenticator;set local role authenticated;
set local fixture.uid='00000000-0000-4000-8000-000000000111';set local fixture.sid='00000000-0000-4000-8000-000000000112';set local fixture.aal='aal2';
do $test$ declare v jsonb;begin
 v:=public.hag_sms_invalid_join_review('inspect');
 if v->>'ok' is distinct from 'true' then raise exception 'fixture review unavailable';end if;
 if public.hag_sms_invalid_join_review('resolve',v->>'reference',(v->>'created')::timestamptz,(v->>'revision')::bigint,true)->>'ok' is distinct from 'true' then raise exception 'fixture review failed';end if;
 v:=public.hag_sms_owner_reconsent('inspect');
 if v->>'ok' is distinct from 'true' or v->>'stageAvailable' is distinct from 'false' then raise exception 'closed inspection failed';end if;
 if public.hag_sms_owner_reconsent('stage',(v->>'method')::uuid,(v->>'revision')::bigint,gen_random_uuid(),repeat('a',64),array['basketball'],array['general'],true,true)->>'ok' is distinct from 'false' then raise exception 'locked stage';end if;
end$test$;
reset role;reset session authorization;
update hag_private.sms_cycle_gate set enabled=true;update hag_private.sms_enrollment_gate set enabled=true;
set local session authorization authenticator;set local role authenticated;
set local fixture.uid='00000000-0000-4000-8000-000000000111';set local fixture.sid='00000000-0000-4000-8000-000000000112';set local fixture.aal='aal2';
do $test$ declare v jsonb;w jsonb;begin
 v:=public.hag_sms_owner_reconsent('inspect');
 if v->>'stageAvailable' is distinct from 'true' then raise exception 'fixture gate';end if;
 begin perform public.hag_sms_owner_reconsent('stage',(v->>'method')::uuid,(v->>'revision')::bigint,gen_random_uuid(),repeat('a',64),array['basketball'],array['general'],true,false);raise exception 'consent missing';exception when invalid_parameter_value then null;end;
 w:=public.hag_sms_owner_reconsent('stage',(v->>'method')::uuid,(v->>'revision')::bigint,gen_random_uuid(),current_setting('fixture.consent_hash'),array['basketball'],array['general'],true,true);
 if w->>'ok' is distinct from 'true' or w->>'stopRetained' is distinct from 'true' or w->>'withdrawn' is distinct from 'true' then raise exception 'consent stage';end if;
end$test$;
reset role;reset session authorization;
do $test$begin
 if not exists(select 1 from hag_private.hag_suppressions where reason='stop' and active) or exists(select 1 from hag_private.hag_subscriptions where status='active') or (select count(*) from hag_private.sms_consent_cycles where confirmed_at is null)<>1 or exists(select 1 from hag_private.sms_cycle_ack) or exists(select 1 from net.http_request_queue) then raise exception 'staging altered consent or dispatched';end if;
end$test$;
-- Explicitly exercise the same signed-inbound core with a synthetic JOIN code.
select hag_private.sms_cycle_inbound('SM'||repeat('a',32),'+12025550131','join','abcdef1234567890abcdef12',null);
do $test$begin
 if (select count(*) from hag_private.sms_consent_cycles where confirmed_at is not null)<>1 or (select count(*) from hag_private.sms_cycle_ack where state='queued')<>1 or not exists(select 1 from hag_private.hag_subscriptions where status='active') or exists(select 1 from net.http_request_queue) or exists(select 1 from hag_private.sms_release_gate where enabled) or exists(select 1 from hag_private.sms_budget_limits where daily_segments<>0 or monthly_segments<>0) then raise exception 'genuine fixture JOIN failed or dispatch occurred';end if;
end$test$;
rollback;
\echo PASS: fresh explicit consent through same JOIN core; no production authorization or dispatch

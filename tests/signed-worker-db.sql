begin;
do $qa$
declare n uuid:=gen_random_uuid(); g bigint; stamp bigint:=floor(extract(epoch from clock_timestamp()))::bigint;
begin
 if hag_private.gmail_worker_sign(repeat('0123456789abcdef',4),1795839000,'00000000-0000-4000-8000-000000000001') is distinct from 'fb18ee9cf34ec6d998e30bcd50e659f55d183d6c175d3f3b87f6745c0bc49f56' then raise exception 'scheduler cross-language signature mismatch';end if;
 if has_function_privilege('anon','hag_private.gmail_worker_consume(uuid,bigint)','execute') or has_function_privilege('hag_gmail_dispatch','hag_private.gmail_worker_consume(uuid,bigint)','execute') then raise exception 'worker grants premature';end if;
 if hag_private.gmail_worker_consume(n,stamp) then raise exception 'disabled worker accepted';end if;
 g:=(hag_private.gmail_status()->>'generation')::bigint;
 if not hag_private.gmail_store(g,'fixture-encrypted','fixture') then raise exception 'fixture store';end if;
 g:=(hag_private.gmail_status()->>'generation')::bigint;
 execute 'set local role hag_gmail_release_operator';
 if not hag_private.gmail_record_sender_review(g,'no-reply@heartlandathleticsgroup.com','fixture-review',true,true,true,true,true,true,true) or not hag_private.gmail_enable_reviewed(g) then raise exception 'fixture enable';end if;
 execute 'reset role';
 if hag_private.gmail_worker_consume(n,stamp-61) or not hag_private.gmail_worker_consume(n,stamp) or hag_private.gmail_worker_consume(n,stamp) then raise exception 'worker nonce expiry or replay';end if;
end $qa$;
rollback;
select 'PASS: disabled delivery gate, expiry and durable scheduler nonce replay rejection' as result;

-- All four scheduler domains use independent key slots and fixed destinations.
-- Known answers generated independently from the existing JS worker contracts.
begin;
do $qa$
declare k text:=repeat('0123456789abcdef',4); n uuid:='00000000-0000-4000-8000-000000000001'; stamp bigint:=1795839000; r record; envelope jsonb; recent uuid:=gen_random_uuid();
begin
 for r in select * from (values
 ('welcome','hag-gmail-worker','fb18ee9cf34ec6d998e30bcd50e659f55d183d6c175d3f3b87f6745c0bc49f56'),
 ('ack','hag-sms-worker','5f1ee81a2bf96e044d1dbc89fbf2823288a3e0cb3585529b7e511cfcad08ee57'),
 ('campaign-email','hag-campaign-email','451a4cc0d8dd4a5793a79db490041ce81024085a625c8f1e92a89940c32ce551'),
 ('campaign-sms','hag-campaign-sms','79a627370592d8d109e80b1468e85cbc0a1caf8b2fce8763b9171dc4bd158ed9')
 ) as v(lane,route,signature) loop
  envelope:=hag_private.delivery_scheduler_envelope(r.lane,k,stamp,n);
  if envelope is distinct from jsonb_build_object('url','https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/'||r.route,'method','POST','headers',jsonb_build_object('Content-Type','application/json','x-hag-timestamp',stamp::text,'x-hag-nonce',n::text,'x-hag-signature',r.signature),'body','{}'::jsonb) then raise exception 'Scheduler domain mismatch: %',r.lane;end if;
 end loop;
 if hag_private.delivery_scheduler_envelope('https://example.invalid',k,stamp,n) is not null
 or hag_private.delivery_scheduler_envelope('welcome',repeat('a',64),stamp,n) is not null
 or hag_private.delivery_scheduler_envelope('welcome',k,stamp,'00000000-0000-0000-0000-000000000001') is not null
 or hag_private.delivery_scheduler_envelope('welcome',k,1,n) is not null then raise exception 'Invalid scheduler input accepted';end if;
 if exists(select 1 from pg_roles where rolname in ('anon','authenticated','service_role','hag_gmail_dispatch','hag_gmail_control','hag_subscription_runtime','hag_campaign_email','hag_campaign_sms','hag_sms_dispatch')
 and (has_function_privilege(oid,'hag_private.delivery_scheduler_envelope(text,text,bigint,uuid)','execute') or has_function_privilege(oid,'hag_private.delivery_scheduler_nonce_cleanup()','execute'))) then raise exception 'Unexpected scheduler grant';end if;
 insert into hag_private.gmail_worker_nonces(nonce,issued_at,consumed_at) select gen_random_uuid(),clock_timestamp()-interval '25 hours',clock_timestamp()-interval '25 hours' from generate_series(1,201);
 insert into hag_private.gmail_worker_nonces(nonce,issued_at) values(recent,clock_timestamp()-interval '25 hours');
 insert into hag_private.campaign_worker_nonces(channel,nonce,issued_at) select 'email',gen_random_uuid(),clock_timestamp()-interval '25 hours' from generate_series(1,201);
 insert into hag_private.campaign_worker_nonces(channel,nonce,issued_at) values('sms',recent,clock_timestamp());
 if hag_private.delivery_scheduler_nonce_cleanup() is distinct from '{"welcome":200,"campaign":200}'::jsonb then raise exception 'Cleanup batch exceeded or wrong';end if;
 if hag_private.delivery_scheduler_nonce_cleanup() is distinct from '{"welcome":1,"campaign":1}'::jsonb then raise exception 'Cleanup remainder mismatch';end if;
 if hag_private.delivery_scheduler_nonce_cleanup() is distinct from '{"welcome":0,"campaign":0}'::jsonb then raise exception 'Cleanup not idempotent';end if;
 if not exists(select 1 from hag_private.gmail_worker_nonces where nonce=recent) or not exists(select 1 from hag_private.campaign_worker_nonces where nonce=recent) then raise exception 'Recent replay fence removed';end if;
end $qa$;
rollback;
select 'PASS: fixed scheduler envelopes, four signature vectors, owner-only permissions, bounded replay-ledger cleanup' as result;


-- Disposable integration only: stub Vault and pg_net with private synthetic
-- tables, no extensions, network, real secrets, jobs or provider traffic.
begin;
create schema vault;
create schema net;
create table vault.decrypted_secrets(name text,decrypted_secret text);
create table net.fixture_requests(id bigint generated always as identity,url text,body jsonb,headers jsonb,timeout_ms integer);
create function net.http_post(url text,body jsonb default '{}'::jsonb,params jsonb default '{}'::jsonb,headers jsonb default '{"Content-Type":"application/json"}'::jsonb,timeout_milliseconds integer default 1000)
returns bigint language plpgsql as $mock$
declare rid bigint;
begin
 if current_setting('hag.fixture_net_fail',true)='yes' then raise exception 'Synthetic transport failure';end if;
 insert into net.fixture_requests(url,body,headers,timeout_ms) values(url,body,headers,timeout_milliseconds) returning id into rid;
 return rid;
end $mock$;
do $qa$
declare k text:=repeat('0123456789abcdef',4); r record; g bigint; j uuid:=gen_random_uuid(); expected jsonb;
begin
 if (select count(*) from hag_private.delivery_scheduler_state where not enabled)<>4 then raise exception 'Scheduler not default off';end if;
 if exists(select 1 from pg_roles where rolname in ('anon','authenticated','service_role','hag_gmail_dispatch','hag_gmail_control','hag_subscription_runtime','hag_campaign_email','hag_campaign_sms','hag_sms_dispatch')
 and (has_function_privilege(oid,'hag_private.delivery_scheduler_tick(text)','execute')
 or has_function_privilege(oid,'hag_private.delivery_scheduler_has_work(text)','execute')
 or has_table_privilege(oid,'hag_private.delivery_scheduler_state','select,insert,update,delete'))) then raise exception 'Scheduler permission leak';end if;
 for r in select lane from hag_private.delivery_scheduler_state loop
  if hag_private.delivery_scheduler_tick(r.lane)<>'disabled' then raise exception 'Disabled lane accepted';end if;
 end loop;
 if hag_private.delivery_scheduler_tick('https://example.invalid')<>'invalid-lane' then raise exception 'Untrusted lane accepted';end if;
 update hag_private.delivery_scheduler_state set enabled=true;
 for r in select lane from hag_private.delivery_scheduler_state loop
  if hag_private.delivery_scheduler_tick(r.lane)<>'no-work' then raise exception 'Disabled delivery lane accepted';end if;
 end loop;
 g:=(hag_private.gmail_status()->>'generation')::bigint;
 if not hag_private.gmail_store(g,'fixture-encrypted','fixture') then raise exception 'Fixture store';end if;
 g:=(hag_private.gmail_status()->>'generation')::bigint;
 execute 'set local role hag_gmail_release_operator';
 if not hag_private.gmail_record_sender_review(g,'no-reply@heartlandathleticsgroup.com','fixture-review',true,true,true,true,true,true,true)
 or not hag_private.gmail_enable_reviewed(g) then raise exception 'Fixture enable';end if;
 execute 'reset role';
 if hag_private.delivery_scheduler_tick('welcome')<>'no-work' then raise exception 'Empty outbox generated request';end if;
 insert into hag_private.subscription_email_outbox(id,request_id,payload,key_version,deadline)
 values(j,gen_random_uuid(),decode('00','hex'),'fixture',clock_timestamp()+interval '5 minutes');
 -- Missing or duplicated key fails closed. Other lanes' keys never needed.
 if hag_private.delivery_scheduler_tick('welcome')<>'configuration-unavailable' then raise exception 'Missing key accepted';end if;
 if hag_private.delivery_scheduler_tick('welcome')<>'throttled' then raise exception 'Failed attempts not throttled';end if;
 update hag_private.delivery_scheduler_state set last_attempt_at=null where lane='welcome';
 insert into vault.decrypted_secrets values('hag_scheduler_welcome_hmac',k),('hag_scheduler_welcome_hmac',k);
 if hag_private.delivery_scheduler_tick('welcome')<>'configuration-unavailable' then raise exception 'Duplicate key accepted';end if;
 delete from vault.decrypted_secrets;
 insert into vault.decrypted_secrets values('hag_scheduler_welcome_hmac',k);
 update hag_private.delivery_scheduler_state set last_attempt_at=null where lane='welcome';
 perform set_config('hag.fixture_net_fail','yes',true);
 if hag_private.delivery_scheduler_tick('welcome')<>'enqueue-unavailable' then raise exception 'Transport failure not categorical';end if;
 if exists(select 1 from net.fixture_requests) then raise exception 'Unexpected request';end if;
 perform set_config('hag.fixture_net_fail','no',true);
 update hag_private.delivery_scheduler_state set last_attempt_at=null where lane='welcome';
 if hag_private.delivery_scheduler_tick('welcome')<>'enqueued' then raise exception 'Fixture enqueue failed';end if;
 if hag_private.delivery_scheduler_tick('welcome')<>'throttled' then raise exception 'Cadence fence failed';end if;
 if (select count(*) from net.fixture_requests)<>1 then raise exception 'Expected exactly one request';end if;
 select * into r from net.fixture_requests;
 expected:=hag_private.delivery_scheduler_envelope('welcome',k,(r.headers->>'x-hag-timestamp')::bigint,(r.headers->>'x-hag-nonce')::uuid);
 if r.url is distinct from expected->>'url' or r.body is distinct from expected->'body'
 or r.headers is distinct from expected->'headers' or r.timeout_ms<>5000
 or r.headers ? 'Authorization' or position(k in r.headers::text)>0
 then raise exception 'Unsafe scheduler request';end if;
 if not exists(select 1 from hag_private.delivery_scheduler_state where lane='welcome' and last_result='enqueued' and last_request_id=r.id and last_enqueued_at is not null) then raise exception 'Missing enqueue evidence';end if;
 -- Pause wins over the cadence and queue, without cancelling consent or jobs.
 update hag_private.delivery_scheduler_state set enabled=false where lane='welcome';
 if hag_private.delivery_scheduler_tick('welcome')<>'disabled' then raise exception 'Emergency pause ignored';end if;
 if not exists(select 1 from hag_private.subscription_email_outbox where id=j and state='queued') then raise exception 'Scheduler modified delivery state';end if;
 if (select count(*) from net.fixture_requests)<>1 then raise exception 'Duplicate request';end if;
 for r in select lane from hag_private.delivery_scheduler_state where lane<>'welcome' loop
  if hag_private.delivery_scheduler_tick(r.lane)<>'no-work' then raise exception 'Email enabled another lane';end if;
 end loop;
 -- SMS acknowledgment and campaign workers are independently gated.
 -- Stage real synthetic consent and a reviewed campaign, with no provider call.
 declare
  m uuid; d uuid:=gen_random_uuid(); rev_id uuid; draft_result jsonb;
  phone text:='+12025550123'; rules jsonb:='[{"sport":"basketball","update":"camps-clinics"}]';
 begin
  if not hag_private.sms_stage_join(gen_random_uuid(),'Fixture',true,phone,array['basketball'],array['camps-clinics'],true,'hag-sports-v1',encode(extensions.digest(repeat('b',24),'sha256'),'hex'))
  or not hag_private.sms_record_inbound('SM'||repeat('2',32),phone,'join',repeat('b',24)) then raise exception 'SMS fixture';end if;
  select id into m from hag_private.hag_contact_methods where destination=phone;
  update hag_private.sms_release_gate set enabled=true where singleton;
  update hag_private.sms_budget_limits set daily_segments=10,monthly_segments=10 where singleton;
  if hag_private.delivery_scheduler_tick('ack')<>'no-work' then raise exception 'Unknown timezone accepted';end if;
  -- Disposable rollback transaction: extra synthetic zone covers all CI hours.
  alter table hag_private.sms_recipient_timezone drop constraint sms_recipient_timezone_zone_check;
  insert into hag_private.sms_jurisdiction_policy values('IL','08:00','19:00',array[1,2,3,4,5,6,7],clock_timestamp()+interval '1 day');
  insert into hag_private.sms_recipient_timezone(method_id,zone,verified_at,jurisdiction,verified_by)
   select m,v,clock_timestamp(),'IL','00000000-0000-4000-8000-000000000001' from unnest(array['America/New_York','America/Chicago','America/Denver','America/Los_Angeles','America/Phoenix','America/Anchorage','America/Adak','Pacific/Honolulu','America/Puerto_Rico','Pacific/Guam','Pacific/Pago_Pago','Asia/Kolkata']) v where (clock_timestamp() at time zone v)::time between time '08:05' and time '18:55' limit 1;
  if not hag_private.sms_quiet_allowed(m,clock_timestamp()) then raise exception 'Fixture timezone';end if;
  insert into vault.decrypted_secrets values('hag_scheduler_ack_hmac',repeat('123456789abcdef0',4)),('hag_scheduler_campaign_sms_hmac',repeat('23456789abcdef01',4));
  if hag_private.delivery_scheduler_tick('ack')<>'enqueued' then raise exception 'Ack enqueue failed';end if;
  if hag_private.delivery_scheduler_tick('ack')<>'throttled' then raise exception 'Ack cadence failed';end if;
  if hag_private.delivery_scheduler_tick('campaign-sms')<>'no-work' then raise exception 'Ack unlocked campaign';end if;
  perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
  perform set_config('request.jwt.claims','{"session_id":"00000000-0000-4000-8000-000000000002","aal":"aal2"}',true);
  perform set_config('hag.fixture.gate','authorized',true);
  insert into auth.mfa_amr_claims(session_id,created_at,updated_at,authentication_method) values('00000000-0000-4000-8000-000000000002',now(),now(),'totp');
  execute 'set local role authenticated';
  draft_result:=public.hag_sport_admin_drafts('save',d,0,'Fixture','Body',rules,'sms');
  draft_result:=public.hag_sport_admin_campaign_review('review',d,1);rev_id:=(draft_result->>'reviewId')::uuid;
  draft_result:=public.hag_sport_admin_campaign_review('approve',d,1,rev_id);
  execute 'reset role';
  if hag_private.campaign_stage(rev_id,clock_timestamp()+interval '1 hour')<>1 then raise exception 'Campaign fixture stage';end if;
  update hag_private.campaign_channel_gate set enabled=true,provider_reviewed=true,daily_units=10,monthly_units=10 where channel='sms';
  if hag_private.delivery_scheduler_tick('campaign-sms')<>'no-work' then raise exception 'Unapproved campaign accepted';end if;
  update hag_private.campaign_send_authorization set authorized=true,max_units=10 where review_id=rev_id;
  -- Synthetic fixture: the SMS campaign must have ten available segments in
  -- the shared provider limit, channel limit and approved campaign limit.
  update hag_private.sms_budget_limits set daily_segments=9 where singleton;
  if hag_private.delivery_scheduler_tick('campaign-sms')<>'no-work' then raise exception 'Shared SMS cap below exact cost';end if;
  update hag_private.sms_budget_limits set daily_segments=10 where singleton;
  update hag_private.campaign_channel_gate set monthly_units=9 where channel='sms';
  if hag_private.delivery_scheduler_tick('campaign-sms')<>'no-work' then raise exception 'Campaign monthly cap below exact cost';end if;
  update hag_private.campaign_channel_gate set monthly_units=10 where channel='sms';
  update hag_private.campaign_send_authorization set max_units=9 where review_id=rev_id;
  if hag_private.delivery_scheduler_tick('campaign-sms')<>'no-work' then raise exception 'Review cap below exact cost';end if;
  update hag_private.campaign_send_authorization set max_units=10 where review_id=rev_id;
  if hag_private.delivery_scheduler_tick('campaign-sms')<>'enqueued' then raise exception 'Campaign SMS enqueue failed';end if;
  if hag_private.delivery_scheduler_tick('campaign-sms')<>'throttled' then raise exception 'Campaign SMS cadence failed';end if;
  if hag_private.delivery_scheduler_tick('campaign-email')<>'no-work' then raise exception 'SMS unlocked email';end if;
  if (select count(*) from net.fixture_requests)<>3 then raise exception 'Unexpected request count';end if;
  -- Exercise campaign email separately without depending on Twilio configuration.
  if not hag_private.sport_email_signup(gen_random_uuid(),'Fixture email',true,'scheduler-fixture@example.com',array['basketball'],array['camps-clinics'],true,'hag-sports-v1',repeat('a',64),'fixture') then raise exception 'Email fixture signup';end if;
  d:=gen_random_uuid();
  execute 'set local role authenticated';
  draft_result:=public.hag_sport_admin_drafts('save',d,0,'Fixture','Email body',rules,'email');
  draft_result:=public.hag_sport_admin_campaign_review('review',d,1);rev_id:=(draft_result->>'reviewId')::uuid;
  draft_result:=public.hag_sport_admin_campaign_review('approve',d,1,rev_id);
  execute 'reset role';
  if hag_private.campaign_stage(rev_id,clock_timestamp()+interval '1 hour')<>1 then raise exception 'Email campaign fixture stage';end if;
  update hag_private.campaign_channel_gate set enabled=true,provider_reviewed=true,daily_units=10,monthly_units=10 where channel='email';
  update hag_private.campaign_send_authorization set authorized=true,max_units=10 where review_id=rev_id;
  delete from vault.decrypted_secrets where name in ('hag_scheduler_ack_hmac','hag_scheduler_campaign_sms_hmac');
  insert into vault.decrypted_secrets values('hag_scheduler_campaign_email_hmac',repeat('3456789abcdef012',4));
  if hag_private.delivery_scheduler_tick('campaign-email')<>'enqueued' then raise exception 'Email campaign requires SMS configuration';end if;
  if hag_private.delivery_scheduler_tick('campaign-email')<>'throttled' then raise exception 'Email campaign cadence failed';end if;
  if (select count(*) from net.fixture_requests)<>4 then raise exception 'Expected four lane requests';end if;
  if not exists(select 1 from net.fixture_requests where url like '%/hag-campaign-email') then raise exception 'Wrong email campaign URL';end if;
  -- Fixture transaction only, rolled back at the end of this SQL test.
  if not hag_private.campaign_reserve_shared('email',1,current_date) then raise exception 'Fixture reservation';end if;
  update hag_private.subscription_email_limits set daily=1 where singleton;
  update hag_private.delivery_scheduler_state set last_attempt_at=null,enabled=true where lane in ('welcome','campaign-email');
  if hag_private.delivery_scheduler_tick('welcome')<>'no-work' or hag_private.delivery_scheduler_tick('campaign-email')<>'no-work' then raise exception 'Shared email exhaustion not enforced';end if;
  update hag_private.subscription_email_limits set daily=80,monthly=1 where singleton;
  if hag_private.delivery_scheduler_tick('welcome')<>'no-work' or hag_private.delivery_scheduler_tick('campaign-email')<>'no-work' then raise exception 'Monthly email exhaustion not enforced';end if;
  if (select sum(reserved) from hag_private.subscription_email_quota)<>2 then raise exception 'Scheduler altered quota';end if;
  if (select count(*) from net.fixture_requests)<>4 then raise exception 'Exhausted quota generated request';end if;
  -- Aggregate health is read-only, distinguishes acceptance from delivery
  -- and never exposes synthetic recipient identifiers or signing material.
  declare h jsonb;
  begin
   h:=hag_private.delivery_scheduler_health();
   if h#>>'{scheduler,welcome,capacity}'<>'false' or h#>>'{scheduler,campaign-email,capacity}'<>'false' then raise exception 'Health quota mismatch';end if;
   if (h#>>'{welcome,pending}')::int<1 or (h#>>'{campaign,email,pending}')::int<>1 or (h#>>'{campaign,sms,pending}')::int<>1 or (h#>>'{ack,pending}')::int<>1 then raise exception 'Health pending mismatch';end if;
   if h#>>'{welcome,acceptedNotDelivered}'<>'0' or h#>>'{campaign,email,delivered}'<>'0' or h#>>'{ack,delivered}'<>'0' then raise exception 'Health fabricated provider evidence';end if;
   if position('scheduler-fixture@example.com' in h::text)>0 or position(phone in h::text)>0 or position(k in h::text)>0 or position('last_request_id' in h::text)>0 then raise exception 'Health sensitive output';end if;
   update hag_private.campaign_delivery_queue set state='reserved',reserved_at=statement_timestamp()-interval '2 minutes' where channel='sms';
   update hag_private.sms_confirmation_outbox set state='reserved',reserved_at=statement_timestamp()-interval '2 minutes' where method_id=m;
   h:=hag_private.delivery_scheduler_health();
   if h#>>'{campaign,sms,stalled}'<>'1' or h#>>'{ack,stalledReservation}'<>'1' then raise exception 'Stalled detection failed';end if;
   if not exists(select 1 from hag_private.campaign_delivery_queue where channel='sms' and state='reserved') then raise exception 'Health changed queue';end if;
   if exists(select 1 from pg_roles where rolname in ('anon','authenticated','service_role','hag_gmail_dispatch','hag_gmail_control','hag_subscription_runtime','hag_campaign_email','hag_campaign_sms','hag_sms_dispatch') and (has_function_privilege(oid,'hag_private.delivery_scheduler_health()','execute') or has_function_privilege(oid,'hag_private.delivery_scheduler_capacity(text)','execute'))) then raise exception 'Health permission leak';end if;
  end;
  if not exists(select 1 from net.fixture_requests where url like '%/hag-sms-worker') or not exists(select 1 from net.fixture_requests where url like '%/hag-campaign-sms') then raise exception 'Wrong lane URL';end if;
 end;
end $qa$;
rollback;
select 'PASS: private default-off scheduler, named Vault key, fixed pg_net request, failure throttling, pause and independent lanes (synthetic only)' as result;


-- Test real session identity (not merely SET ROLE) and exact grant boundary.
begin;
do $qa$
begin
 if not exists(select 1 from pg_roles where rolname='hag_delivery_scheduler_job' and not (rolcanlogin or rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls or rolinherit)) then raise exception 'Scheduler role not dormant';end if;
 if exists(select 1 from pg_auth_members where member='hag_delivery_scheduler_job'::regrole or roleid='hag_delivery_scheduler_job'::regrole) then raise exception 'Scheduler membership leak';end if;
 if not has_function_privilege('hag_delivery_scheduler_job','hag_private.delivery_scheduler_run()','execute')
 or has_function_privilege('hag_delivery_scheduler_job','hag_private.delivery_scheduler_tick(text)','execute')
 or has_function_privilege('hag_delivery_scheduler_job','hag_private.delivery_scheduler_envelope(text,text,bigint,uuid)','execute')
 or has_function_privilege('hag_delivery_scheduler_job','hag_private.delivery_scheduler_health()','execute')
 or has_function_privilege('hag_delivery_scheduler_job','hag_private.delivery_emergency_pause(text)','execute')
 or has_function_privilege('hag_delivery_scheduler_job','hag_private.gmail_disable(boolean)','execute')
 or has_table_privilege('hag_delivery_scheduler_job','hag_private.delivery_scheduler_state','select,insert,update,delete')
 or has_table_privilege('hag_delivery_scheduler_job','hag_private.gmail_connection','select,insert,update,delete') then raise exception 'Scheduler privilege boundary';end if;
 if exists(select 1 from pg_proc where pronamespace='hag_private'::regnamespace and oid<>'hag_private.delivery_scheduler_run()'::regprocedure and has_function_privilege('hag_delivery_scheduler_job',oid,'execute')) then raise exception 'Unexpected private function grant';end if;
 if hag_private.delivery_scheduler_run() is not null then raise exception 'Wrong session accepted';end if;
 execute 'set local role hag_delivery_scheduler_job';
 if hag_private.delivery_scheduler_run() is not null then raise exception 'SET ROLE impersonation accepted';end if;
 execute 'reset role';
end $qa$;
set session authorization hag_delivery_scheduler_job;
do $qa$
begin
 if hag_private.delivery_scheduler_run() is distinct from '{"welcome":"disabled","ack":"disabled","campaign-email":"disabled","campaign-sms":"disabled"}'::jsonb then raise exception 'Restricted scheduler disabled denial';end if;
end $qa$;
reset session authorization;
rollback;
select 'PASS: dormant scheduler identity, fixed execution grant, exact session identity, all lanes disabled' as result;

-- Emergency pause on disposable fixtures, preserving existing consent and
-- standard unsubscribe state; no actual providers or secrets.
begin;
do $qa$
declare g bigint; consent_count bigint; suppression_count bigint;
begin
 g:=(hag_private.gmail_status()->>'generation')::bigint;
 if not hag_private.gmail_store(g,'fixture-encrypted','fixture') then raise exception 'Fixture store';end if;
 g:=(hag_private.gmail_status()->>'generation')::bigint;
 execute 'set local role hag_gmail_release_operator';
 if not hag_private.gmail_record_sender_review(g,'no-reply@heartlandathleticsgroup.com','fixture-review',true,true,true,true,true,true,true)
 or not hag_private.gmail_enable_reviewed(g) then raise exception 'Fixture enable';end if;
 execute 'reset role';
 update hag_private.delivery_scheduler_state set enabled=true;
 update hag_private.sms_release_gate set enabled=true;
 update hag_private.campaign_channel_gate set enabled=true,provider_reviewed=true,daily_units=10,monthly_units=10;
 select count(*) into consent_count from hag_private.hag_consent_events;
 select count(*) into suppression_count from hag_private.hag_suppressions;
 if hag_private.delivery_emergency_pause('invalid') then raise exception 'Invalid pause accepted';end if;
 if not hag_private.delivery_emergency_pause('email') then raise exception 'Email pause failed';end if;
 if exists(select 1 from hag_private.gmail_connection where enabled or generation<>g+1 or credential is distinct from 'fixture-encrypted')
 or exists(select 1 from hag_private.delivery_scheduler_state where lane in ('welcome','campaign-email') and enabled)
 or exists(select 1 from hag_private.campaign_channel_gate where channel='email' and enabled) then raise exception 'Email pause incomplete';end if;
 if (select count(*) from hag_private.delivery_scheduler_state where lane in ('ack','campaign-sms') and enabled)<>2
 or not exists(select 1 from hag_private.sms_release_gate where enabled)
 or not exists(select 1 from hag_private.campaign_channel_gate where channel='sms' and enabled) then raise exception 'Email pause affected SMS';end if;
 if not hag_private.delivery_emergency_pause('sms') then raise exception 'SMS pause failed';end if;
 if exists(select 1 from hag_private.delivery_scheduler_state where enabled)
 or exists(select 1 from hag_private.sms_release_gate where enabled)
 or exists(select 1 from hag_private.campaign_channel_gate where enabled) then raise exception 'SMS pause incomplete';end if;
 if not hag_private.delivery_emergency_pause('all') or (select generation from hag_private.gmail_connection where singleton)<>g+1 then raise exception 'Repeated pause changed generation';end if;
 if (select count(*) from hag_private.hag_consent_events)<>consent_count or (select count(*) from hag_private.hag_suppressions)<>suppression_count then raise exception 'Pause changed consent';end if;
end $qa$;
rollback;
select 'PASS: independent emergency channel pause, generation fence, preserved credential and consent, repeat-safe stop' as result;

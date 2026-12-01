-- Disposable full schema only, after signed-welcome and scheduler release.
begin;
-- Disposable SQL doubles: no actual extensions, secrets or HTTP.
create schema vault;
create schema net;
create table vault.decrypted_secrets(name text,decrypted_secret text);
create table net.fixture_requests(id bigint generated always as identity,url text,body jsonb,headers jsonb,timeout_ms integer);
create function net.http_post(url text,body jsonb default '{}'::jsonb,params jsonb default '{}'::jsonb,headers jsonb default '{}'::jsonb,timeout_milliseconds integer default 1000)
returns bigint language plpgsql as $mock$
declare rid bigint;
begin
 if current_setting('hag.fixture_net_fail',true)='yes' then raise exception 'Synthetic transport failure';end if;
 insert into net.fixture_requests(url,body,headers,timeout_ms) values(url,body,headers,timeout_milliseconds) returning id into rid;
 return rid;
end $mock$;
do $qa$
declare result text;g bigint;recent uuid:=gen_random_uuid();
begin
 if hag_private.gmail_scheduler_tick()<>'disabled' then raise exception 'Scheduler enabled';end if;
 if hag_private.gmail_scheduler_run() is not null then raise exception 'Owner session accepted';end if;
 execute 'set local role hag_gmail_scheduler_job';
 if hag_private.gmail_scheduler_run() is not null then raise exception 'SET ROLE accepted';end if;
 execute 'reset role';
 insert into hag_private.gmail_worker_nonces(nonce,issued_at,consumed_at)
 select gen_random_uuid(),clock_timestamp()-interval '25 hours',clock_timestamp()-interval '25 hours' from generate_series(1,201);
 insert into hag_private.gmail_worker_nonces(nonce,issued_at) values(recent,clock_timestamp()-interval '25 hours');
 if hag_private.gmail_scheduler_nonce_cleanup()<>200 or hag_private.gmail_scheduler_nonce_cleanup()<>1 or hag_private.gmail_scheduler_nonce_cleanup()<>0
 or not exists(select 1 from hag_private.gmail_worker_nonces where nonce=recent) then raise exception 'Cleanup boundary';end if;
 update hag_private.gmail_scheduler_state set enabled=true;
 if hag_private.gmail_scheduler_tick()<>'no-work' then raise exception 'Disabled Gmail gate bypassed';end if;
 g:=(hag_private.gmail_status()->>'generation')::bigint;
 if not hag_private.gmail_store(g,'fixture-encrypted','fixture') then raise exception 'Fixture store';end if;
 g:=(hag_private.gmail_status()->>'generation')::bigint;
 execute 'set local role hag_gmail_release_operator';
 if not hag_private.gmail_record_sender_review(g,'no-reply@heartlandathleticsgroup.com','fixture-review',true,true,true,true,true,true,true)
 or not hag_private.gmail_enable_reviewed(g) then raise exception 'Fixture enable';end if;
 execute 'reset role';
 if hag_private.gmail_scheduler_tick()<>'no-work' then raise exception 'Empty queue dispatched';end if;
 if not hag_private.sport_email_signup(gen_random_uuid(),'Scheduler Fixture',true,'scheduler-fixture@example.com',array['basketball'],array['general'],true,'hag-sports-v1',repeat('a',64),'fixture') then raise exception 'Fixture signup';end if;
 update hag_private.subscription_email_limits set daily=1,monthly=1 where singleton;
 if not hag_private.campaign_reserve_shared('email',1,current_date) then raise exception 'Fixture quota';end if;
 if hag_private.gmail_scheduler_tick()<>'no-work' then raise exception 'Quota exhaustion bypass';end if;
 delete from hag_private.subscription_email_quota;
 if hag_private.gmail_scheduler_tick()<>'configuration-unavailable' then raise exception 'Missing key accepted';end if;
 if hag_private.gmail_scheduler_tick()<>'throttled' then raise exception 'Throttle bypass';end if;
 update hag_private.gmail_scheduler_state set last_attempt_at=null;
 insert into vault.decrypted_secrets values('hag_scheduler_welcome_hmac',repeat('0123456789abcdef',4)),('hag_scheduler_welcome_hmac',repeat('123456789abcdef0',4));
 if hag_private.gmail_scheduler_tick()<>'configuration-unavailable' then raise exception 'Duplicate key accepted';end if;
 delete from vault.decrypted_secrets where decrypted_secret=repeat('123456789abcdef0',4);
 update hag_private.gmail_scheduler_state set last_attempt_at=null;
 perform set_config('hag.fixture_net_fail','yes',true);
 if hag_private.gmail_scheduler_tick()<>'enqueue-unavailable' then raise exception 'Transport failure misclassified';end if;
 perform set_config('hag.fixture_net_fail','no',true);
 update hag_private.gmail_scheduler_state set last_attempt_at=null;
 if hag_private.gmail_scheduler_tick()<>'enqueued' then raise exception 'Fixture enqueue failed';end if;
 if (select count(*) from net.fixture_requests where url='https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-gmail-worker' and body='{}'::jsonb and timeout_ms=5000 and headers->>'Content-Type'='application/json' and headers->>'x-hag-signature'=hag_private.gmail_worker_sign(repeat('0123456789abcdef',4),(headers->>'x-hag-timestamp')::bigint,(headers->>'x-hag-nonce')::uuid) and not headers?'Authorization')<>1
 or exists(select 1 from hag_private.subscription_email_quota) then raise exception 'Unexpected envelope or quota mutation';end if;
 if hag_private.gmail_scheduler_tick()<>'throttled' then raise exception 'Repeat enqueue';end if;
 -- Separate volatile calls from subquery snapshots; planner may evaluate
 -- an uncorrelated subquery before the volatile expression.
 if not hag_private.gmail_scheduler_pause() then raise exception 'Pause failed';end if;
 if not hag_private.gmail_scheduler_pause() then raise exception 'Repeated pause failed';end if;
 if exists(select 1 from hag_private.gmail_connection where enabled or generation<>g+1 or credential is distinct from 'fixture-encrypted') then raise exception 'Pause generation or credential boundary';end if;
 if exists(select 1 from hag_private.gmail_scheduler_state where enabled) then raise exception 'Pause scheduler boundary';end if;
 if not exists(select 1 from hag_private.subscription_email_outbox where state='queued') then raise exception 'Pause queue boundary';end if;
end $qa$;
rollback;
begin;
set session authorization hag_gmail_scheduler_job;
do $qa$
begin
 if hag_private.gmail_scheduler_run() is distinct from 'disabled' then raise exception 'Restricted session failed';end if;
end $qa$;
reset session authorization;
rollback;
select 'PASS: exact dormant Gmail-only scheduler, restricted session identity, shared quota, replay cleanup, throttle and non-destructive pause' as result;

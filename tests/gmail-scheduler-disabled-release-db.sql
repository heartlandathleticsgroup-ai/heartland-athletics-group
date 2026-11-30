-- Disposable full schema only, after signed-welcome and scheduler release.
begin;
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
 if not hag_private.gmail_scheduler_pause() or not hag_private.gmail_scheduler_pause()
 or exists(select 1 from hag_private.gmail_connection where enabled or generation<>g+1 or credential is distinct from 'fixture-encrypted')
 or exists(select 1 from hag_private.gmail_scheduler_state where enabled)
 or not exists(select 1 from hag_private.subscription_email_outbox where state='queued') then raise exception 'Pause boundary';end if;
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

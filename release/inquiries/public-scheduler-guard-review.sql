-- REVIEW ONLY: replace one installed function, never reinstall tables or grants.
begin;
set local lock_timeout='2s';
do $guard$ begin
 if not exists(select 1 from pg_proc p where p.oid='hag_private.native_inquiry_scheduler_tick()'::regprocedure and p.prosrc=$old$
declare request_id bigint;
begin
 perform 1 from hag_private.native_inquiry_scheduler_gate where singleton and enabled for update;
 if not found then return null;end if;
 if not exists(select 1 from hag_private.gmail_connection c join hag_private.gmail_sender_review r on r.generation=c.generation where c.singleton and c.enabled and c.credential is not null and r.sender='no-reply@heartlandathleticsgroup.com') then return null;end if;
 if not hag_private.gmail_scheduler_capacity() then return null;end if;
 if (select count(*) from hag_private.native_inquiry_notification where claimed_at>=clock_timestamp()-interval '24 hours')>=10 then return null;end if;
 if not hag_private.native_inquiry_issue_wake() then return null;end if;
 -- A wake has no credentials, destinations, content or capability to choose a record.
 select net.http_post(url:='https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-inquiry-worker',body:='{}'::jsonb,headers:='{"Content-Type":"application/json"}'::jsonb,timeout_milliseconds:=15000) into request_id;
 return request_id;
end$old$ and pg_get_userbyid(p.proowner)='postgres' and p.proacl::text='{postgres=X/postgres}' and not p.prosecdef and p.proconfig @> array['search_path=""','lock_timeout=2s']) then raise exception 'Unexpected installed scheduler';end if;
 if exists(select 1 from hag_private.native_inquiry_gate where enabled or public_enabled or pilot_request is not null) or exists(select 1 from hag_private.native_inquiry_dispatch_gate where enabled) or exists(select 1 from hag_private.native_inquiry_scheduler_gate where enabled) or exists(select 1 from hag_private.native_inquiry_machine_lanes where enabled) or exists(select 1 from cron.job where jobname like 'hag-inquiry-%') then raise exception 'Containment required';end if;
end $guard$;
create or replace function hag_private.native_inquiry_scheduler_tick() returns bigint
language plpgsql security invoker set search_path='' set lock_timeout='2s' as $$
declare request_id bigint;
begin
 perform 1 from hag_private.native_inquiry_scheduler_gate where singleton and enabled for update;
 if not found then return null;end if;
 -- Automatic scheduling is exclusively public release; a private pilot uses a manual wake.
 if not exists(select 1 from hag_private.native_inquiry_gate where singleton and enabled and public_enabled and pilot_request is null) then return null;end if;
 if not exists(select 1 from hag_private.gmail_connection c join hag_private.gmail_sender_review r on r.generation=c.generation where c.singleton and c.enabled and c.credential is not null and r.sender='no-reply@heartlandathleticsgroup.com') then return null;end if;
 if not hag_private.gmail_scheduler_capacity() then return null;end if;
 if (select count(*) from hag_private.native_inquiry_notification where claimed_at>=clock_timestamp()-interval '24 hours')>=10 then return null;end if;
 if not hag_private.native_inquiry_issue_wake() then return null;end if;
 -- A wake has no credentials, destinations, content or capability to choose a record.
 select net.http_post(url:='https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-inquiry-worker',body:='{}'::jsonb,headers:='{"Content-Type":"application/json"}'::jsonb,timeout_milliseconds:=15000) into request_id;
 return request_id;
end$$;
do $verify$ begin
 if not exists(select 1 from pg_proc p where p.oid='hag_private.native_inquiry_scheduler_tick()'::regprocedure and p.prosrc=$new$
declare request_id bigint;
begin
 perform 1 from hag_private.native_inquiry_scheduler_gate where singleton and enabled for update;
 if not found then return null;end if;
 -- Automatic scheduling is exclusively public release; a private pilot uses a manual wake.
 if not exists(select 1 from hag_private.native_inquiry_gate where singleton and enabled and public_enabled and pilot_request is null) then return null;end if;
 if not exists(select 1 from hag_private.gmail_connection c join hag_private.gmail_sender_review r on r.generation=c.generation where c.singleton and c.enabled and c.credential is not null and r.sender='no-reply@heartlandathleticsgroup.com') then return null;end if;
 if not hag_private.gmail_scheduler_capacity() then return null;end if;
 if (select count(*) from hag_private.native_inquiry_notification where claimed_at>=clock_timestamp()-interval '24 hours')>=10 then return null;end if;
 if not hag_private.native_inquiry_issue_wake() then return null;end if;
 -- A wake has no credentials, destinations, content or capability to choose a record.
 select net.http_post(url:='https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-inquiry-worker',body:='{}'::jsonb,headers:='{"Content-Type":"application/json"}'::jsonb,timeout_milliseconds:=15000) into request_id;
 return request_id;
end$new$ and pg_get_userbyid(p.proowner)='postgres' and p.proacl::text='{postgres=X/postgres}' and not p.prosecdef and p.proconfig @> array['search_path=""','lock_timeout=2s']) then raise exception 'Scheduler verification failed';end if;
end $verify$;
commit;

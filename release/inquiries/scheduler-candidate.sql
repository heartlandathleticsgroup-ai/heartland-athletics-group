-- Installable dormant scheduler. No job registration or network call at install.
begin;
create table hag_private.native_inquiry_scheduler_gate(singleton boolean primary key check(singleton),enabled boolean not null default false);
insert into hag_private.native_inquiry_scheduler_gate values(true,false);
alter table hag_private.native_inquiry_scheduler_gate enable row level security;
alter table hag_private.native_inquiry_scheduler_gate force row level security;
revoke all on hag_private.native_inquiry_scheduler_gate from public,anon,authenticated,service_role;
create function hag_private.native_inquiry_scheduler_tick() returns bigint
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
revoke all on function hag_private.native_inquiry_scheduler_tick() from public,anon,authenticated,service_role;
commit;

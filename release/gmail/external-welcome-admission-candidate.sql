-- Draft additive release after installed signed welcome and dormant scheduler.
-- No extension, login, job, key, send, or enrollment activation.
begin;
set local lock_timeout='3s';
set local statement_timeout='60s';
do $guard$
begin
 if to_regclass('hag_private.gmail_scheduler_state') is null
 or to_regclass('hag_private.gmail_external_admission') is not null
 or exists(select 1 from hag_private.gmail_scheduler_state where enabled or last_attempt_at is not null)
 or exists(select 1 from hag_private.gmail_connection where enabled)
 or exists(select 1 from hag_private.gmail_worker_nonces)
 or exists(select 1 from hag_private.subscription_email_outbox)
 or exists(select 1 from hag_private.sms_confirmation_outbox)
 or exists(select 1 from hag_private.campaign_delivery_queue)
 or exists(select 1 from hag_private.sms_enrollment_gate where enabled)
 or exists(select 1 from hag_private.sms_release_gate where enabled)
 or exists(select 1 from hag_private.sms_budget_limits where daily_segments<>0 or monthly_segments<>0)
 or exists(select 1 from hag_private.campaign_channel_gate where enabled or provider_reviewed or daily_units<>0 or monthly_units<>0)
 or exists(select 1 from pg_stat_activity where usename like 'hag_%')
 or not pg_has_role('hag_gmail_dispatch_login','hag_gmail_dispatch','member')
 or not has_function_privilege('hag_gmail_dispatch','hag_private.gmail_worker_consume(uuid,bigint)','execute')
 or not has_function_privilege('hag_gmail_dispatch','hag_private.gmail_claim()','execute')
 or not has_function_privilege('hag_gmail_dispatch','hag_private.gmail_reserve(uuid,uuid,text,text)','execute')
 or not has_function_privilege('hag_gmail_dispatch','hag_private.gmail_dispatch_allowed(uuid,bigint,text,text,text)','execute')
 or exists(select 1 from pg_extension where extname in ('pg_cron','pg_net'))
 or exists(select 1 from pg_roles where rolname in ('hag_gmail_dispatch_login','hag_gmail_scheduler_job','hag_subscription_gateway_login') and rolcanlogin)
 then raise exception 'Expected dormant Gmail release baseline';end if;
end $guard$;
create table hag_private.gmail_external_admission(
 singleton boolean primary key default true check(singleton),
 nonce uuid, generation bigint, admitted_at timestamptz, expires_at timestamptz,
 claimed boolean not null default false, job_id uuid, ticket uuid,
 check((nonce is null and generation is null and admitted_at is null and expires_at is null) or
 (nonce is not null and generation is not null and admitted_at is not null and expires_at is not null))
);
insert into hag_private.gmail_external_admission(singleton) values(true);
alter table hag_private.gmail_external_admission enable row level security;
alter table hag_private.gmail_external_admission force row level security;
revoke all on hag_private.gmail_external_admission from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_gmail_control,hag_subscription_runtime;
-- Serialize with installed owner-only pause. Consume only after gate, quota,
-- cadence and eligible pending-work prefilter; authoritative reserve unchanged.
create function hag_private.gmail_external_admit(p_nonce uuid,p_epoch bigint)
returns boolean language plpgsql security definer set search_path='' as $admit$
declare s hag_private.gmail_scheduler_state; a hag_private.gmail_external_admission; g bigint; t timestamptz:=clock_timestamp();
begin
 select * into s from hag_private.gmail_scheduler_state where singleton for update skip locked;
 if not found or not s.enabled then return false;end if;
 select * into a from hag_private.gmail_external_admission where singleton for update;
 if a.expires_at>t or (s.last_attempt_at is not null and s.last_attempt_at>t-interval '300 seconds') then return false;end if;
 select generation into g from hag_private.gmail_connection where singleton and enabled and credential is not null;
 if g is null or not hag_private.gmail_scheduler_capacity()
 or not exists(select 1 from hag_private.subscription_email_outbox where state in ('queued','retry','leased') and (state<>'leased' or lease_until<=t) and next_at<=t and deadline>t)
 then return false;end if;
 if not hag_private.gmail_worker_consume(p_nonce,p_epoch) then return false;end if;
 update hag_private.gmail_scheduler_state set last_attempt_at=t where singleton;
 update hag_private.gmail_external_admission set nonce=p_nonce,generation=g,admitted_at=t,expires_at=t+interval '90 seconds',claimed=false,job_id=null,ticket=null where singleton;
 return true;
end $admit$;
create function hag_private.gmail_external_valid(p_nonce uuid)
returns boolean language plpgsql volatile security invoker set search_path='' as $valid$
begin
 -- All wrappers use the same lock order as pause.
 perform 1 from hag_private.gmail_scheduler_state where singleton and enabled for update;
 if not found then return false;end if;
 return exists(select 1 from hag_private.gmail_external_admission a join hag_private.gmail_connection c on c.singleton and c.generation=a.generation and c.enabled where a.singleton and a.nonce=p_nonce and a.expires_at>clock_timestamp());
end $valid$;
create function hag_private.gmail_external_claim(p_nonce uuid)
returns jsonb language plpgsql security definer set search_path='' as $claim$
declare j jsonb;
begin
 if not hag_private.gmail_external_valid(p_nonce) or exists(select 1 from hag_private.gmail_external_admission where claimed) then return null;end if;
 update hag_private.gmail_external_admission set claimed=true where singleton;
 j:=hag_private.gmail_claim();
 update hag_private.gmail_external_admission set job_id=(j->>'id')::uuid where singleton;
 return j;
end $claim$;
create function hag_private.gmail_external_reserve(p_nonce uuid,p_job uuid,p_lease uuid,p_key text,p_version text)
returns jsonb language plpgsql security definer set search_path='' as $reserve$
declare r jsonb;
begin
 if not hag_private.gmail_external_valid(p_nonce) or not exists(select 1 from hag_private.gmail_external_admission where job_id=p_job and ticket is null) then return null;end if;
 r:=hag_private.gmail_reserve(p_job,p_lease,p_key,p_version);
 update hag_private.gmail_external_admission set ticket=(r->>'ticket')::uuid where singleton;
 return r;
end $reserve$;
create function hag_private.gmail_external_allowed(p_nonce uuid,p_ticket uuid,p_generation bigint,p_destination text,p_purpose text,p_token text)
returns boolean language plpgsql security definer set search_path='' as $allowed$
begin
 if not hag_private.gmail_external_valid(p_nonce) or not exists(select 1 from hag_private.gmail_external_admission where ticket=p_ticket and generation=p_generation) then return false;end if;
 return hag_private.gmail_dispatch_allowed(p_ticket,p_generation,p_destination,p_purpose,p_token);
end $allowed$;
-- Existing finish only reconciles an already reserved ticket; it cannot send.
revoke execute on function hag_private.gmail_worker_consume(uuid,bigint),hag_private.gmail_claim(),hag_private.gmail_reserve(uuid,uuid,text,text),hag_private.gmail_dispatch_allowed(uuid,bigint,text,text,text) from hag_gmail_dispatch;
revoke all on function hag_private.gmail_external_admit(uuid,bigint),hag_private.gmail_external_valid(uuid),hag_private.gmail_external_claim(uuid),hag_private.gmail_external_reserve(uuid,uuid,uuid,text,text),hag_private.gmail_external_allowed(uuid,uuid,bigint,text,text,text) from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_gmail_control,hag_subscription_runtime,hag_gmail_scheduler_job;
grant execute on function hag_private.gmail_external_admit(uuid,bigint),hag_private.gmail_external_claim(uuid),hag_private.gmail_external_reserve(uuid,uuid,uuid,text,text),hag_private.gmail_external_allowed(uuid,uuid,bigint,text,text,text) to hag_gmail_dispatch;
do $post$
begin
 if (select count(*) from hag_private.gmail_external_admission where singleton and nonce is null and not claimed and job_id is null and ticket is null)<>1
 or not exists(select 1 from pg_class where oid='hag_private.gmail_external_admission'::regclass and relrowsecurity and relforcerowsecurity)
 or exists(select 1 from pg_roles r cross join pg_proc p where p.pronamespace='hag_private'::regnamespace and (left(r.rolname,4)='hag_' or r.rolname in ('anon','authenticated','service_role')) and
 ((p.proname like 'gmail_external_%' and (r.rolname<>'hag_gmail_dispatch' or p.proname='gmail_external_valid')) or p.proname in ('gmail_worker_consume','gmail_claim','gmail_reserve','gmail_dispatch_allowed')) and has_function_privilege(r.oid,p.oid,'execute'))
 or (select count(*) from pg_proc p where p.pronamespace='hag_private'::regnamespace and p.proname in ('gmail_external_admit','gmail_external_claim','gmail_external_reserve','gmail_external_allowed') and p.prosecdef and p.proowner=current_user::regrole and p.proconfig=array['search_path=""'] and has_function_privilege('hag_gmail_dispatch',p.oid,'execute'))<>4
 or exists(select 1 from pg_roles r where (left(r.rolname,4)='hag_' or r.rolname in ('anon','authenticated','service_role')) and has_table_privilege(r.oid,'hag_private.gmail_external_admission','select,insert,update,delete,truncate,references,trigger'))
 or not has_function_privilege('hag_gmail_dispatch','hag_private.gmail_finish(uuid,text)','execute')
 or exists(select 1 from hag_private.gmail_scheduler_state where enabled)
 or exists(select 1 from hag_private.gmail_connection where enabled)
 then raise exception 'External admission release permission boundary failed';end if;
end $post$;
commit;

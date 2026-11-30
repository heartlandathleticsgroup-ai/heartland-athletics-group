-- Rollback-only fixture after additive candidate on disposable full schema.
begin;
do $qa$
declare a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); epoch bigint:=floor(extract(epoch from clock_timestamp()))::bigint; g bigint; j jsonb; r jsonb;
begin
 if has_function_privilege('hag_gmail_dispatch','hag_private.gmail_claim()','execute')
 or has_function_privilege('hag_gmail_dispatch','hag_private.gmail_reserve(uuid,uuid,text,text)','execute')
 or has_function_privilege('hag_gmail_dispatch','hag_private.gmail_dispatch_allowed(uuid,bigint,text,text,text)','execute')
 or has_function_privilege('hag_gmail_dispatch','hag_private.gmail_worker_consume(uuid,bigint)','execute')
 or has_function_privilege('hag_gmail_dispatch','hag_private.gmail_external_valid(uuid)','execute')
 or has_table_privilege('hag_gmail_dispatch','hag_private.gmail_external_admission','select,insert,update,delete')
 or exists(select 1 from pg_roles r cross join pg_proc p where r.rolname in ('anon','authenticated','service_role','hag_gmail_control','hag_subscription_runtime','hag_gmail_scheduler_job') and p.pronamespace='hag_private'::regnamespace and p.proname like 'gmail_external_%' and has_function_privilege(r.oid,p.oid,'execute')) then raise exception 'Unexpected admission permissions';end if;
 if hag_private.gmail_external_admit(a,epoch) then raise exception 'Disabled admission';end if;
 g:=(hag_private.gmail_status()->>'generation')::bigint;
 if not hag_private.gmail_store(g,'fixture-encrypted','fixture') then raise exception 'Fixture store';end if;
 g:=(hag_private.gmail_status()->>'generation')::bigint;
 execute 'set local role hag_gmail_release_operator';
 if not hag_private.gmail_record_sender_review(g,'no-reply@heartlandathleticsgroup.com','fixture-review',true,true,true,true,true,true,true) or not hag_private.gmail_enable_reviewed(g) then raise exception 'Fixture enable';end if;
 execute 'reset role';
 update hag_private.gmail_scheduler_state set enabled=true;
 if hag_private.gmail_external_admit(a,epoch) then raise exception 'Empty admission';end if;
 if not hag_private.sport_email_signup(gen_random_uuid(),'Admission Fixture',true,'admission-fixture@example.com',array['basketball'],array['general'],true,'hag-sports-v1',repeat('a',64),'fixture') then raise exception 'Fixture signup';end if;
 update hag_private.subscription_email_limits set daily=1,monthly=1 where singleton;
 insert into hag_private.subscription_email_quota values('day',(clock_timestamp() at time zone 'UTC')::date,1);
 if hag_private.gmail_external_admit(a,epoch) then raise exception 'Daily cap bypass';end if;
 delete from hag_private.subscription_email_quota;
 insert into hag_private.subscription_email_quota values('month',date_trunc('month',clock_timestamp() at time zone 'UTC')::date,1);
 if hag_private.gmail_external_admit(a,epoch) then raise exception 'Monthly cap bypass';end if;
 delete from hag_private.subscription_email_quota;
 if hag_private.gmail_external_admit(a,epoch-120) then raise exception 'Stale admission';end if;
 execute 'set local role hag_gmail_dispatch';
 if not hag_private.gmail_external_admit(a,epoch) then raise exception 'Expected admission';end if;
 if hag_private.gmail_external_admit(b,epoch) then raise exception 'Overlap bypass';end if;
 if hag_private.gmail_external_claim(b) is not null then raise exception 'Wrong nonce claim';end if;
 j:=hag_private.gmail_external_claim(a);
 if j is null then raise exception 'Claim missing';end if;
 if hag_private.gmail_external_claim(a) is not null then raise exception 'Repeated claim';end if;
 if hag_private.gmail_external_reserve(b,(j->>'id')::uuid,(j->>'lease')::uuid,repeat('a',64),'fixture') is not null then raise exception 'Wrong nonce reserve';end if;
 r:=hag_private.gmail_external_reserve(a,(j->>'id')::uuid,(j->>'lease')::uuid,repeat('a',64),'fixture');
 if r is null then raise exception 'Reservation missing';end if;
 if hag_private.gmail_external_allowed(b,(r->>'ticket')::uuid,g,r->'message'->>'destination',r->'message'->>'purpose',r->'message'->>'token') then raise exception 'Wrong nonce final fence';end if;
 execute 'reset role';
 if not hag_private.gmail_scheduler_pause() then raise exception 'Pause failed';end if;
 execute 'set local role hag_gmail_dispatch';
 if hag_private.gmail_external_allowed(a,(r->>'ticket')::uuid,g,r->'message'->>'destination',r->'message'->>'purpose',r->'message'->>'token') then raise exception 'Paused final fence';end if;
 execute 'reset role';
 if exists(select 1 from hag_private.gmail_connection where enabled or credential is distinct from 'fixture-encrypted' or generation<>g+1) then raise exception 'Credential or generation changed unexpectedly';end if;
 if not exists(select 1 from hag_private.gmail_dispatch_receipt where ticket=(r->>'ticket')::uuid and outcome='ambiguous-hold-no-resend' and started_at is null) then raise exception 'Reserved hold not preserved';end if;
end $qa$;
rollback;
select 'PASS: external admission ACL, disabled/empty/quota/expiry/overlap denial, one claim and ticket, nonce-bound pause before provider' as result;

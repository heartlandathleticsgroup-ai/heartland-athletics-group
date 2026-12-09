begin;
-- Real disposable database role checks: runtime roles cannot access raw tables/core.
do $$begin
 if has_table_privilege('hag_inquiry_ingress','hag_private.gmail_connection','select') or has_table_privilege('hag_inquiry_worker','hag_private.hag_inquiries','select') or has_table_privilege('hag_inquiry_broker','hag_private.gmail_connection','select') then raise exception 'direct table grant';end if;
 if has_function_privilege('hag_inquiry_worker','hag_private.inquiry_runtime_broker(uuid,bigint)','execute') or has_function_privilege('hag_inquiry_ingress','hag_private.inquiry_runtime_claim()','execute') or has_function_privilege('hag_inquiry_broker','hag_private.inquiry_runtime_admit(uuid,text,text,text,text,text,text)','execute') or has_function_privilege('hag_inquiry_worker','hag_private.native_inquiry_issue_wake()','execute') then raise exception 'cross capability';end if;
 if has_function_privilege('anon','public.hag_native_inquiry_lookup(uuid)','execute') or not has_function_privilege('authenticated','public.hag_native_inquiry_lookup(uuid)','execute') then raise exception 'admin lookup acl';end if;
 if exists(select 1 from pg_roles where rolname like 'hag_inquiry_%' and (rolcanlogin or rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolinherit)) then raise exception 'unlocked role';end if;
 update hag_private.native_inquiry_gate set enabled=true,pilot_request='44444444-4444-4444-8444-444444444444',pilot_expires_at=clock_timestamp()+interval '10 minutes';
 update hag_private.native_inquiry_dispatch_gate set enabled=true;
end$$;
set session authorization hag_inquiry_ingress_login;
set role hag_inquiry_ingress;
do $$begin
 if hag_private.inquiry_runtime_admit('55555555-5555-4555-8555-555555555555','Fixture','jhawkins@heartlandathleticsgroup.com',null,'General question','Fixture message',repeat('b',64)) then raise exception 'unapproved pilot request';end if;
 if hag_private.inquiry_runtime_admit('44444444-4444-4444-8444-444444444444','Fixture','fixture@example.invalid',null,'General question','Fixture message',repeat('c',64)) then raise exception 'unapproved pilot email';end if;
 if not hag_private.inquiry_runtime_admit('44444444-4444-4444-8444-444444444444','Fixture','jhawkins@heartlandathleticsgroup.com',null,'General question','Fixture message',repeat('a',64)) then raise exception 'ingress capability denied';end if;
 if hag_private.inquiry_runtime_admit('44444444-4444-4444-8444-444444444444','Fixture','jhawkins@heartlandathleticsgroup.com',null,'General question','Fixture message',repeat('a',64)) then raise exception 'challenge replay';end if;
end$$;
reset role;
reset session authorization;
set session authorization hag_inquiry_worker_login;
set role hag_inquiry_worker;
do $$begin if hag_private.inquiry_runtime_claim() is not null then raise exception 'unauthorized wake';end if;end$$;
reset role;
reset session authorization;
do $$begin if not hag_private.native_inquiry_issue_wake() then raise exception 'wake issue failed';end if;end$$;
set session authorization hag_inquiry_worker_login;
set role hag_inquiry_worker;
do $$declare j jsonb;begin
 j:=hag_private.inquiry_runtime_claim();
 if j is null then raise exception 'valid wake denied';end if;
 if hag_private.inquiry_runtime_claim() is not null then raise exception 'wake replay';end if;
end$$;
reset role;
reset session authorization;
rollback;

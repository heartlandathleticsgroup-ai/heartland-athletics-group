-- Run only against a fresh disposable database initialized with preflight_setup.
\set preflight_setup 1
-- setup is supplied in a separate psql invocation, before these assertions.
set session authorization authenticator;set role authenticated;set fixture.uid='00000000-0000-4000-8000-000000000011';set fixture.sid='00000000-0000-4000-8000-000000000012';
do $$declare j jsonb;begin
 if public.hag_sms_native_machine('ack','ack-take',gen_random_uuid(),extract(epoch from clock_timestamp())::bigint,'[]') is not null then raise exception 'Old worker admitted';end if;
 j:=public.hag_sms_native_machine('ack','ack-pilot-take',gen_random_uuid(),extract(epoch from clock_timestamp())::bigint,'[]');
 if j->>'ticket' is null then raise exception 'Pilot take failed';end if;
 perform set_config('fixture.ticket',j->>'ticket',false);
end$$;
reset role;reset session authorization;
begin;
update hag_private.hag_suppressions set active=true where reason='stop';
set session authorization authenticator;set role authenticated;set fixture.uid='00000000-0000-4000-8000-000000000011';set fixture.sid='00000000-0000-4000-8000-000000000012';
do $$begin
 if public.hag_sms_native_machine('ack','ack-preflight',gen_random_uuid(),extract(epoch from clock_timestamp())::bigint,jsonb_build_array(current_setting('fixture.ticket'))::text) is not null then raise exception 'STOP between take and preflight admitted';end if;
end$$;
reset role;reset session authorization;
rollback;
begin;
update hag_private.sms_bounded_pilot set delivery_expires_at=clock_timestamp()+interval '1 second';
set session authorization authenticator;set role authenticated;set fixture.uid='00000000-0000-4000-8000-000000000011';set fixture.sid='00000000-0000-4000-8000-000000000012';
do $$begin
 if public.hag_sms_native_machine('ack','ack-preflight',gen_random_uuid(),extract(epoch from clock_timestamp())::bigint,jsonb_build_array(current_setting('fixture.ticket'))::text) is not null then raise exception 'Insufficient expiry margin admitted';end if;
end$$;
reset role;reset session authorization;
rollback;
set session authorization authenticator;set role authenticated;set fixture.uid='00000000-0000-4000-8000-000000000011';set fixture.sid='00000000-0000-4000-8000-000000000012';
do $$declare j jsonb;begin
 if public.hag_sms_native_machine('ack','ack-preflight',gen_random_uuid(),extract(epoch from clock_timestamp())::bigint,jsonb_build_array(gen_random_uuid()::text)::text) is not null then raise exception 'Wrong ticket admitted';end if;
 j:=public.hag_sms_native_machine('ack','ack-preflight',gen_random_uuid(),extract(epoch from clock_timestamp())::bigint,jsonb_build_array(current_setting('fixture.ticket'))::text);
 if j->>'ticket' is distinct from current_setting('fixture.ticket') or j->>'destination' is distinct from '+12175550123' or (j->>'remainingMs')::int not between 5000 and 30000 or j->>'digest' is null then raise exception 'Preflight lease missing';end if;
 if public.hag_sms_native_machine('ack','ack-preflight',gen_random_uuid(),extract(epoch from clock_timestamp())::bigint,jsonb_build_array(current_setting('fixture.ticket'))::text) is not null then raise exception 'Preflight replay admitted';end if;
end$$;
reset role;reset session authorization;
update hag_private.sms_bounded_pilot set delivery_expires_at=clock_timestamp()+interval '1 second';
select pg_sleep(1.1);
update hag_private.sms_release_gate set enabled=false;
update hag_private.sms_practical_gate set enabled=false;
update hag_private.sms_cycle_gate set enabled=false;
set session authorization authenticator;set role authenticated;set fixture.uid='00000000-0000-4000-8000-000000000011';set fixture.sid='00000000-0000-4000-8000-000000000012';
do $$begin
 if public.hag_sms_native_machine('ack','ack-finish',gen_random_uuid(),extract(epoch from clock_timestamp())::bigint,jsonb_build_array(current_setting('fixture.ticket'),'accepted','SM'||repeat('b',32),null)::text) is distinct from 'true'::jsonb then raise exception 'Settlement blocked after lease expiry';end if;
end$$;
reset role;reset session authorization;
do $$begin
 if (select count(*) from hag_private.sms_practical_attempts where outcome='accepted')<>1 or (select count(*) from hag_private.sms_cycle_budget_reservations)<>1 then raise exception 'Settlement ledger mismatch';end if;
 if has_function_privilege('authenticated','hag_private.sms_bounded_preflight(uuid)','EXECUTE') then raise exception 'Unexpected direct preflight privilege';end if;
end$$;
\echo PASS: old worker denied, exact one-use preflight, STOP after claim, insufficient margin, replay rejection, late settlement

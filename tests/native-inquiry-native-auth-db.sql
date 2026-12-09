begin;
do $$begin
 if exists(select 1 from hag_private.native_inquiry_machine_lanes) or has_function_privilege('anon','public.hag_native_inquiry_machine(text,text,uuid,bigint,jsonb)','execute') or has_function_privilege('service_role','public.hag_native_inquiry_machine(text,text,uuid,bigint,jsonb)','execute') or has_table_privilege('authenticated','hag_private.native_inquiry_machine_lanes','select') or has_function_privilege('authenticated','hag_private.native_inquiry_broker(uuid,bigint)','execute') then raise exception 'dormant ACL';end if;
end$$;
insert into hag_private.native_inquiry_machine_lanes values ('ingress','11111111-1111-4111-8111-111111111111',false),('worker','22222222-2222-4222-8222-222222222222',true),('broker','33333333-3333-4333-8333-333333333333',true);
update hag_private.native_inquiry_gate set enabled=true,public_enabled=true;
set session authorization authenticator;
set role authenticated;
set local request.jwt.claims='{"sub":"11111111-1111-4111-8111-111111111111","session_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"}';
do $$declare a jsonb:=jsonb_build_array('44444444-4444-4444-8444-444444444444','Fixture','fixture@example.invalid',null,'General question','Example',repeat('a',64));begin
 if public.hag_native_inquiry_machine('ingress','admit',gen_random_uuid(),extract(epoch from now())::bigint,a) is not null then raise exception 'disabled lane';end if;
 if public.hag_native_inquiry_machine('worker','claim',gen_random_uuid(),extract(epoch from now())::bigint,'[]') is not null then raise exception 'cross lane';end if;
end$$;
reset role;reset session authorization;
update hag_private.native_inquiry_machine_lanes set enabled=true where lane='ingress';
set session authorization authenticator;set role authenticated;
do $$declare a jsonb:=jsonb_build_array('44444444-4444-4444-8444-444444444444','Fixture','fixture@example.invalid',null,'General question','Example',repeat('a',64));n uuid:=gen_random_uuid();t bigint:=extract(epoch from now())::bigint;begin
 if public.hag_native_inquiry_machine('ingress','admit',n,t-120,a) is not null then raise exception 'stale request';end if;
 if public.hag_native_inquiry_machine('ingress','admit',n,t,a) is distinct from 'true'::jsonb then raise exception 'valid intake';end if;
 if public.hag_native_inquiry_machine('ingress','admit',n,t,a) is not null then raise exception 'nonce replay';end if;
end$$;
reset role;reset session authorization;
insert into hag_private.hag_staff values ('11111111-1111-4111-8111-111111111111');
set session authorization authenticator;set role authenticated;
do $$begin if public.hag_native_inquiry_machine('ingress','admit',gen_random_uuid(),extract(epoch from now())::bigint,jsonb_build_array('55555555-5555-4555-8555-555555555555','Fixture','fixture@example.invalid',null,'General question','Example',repeat('b',64))) is not null then raise exception 'staff allowed';end if;end$$;
reset role;reset session authorization;
delete from hag_private.hag_staff;
update hag_private.native_inquiry_dispatch_gate set enabled=true;
set session authorization authenticator;set role authenticated;
set local request.jwt.claims='{"sub":"22222222-2222-4222-8222-222222222222","session_id":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"}';
do $$begin if public.hag_native_inquiry_machine('worker','claim',gen_random_uuid(),extract(epoch from now())::bigint,'[]') is not null then raise exception 'wake absent';end if;end$$;
reset role;reset session authorization;
do $$begin if not hag_private.native_inquiry_issue_wake() then raise exception 'wake issue';end if;end$$;
set session authorization authenticator;set role authenticated;
do $$declare j jsonb;begin
 j:=public.hag_native_inquiry_machine('worker','claim',gen_random_uuid(),extract(epoch from now())::bigint,'[]');
 if j is null or j->>'ticket' is null then raise exception 'claim denied';end if;
 if public.hag_native_inquiry_machine('worker','claim',gen_random_uuid(),extract(epoch from now())::bigint,'[]') is not null then raise exception 'wake reused';end if;
 if public.hag_native_inquiry_machine('worker','broker',gen_random_uuid(),extract(epoch from now())::bigint,jsonb_build_array(j->>'ticket',1)) is not null then raise exception 'worker broker bypass';end if;
 perform set_config('test.inquiry_ticket',j->>'ticket',true);
end$$;
set local request.jwt.claims='{"sub":"33333333-3333-4333-8333-333333333333","session_id":"cccccccc-cccc-4ccc-8ccc-cccccccccccc"}';
do $$declare j jsonb;begin
 j:=public.hag_native_inquiry_machine('broker','broker',gen_random_uuid(),extract(epoch from now())::bigint,jsonb_build_array(current_setting('test.inquiry_ticket'),1));
 if j is null or j->>'credential'<>'synthetic-encrypted-value' then raise exception 'broker fixture';end if;
 if public.hag_native_inquiry_machine('broker','broker',gen_random_uuid(),extract(epoch from now())::bigint,jsonb_build_array(current_setting('test.inquiry_ticket'),1)) is not null then raise exception 'broker replay';end if;
end$$;
set local request.jwt.claims='{"sub":"22222222-2222-4222-8222-222222222222","session_id":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"}';
do $$begin
 if public.hag_native_inquiry_machine('worker','authorize',gen_random_uuid(),extract(epoch from now())::bigint,jsonb_build_array(current_setting('test.inquiry_ticket'),1)) is distinct from 'true'::jsonb then raise exception 'authorize';end if;
 if public.hag_native_inquiry_machine('worker','finish',gen_random_uuid(),extract(epoch from now())::bigint,jsonb_build_array(current_setting('test.inquiry_ticket'),'fixture_id')) is distinct from 'true'::jsonb then raise exception 'finish';end if;
end$$;
reset role;reset session authorization;
delete from auth.sessions where user_id='11111111-1111-4111-8111-111111111111';
set session authorization authenticator;set role authenticated;
set local request.jwt.claims='{"sub":"11111111-1111-4111-8111-111111111111","session_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"}';
do $$begin if public.hag_native_inquiry_machine('ingress','admit',gen_random_uuid(),extract(epoch from now())::bigint,jsonb_build_array('55555555-5555-4555-8555-555555555555','Fixture','fixture@example.invalid',null,'General question','Example',repeat('b',64))) is not null then raise exception 'revoked session';end if;end$$;
reset role;reset session authorization;
do $$begin if (select count(*) from hag_private.native_inquiry_notification where state='accepted')<>1 then raise exception 'final state';end if;end$$;
rollback;

begin;
do $$declare r bigint;begin
 if hag_private.native_inquiry_scheduler_tick() is not null then raise exception 'dormant scheduler';end if;
 update hag_private.native_inquiry_scheduler_gate set enabled=true;
 if hag_private.native_inquiry_scheduler_tick() is not null then raise exception 'dispatch disabled';end if;
 update hag_private.native_inquiry_dispatch_gate set enabled=true;
 update hag_private.native_inquiry_gate set enabled=true,public_enabled=false,pilot_request=gen_random_uuid(),pilot_expires_at=clock_timestamp()+interval '15 minutes';
 if hag_private.native_inquiry_scheduler_tick() is not null then raise exception 'private scheduler bypass';end if;
 update hag_private.native_inquiry_gate set enabled=true,public_enabled=true,pilot_request=null,pilot_expires_at=null;
 if hag_private.native_inquiry_scheduler_tick() is not null then raise exception 'empty queue';end if;
 if not hag_private.native_inquiry_admit('66666666-6666-4666-8666-666666666666','Example','test@example.invalid',null,'General question','Example',repeat('d',64)) then raise exception 'fixture stage';end if;
 r:=hag_private.native_inquiry_scheduler_tick();
 if r is null or (select count(*) from net.test_requests where url='https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-inquiry-worker' and body='{}'::jsonb and headers='{"Content-Type":"application/json"}'::jsonb)<>1 then raise exception 'wake not queued';end if;
 if hag_private.native_inquiry_scheduler_tick() is not null then raise exception 'wake replay';end if;
 if has_function_privilege('authenticated','hag_private.native_inquiry_scheduler_tick()','execute') or has_function_privilege('hag_inquiry_worker','hag_private.native_inquiry_scheduler_tick()','execute') then raise exception 'scheduler acl';end if;
 update hag_private.native_inquiry_scheduler_gate set enabled=false;
 if hag_private.native_inquiry_scheduler_tick() is not null then raise exception 'rollback scheduler';end if;
end$$;
rollback;

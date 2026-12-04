-- Verify actual SQL with simulated auth proof; production authentication unchanged.
do $$begin
 if has_function_privilege('anon','public.hag_admin_subscriber_profiles(text,text,text,text,integer,uuid)','EXECUTE') or has_function_privilege('anon','hag_private.admin_subscriber_profiles(text,text,text,text,integer,uuid)','EXECUTE') then raise exception 'Anonymous execute exposed';end if;
end$$;
set role authenticated;
do $$begin
 begin perform public.hag_admin_subscriber_profiles('contacts');raise exception 'Unauthenticated accepted';exception when insufficient_privilege then null;end;
end$$;
select set_config('fixture.actor','00000000-0000-4000-8000-000000000099',false);
do $$begin
 begin perform public.hag_admin_subscriber_profiles('contacts');raise exception 'Missing proof accepted';exception when insufficient_privilege then null;end;
end$$;
select set_config('fixture.proof','yes',false);
do $$begin
 begin perform public.hag_admin_subscriber_profiles('contacts');raise exception 'Disabled admission accepted';exception when insufficient_privilege then null;end;
end$$;
select set_config('fixture.admitted','yes',false);
do $$
declare r jsonb; c jsonb;
begin
 r:=public.hag_admin_subscriber_profiles('contacts');
 if jsonb_array_length(r->'rows')<>3 or (r->'counts'->>'activeSubscriberContacts')::int<>1 or (r->'counts'->>'activeEmailMethods')::int<>1 or (r->'counts'->>'activeSmsMethods')::int<>0 then raise exception 'Incorrect profile counts';end if;
 r:=public.hag_admin_subscriber_profiles('subscribers','Same Name','email','active');
 if jsonb_array_length(r->'rows')<>1 or jsonb_array_length(r->'rows'->0->'methods')<>2 then raise exception 'Wrong filter or lost method';end if;
 r:=public.hag_admin_subscriber_profiles('subscribers','','sms','suppressed');
 if jsonb_array_length(r->'rows')<>1 then raise exception 'SMS provider block lost';end if;
 r:=public.hag_admin_subscriber_profiles('contacts','basketball');
 if jsonb_array_length(r->'rows')<>2 then raise exception 'Sport search or same-name identity lost';end if;
 r:=public.hag_admin_subscriber_profiles('history','','',null,0,'00000000-0000-4000-8000-000000000001');
 raise exception 'Bad history filter accepted';
exception when invalid_parameter_value then null;
end$$;
do $$declare r jsonb;begin
 r:=public.hag_admin_subscriber_profiles('history','',null,null,0,'00000000-0000-4000-8000-000000000001');
 if jsonb_array_length(r->'rows')<>3 then raise exception 'Consent rows lost';end if;
 r:=public.hag_admin_subscriber_profiles('consent');
 if jsonb_array_length(r->'rows')<>1 then raise exception 'Consent contacts incorrect';end if;
end$$;
reset role;
do $$begin if (select count(*) from hag_private.hag_consent_events)<>2 or (select count(*) from hag_private.sport_consent_events)<>1 then raise exception 'Ledger changed';end if;end$$;
select 'PASS: actual PostgreSQL contact grouping, filtering, suppressions, access gates and untouched consent ledgers' as result;

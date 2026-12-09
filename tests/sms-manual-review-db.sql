-- All calls synthetic. Grant only inside disposable database.
do $$begin if has_function_privilege('authenticated','public.hag_sms_invalid_join_review(text,text,timestamptz,bigint,boolean)','execute') then raise exception 'premature grant';end if;end$$;
grant execute on function public.hag_sms_invalid_join_review(text,text,timestamptz,bigint,boolean),hag_private.sms_invalid_join_review(text,text,timestamptz,bigint,boolean) to authenticated;
do $$begin if has_function_privilege('anon','public.hag_sms_invalid_join_review(text,text,timestamptz,bigint,boolean)','execute') or has_function_privilege('service_role','public.hag_sms_invalid_join_review(text,text,timestamptz,bigint,boolean)','execute') or has_table_privilege('authenticated','hag_private.sms_invalid_join_review_audit','SELECT,INSERT,UPDATE,DELETE') then raise exception 'unsafe grant';end if;end$$;
set session authorization authenticator;set role authenticated;set fixture.uid='00000000-0000-4000-8000-000000000001';set fixture.fresh='no';
do $$begin begin perform public.hag_sms_invalid_join_review('inspect');raise exception 'stale proof allowed';exception when insufficient_privilege then null;end;end$$;
set fixture.fresh='yes';set fixture.uid='00000000-0000-4000-8000-000000000099';
do $$begin begin perform public.hag_sms_invalid_join_review('inspect');raise exception 'nonadmin allowed';exception when insufficient_privilege then null;end;end$$;
set fixture.uid='00000000-0000-4000-8000-000000000001';
do $$begin
 if (public.hag_sms_invalid_join_review('inspect')->>'last4') is distinct from '0123' then raise exception 'inspect';end if;
 begin perform public.hag_sms_invalid_join_review('resolve','SM11111111111111111111111111111111','2026-01-01T12:00:00Z',3,false);raise exception 'unconfirmed change';exception when invalid_parameter_value then null;end;
 if public.hag_sms_invalid_join_review('resolve','SM11111111111111111111111111111111','2026-01-01T12:00:00Z',4,true)->>'ok'<>'false' then raise exception 'stale revision';end if;
end$$;
reset role;reset session authorization;
do $$begin if (select count(*) from hag_private.hag_suppressions where active)<>2 or exists(select 1 from hag_private.sms_invalid_join_review_audit) then raise exception 'inspect changed state';end if;end$$;
begin;update hag_private.sms_budget_limits set daily_segments=1;set local session authorization authenticator;set local role authenticated;set local fixture.uid='00000000-0000-4000-8000-000000000001';set local fixture.fresh='yes';
do $$begin if public.hag_sms_invalid_join_review('inspect')->>'ok'<>'false' then raise exception 'nonzero budget permitted';end if;end$$;rollback;
begin;update hag_private.sms_review_queue set reply_text='Do not text me';set local session authorization authenticator;set local role authenticated;set local fixture.uid='00000000-0000-4000-8000-000000000001';set local fixture.fresh='yes';
do $$begin if public.hag_sms_invalid_join_review('inspect')->>'ok'<>'false' then raise exception 'optout review permitted';end if;end$$;rollback;
begin;insert into hag_private.hag_suppressions values('00000000-0000-4000-8000-000000000005','00000000-0000-4000-8000-000000000002','complaint',true,now());set local session authorization authenticator;set local role authenticated;set local fixture.uid='00000000-0000-4000-8000-000000000001';set local fixture.fresh='yes';
do $$begin if public.hag_sms_invalid_join_review('inspect')->>'ok'<>'false' then raise exception 'complaint permitted';end if;end$$;rollback;
set session authorization authenticator;set role authenticated;set fixture.uid='00000000-0000-4000-8000-000000000001';set fixture.fresh='yes';
do $$begin
 if public.hag_sms_invalid_join_review('resolve','SM11111111111111111111111111111111','2026-01-01T12:00:00Z',3,true)->>'ok'<>'true' then raise exception 'explicit review failed';end if;
 if public.hag_sms_invalid_join_review('resolve','SM11111111111111111111111111111111','2026-01-01T12:00:00Z',3,true)->>'ok'<>'false' then raise exception 'replay';end if;
end$$;
reset role;reset session authorization;
do $$begin
 if (select count(*) from hag_private.sms_invalid_join_review_audit)<>1 or exists(select 1 from hag_private.hag_suppressions where reason='manual' and active) or not exists(select 1 from hag_private.hag_suppressions where reason='stop' and active) or exists(select 1 from hag_private.hag_subscriptions where status<>'withdrawn') or not exists(select 1 from hag_private.sport_preferences where status='withdrawn' and revision=3) or not exists(select 1 from hag_private.sms_provider_blocks where provider_unblocked_at='2026-01-01T12:02:00Z') or not exists(select 1 from hag_private.sms_confirmation_outbox where state='cancelled') or exists(select 1 from hag_private.sms_cycle_ack) or exists(select 1 from hag_private.sms_review_queue where resolved_at is null) or exists(select 1 from hag_private.sms_release_gate where enabled) or exists(select 1 from hag_private.sms_budget_limits where daily_segments<>0 or monthly_segments<>0) then raise exception 'resolution violated protected state';end if;
end$$;
\echo PASS: explicit administrator review only; STOP/consent/provider/history/gates retained, no send

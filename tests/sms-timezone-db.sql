begin;
do $qa$
declare m uuid; j jsonb; raw text; d text:='+12025550123';
begin
 if has_function_privilege('anon','public.hag_sms_admin_timezone(text,text,text,boolean)','execute') or has_function_privilege('hag_sms_dispatch','hag_private.sms_admin_timezone(text,text,text,boolean)','execute') or has_table_privilege('authenticated','hag_private.sms_jurisdiction_policy','insert') then raise exception 'timezone permission leak';end if;
 raw:=hag_private.sport_sms_signup(gen_random_uuid(),'Fixture timezone',true,d,array['basketball'],array['general'],true,'hag-sports-v1');
 if raw is null then raise exception 'fixture signup';end if;
 if not hag_private.sport_sms_confirm(raw) then raise exception 'fixture confirm';end if;
 select id into m from hag_private.hag_contact_methods where destination=d;
 begin perform public.hag_sms_admin_timezone(d,'America/Chicago','IL',true);raise exception 'unauthorized timezone';exception when raise_exception then if sqlerrm<>'Access unavailable' then raise;end if;end;
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
 perform set_config('request.jwt.claims','{"session_id":"00000000-0000-4000-8000-000000000002","aal":"aal2"}',true);
 perform set_config('hag.fixture.gate','authorized',true);
 insert into auth.mfa_amr_claims(session_id,created_at,updated_at,authentication_method) values('00000000-0000-4000-8000-000000000002',now(),now(),'totp');
 execute 'set local role authenticated';
 j:=public.hag_sms_admin_timezone(d,'America/Chicago','IL',false);if j->>'ok'<>'false' then raise exception 'unconfirmed timezone';end if;
 j:=public.hag_sms_admin_timezone(d,'America/Chicago','IL',true);
 if j->>'ok'<>'true' or j->>'policyReviewed'<>'false' or j->>'sendAuthorized'<>'false' then raise exception 'timezone attestation response';end if;
 execute 'reset role';
 update hag_private.sms_recipient_timezone set verified_at='2026-03-01T00:00Z' where method_id=m;
 if hag_private.sms_quiet_allowed(m,'2026-03-09T15:00Z') then raise exception 'unreviewed jurisdiction allowed';end if;
 -- Synthetic narrower policy only; not a statement of Illinois law.
 insert into hag_private.sms_jurisdiction_policy values('IL','09:00','18:00',array[1,2,3,4,5],'2026-04-01T00:00Z');
 if hag_private.sms_quiet_allowed(m,'2026-03-09T13:59Z') or not hag_private.sms_quiet_allowed(m,'2026-03-09T14:00Z') or not hag_private.sms_quiet_allowed(m,'2026-03-09T22:59Z') or hag_private.sms_quiet_allowed(m,'2026-03-09T23:00Z') or hag_private.sms_quiet_allowed(m,'2026-03-08T15:00Z') then raise exception 'narrower jurisdiction hours or weekdays';end if;
 update hag_private.sms_jurisdiction_policy set review_expires_at='2026-03-09T00:00Z';
 if hag_private.sms_quiet_allowed(m,'2026-03-09T15:00Z') then raise exception 'expired jurisdiction review';end if;
 if exists(select 1 from hag_private.sms_release_gate where enabled) or exists(select 1 from hag_private.sms_budget_reservations) then raise exception 'attestation activated dispatch';end if;
end $qa$;
rollback;
select 'PASS: fresh-admin recipient attestation, unknown jurisdiction denial, narrower reviewed windows, expired policy and no activation' as result;

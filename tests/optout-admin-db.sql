begin;
do $qa$
declare r jsonb; d text:='+12025550123';
begin
 if has_function_privilege('anon','public.hag_sport_admin(text,text,text,boolean,text,text)','execute') or has_function_privilege('authenticated','hag_private.manual_sms_optout(text)','execute') then raise exception 'grant leak';end if;
 begin perform public.hag_sport_admin('sms-delivery-summary');raise exception 'unauthorized summary';exception when raise_exception then if sqlerrm<>'Access unavailable' then raise;end if;end;
 begin perform public.hag_sport_admin('sms-delivery-list');raise exception 'unauthorized delivery list';exception when raise_exception then if sqlerrm<>'Access unavailable' then raise;end if;end;
 if not hag_private.sms_stage_join(gen_random_uuid(),'Fixture',true,'+12025550125',array['basketball'],array['general'],true,'hag-sports-v1',encode(extensions.digest(repeat('a',24),'sha256'),'hex')) then raise exception 'delivery stage';end if;
 if not hag_private.sms_record_inbound('SM'||repeat('2',32),'+12025550125','join',repeat('a',24)) then raise exception 'delivery join';end if;
 begin perform public.hag_sport_admin('sms-review-list');raise exception 'unauthorized list';exception when raise_exception then if sqlerrm<>'Access unavailable' then raise;end if;end;
 if not hag_private.sms_record_inbound('SM'||repeat('1',32),d,'review',null,'Please remove me') then raise exception 'review fixture';end if;
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
 perform set_config('request.jwt.claims','{"session_id":"00000000-0000-4000-8000-000000000002","aal":"aal2"}',true);
 perform set_config('hag.fixture.gate','authorized',true);
 insert into auth.mfa_amr_claims(session_id,created_at,updated_at,authentication_method) values('00000000-0000-4000-8000-000000000002',now(),now(),'totp');
 execute 'set local role authenticated';
 r:=public.hag_sport_admin('sms-delivery-summary');if r->>'enrollment_enabled'<>'false' or r->>'dispatch_enabled'<>'false' or r->>'daily_limit'<>'0' or r->>'active_sms'<>'1' or r->>'review_pending'<>'1' then raise exception 'delivery summary invalid';end if;
 r:=public.hag_sport_admin('sms-delivery-list');if jsonb_array_length(r)<>1 or r->0->>'last4'<>'0125' or r->0->>'state'<>'queued' or r->0->>'delivery_status'<>'not-reported' or (r->0) ? 'ticket' or r::text like '%+12025550125%' then raise exception 'delivery masking failed';end if;
 r:=public.hag_sport_admin('sms-review-list');if jsonb_array_length(r)<>1 or r->0->>'reply_text'<>'Please remove me' then raise exception 'review list';end if;
 r:=public.hag_sport_admin('sms-review-close','SM'||repeat('1',32));if r->>'ok'<>'true' then raise exception 'review close';end if;
 r:=public.hag_sport_admin('optout-sms','+12025550124');if r->>'ok'<>'true' then raise exception 'manual SMS optout';end if;
 execute 'reset role';
 if exists(select 1 from hag_private.sms_review_queue where resolved_at is null or reply_text<>'') or (select count(*) from hag_private.sms_provider_blocks)<>2 then raise exception 'review restored consent or retained text';end if;
end $qa$;
rollback;
select 'PASS: authenticated opt-out administration, bounded reply review, no re-enrollment, closed text removed' as result;

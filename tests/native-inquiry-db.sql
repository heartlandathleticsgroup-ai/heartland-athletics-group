begin;
do $$declare r uuid:='11111111-1111-4111-8111-111111111111'; begin
 if hag_private.native_inquiry_stage(r,'Example Person','test@example.invalid',null,'General question','Example') then raise exception 'default gate open';end if;
 if has_function_privilege('anon','hag_private.native_inquiry_stage(uuid,text,text,text,text,text)','execute') or has_function_privilege('authenticated','hag_private.native_inquiry_stage(uuid,text,text,text,text,text)','execute') or has_function_privilege('service_role','hag_private.native_inquiry_stage(uuid,text,text,text,text,text)','execute') then raise exception 'unexpected grant';end if;
 if has_table_privilege('authenticated','hag_private.native_inquiry_notification','select') or has_table_privilege('anon','hag_private.native_inquiry_gate','update') then raise exception 'unexpected table grant';end if;
 update hag_private.native_inquiry_gate set enabled=true,public_enabled=true;
 if hag_private.native_inquiry_stage(r,'Example Person','test@example.invalid',null,'unknown','Example') then raise exception 'unknown topic admitted';end if;
 if not hag_private.native_inquiry_stage(r,'Example Person','test@example.invalid',null,'Gus Macker - Quincy business sponsorship','Example') then raise exception 'valid denied';end if;
 if not hag_private.native_inquiry_stage(r,'Example Person','test@example.invalid',null,'Gus Macker - Quincy business sponsorship','Example') then raise exception 'idempotency failed';end if;
 if hag_private.native_inquiry_stage(r,'Example Person','test@example.invalid',null,'Sponsorship or community partnership','Example') then raise exception 'changed label admitted';end if;
 if hag_private.native_inquiry_stage(r,'Example Person','test@example.invalid',null,'Gus Macker - Quincy business sponsorship','Changed') then raise exception 'changed content admitted';end if;
 if (select count(*) from hag_private.hag_inquiries)<>1 or (select count(*) from hag_private.native_inquiry_notification)<>1 or not exists(select 1 from hag_private.hag_inquiries where topic_code='sponsorship-inquiry' and topic_purpose='inquiry' and contact_id is null and status='new') then raise exception 'atomic record invariant failed';end if;
 for i in 1..4 loop
 if not hag_private.native_inquiry_stage(gen_random_uuid(),'Example Person','test@example.invalid',null,'General question','Example') then raise exception 'cap denied prematurely';end if;
 end loop;
 if hag_private.native_inquiry_stage(gen_random_uuid(),'Example Person','test@example.invalid',null,'General question','Example') then raise exception 'minute cap bypass';end if;
 update hag_private.native_inquiry_gate set enabled=false;
 if hag_private.native_inquiry_stage(gen_random_uuid(),'Example Person','test@example.invalid',null,'General question','Example') then raise exception 'rollback gate bypass';end if;
end$$;
rollback;

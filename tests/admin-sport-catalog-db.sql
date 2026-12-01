begin;
do $qa$
declare u uuid:='00000000-0000-4000-8000-000000000001';v jsonb;
begin
 if has_function_privilege('anon','public.hag_admin_sport_catalog_save(text,text,boolean,text,boolean,boolean)','execute') or has_table_privilege('authenticated','hag_private.admin_sport_catalog_audit','select') then raise exception 'ACL';end if;
 execute 'set local role authenticated';
 begin perform public.hag_admin_sport_catalog_save('soccer','Soccer',true,null,null,true);raise exception 'no identity';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.uid',u::text,true);
 begin perform public.hag_admin_sport_catalog_save('soccer','Soccer',true,null,null,true);raise exception 'no proof';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.proof','yes',true);
 begin perform public.hag_admin_sport_catalog_save('soccer','Soccer',true,null,null,false);raise exception 'no confirmation';exception when invalid_parameter_value then null;end;
 v:=public.hag_admin_sport_catalog_save('basketball','Basketball',false,'Basketball',true,true);if v->>'reason'<>'subscribers-retain-sport' then raise exception 'active selection';end if;
 v:=public.hag_admin_sport_catalog_save('basketball','Basketball Club',true,'Wrong label',true,true);if v->>'reason'<>'catalog-changed' then raise exception 'stale';end if;
 v:=public.hag_admin_sport_catalog_save('basketball','Basketball Club',true,'Basketball',true,true);if v->>'ok'<>'true' then raise exception 'rename';end if;
 v:=public.hag_admin_sport_catalog_save('soccer','Soccer',true,null,null,true);if v->>'ok'<>'true' then raise exception 'create';end if;
 v:=public.hag_admin_sport_catalog_save('soccer','Soccer',false,'Soccer',true,true);if v->>'ok'<>'true' then raise exception 'deactivate';end if;
 execute 'reset role';
 insert into hag_private.email_campaign_execution_permit values(true,clock_timestamp()+interval '5 minutes');
 execute 'set local role authenticated';
 v:=public.hag_admin_sport_catalog_save('soccer','Soccer',true,'Soccer',false,true);if v->>'reason'<>'campaign-in-progress' then raise exception 'armed campaign';end if;
 execute 'reset role';
 if (select count(*) from hag_private.admin_sport_catalog_audit)<>3 or (select revision from hag_private.sport_preferences where channel='email')<>1 or (select active from hag_private.sport_catalog where code='soccer') then raise exception 'audit or consent drift';end if;
end $qa$;
rollback;
select 'PASS: fresh proof, exact old state, explicit confirmation, subscriber protection, armed campaign refusal, audit and unchanged consent';

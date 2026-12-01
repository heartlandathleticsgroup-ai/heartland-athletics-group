-- Synthetic QA only, after the workspace fixture.
\ir ../release/admin-workspace-queue-candidate.sql
begin;
do $qa$
declare u uuid:='00000000-0000-4000-8000-000000000001';other uuid:='00000000-0000-4000-8000-000000000002';i uuid:='00000000-0000-4000-8000-000000000020';task uuid:=gen_random_uuid();note_id_fixture uuid:=gen_random_uuid();v jsonb;today date:=(now() at time zone 'America/Chicago')::date;
begin
 if has_table_privilege('authenticated','hag_private.admin_tasks','select') or has_table_privilege('authenticated','hag_private.admin_inquiry_note_restrictions','select') or has_function_privilege('anon','public.hag_admin_workspace_queue(text,text,text,text,date,date,integer,uuid)','execute') or has_function_privilege('hag_campaign_email','hag_private.admin_workspace_task_write(text,uuid,bigint,text,date,text,uuid,text,boolean)','execute') then raise exception 'ACL';end if;
 execute 'set local role authenticated';
 begin perform public.hag_admin_workspace_queue('summary');raise exception 'missing proof accepted';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.uid',u::text,true);perform set_config('hag.test.proof','yes',true);
 v:=public.hag_admin_workspace_queue('inquiries','','open','unassigned',today,today);
 if jsonb_array_length(v->'rows')<>1 then raise exception 'inquiry filter';end if;
 if jsonb_array_length(public.hag_admin_workspace_queue('inquiries','','open','mine')->'rows')<>0 then raise exception 'assignment filter';end if;
 begin perform public.hag_admin_workspace_queue('inquiries','','open','all',today,null);raise exception 'invalid date range';exception when invalid_parameter_value then null;end;
 v:=public.hag_admin_workspace_task_write('create',task,0,'inquiry-followup',today,'normal',i,'open',true);
 if v->>'revision'<>'1' then raise exception 'task create';end if;
 if (public.hag_admin_workspace_task_write('create',task,0,'inquiry-followup',today,'normal',i,'open',true)->>'revision')::int<>1 then raise exception 'task replay';end if;
 if (public.hag_admin_workspace_task_write('create',gen_random_uuid(),0,'inquiry-followup',today,'high',i,'open',true)->>'ok')::boolean then raise exception 'duplicate open follow-up';end if;
 v:=public.hag_admin_workspace_queue('tasks','','open');if v#>>'{rows,0,inquiry_status}'<>'new' or v#>>'{rows,0,inquiry_topic}' is null then raise exception 'linked inquiry context';end if;
 perform set_config('hag.test.uid',other::text,true);
 if jsonb_array_length(public.hag_admin_workspace_queue('tasks','','all')->'rows')<>0 or jsonb_array_length(public.hag_admin_workspace_queue('task-history','',null,null,null,null,0,task)->'rows')<>0 or (public.hag_admin_workspace_task_write('update',task,1,null,today,'high',null,'completed',true)->>'ok')::boolean then raise exception 'task ownership';end if;
 perform set_config('hag.test.uid',u::text,true);
 v:=public.hag_admin_workspace_queue('summary');if v#>>'{summary,myDueToday}'<>'1' then raise exception 'task summary';end if;
 v:=public.hag_admin_workspace_task_write('update',task,1,null,today,'high',null,'completed',true);if v->>'revision'<>'2' then raise exception 'task update';end if;
 if (public.hag_admin_workspace_task_write('update',task,1,null,today,'normal',null,'cancelled',true)->>'ok')::boolean then raise exception 'stale update';end if;
 if jsonb_array_length(public.hag_admin_workspace_queue('task-history','',null,null,null,null,0,task)->'rows')<>2 then raise exception 'task audit';end if;
 v:=public.hag_admin_workspace_privacy_write('contact-review',u,0,'privacy-review',true);if v->>'revision'<>'1' then raise exception 'contact review';end if;
 v:=public.hag_admin_workspace_queue('contacts','alpha','privacy-review');if v#>>'{rows,0,suppressed_methods}'<>'1' then raise exception 'contact projection';end if;
 if (public.hag_admin_workspace_privacy_write('contact-review',u,0,'identity-review',true)->>'ok')::boolean then raise exception 'stale review';end if;
 v:=public.hag_admin_workspace_queue('contact-history','',null,null,null,null,0,u);if jsonb_array_length(v->'rows')<>1 or v#>>'{rows,0,actor}'<>u::text then raise exception 'contact review audit';end if;
 v:=public.hag_admin_workspace_write('note',i,0,'Synthetic private wording',note_id_fixture,true);if v->>'ok'<>'true' then raise exception 'note';end if;
 v:=public.hag_admin_workspace_privacy_write('restrict-note',note_id_fixture,0,'privacy',true);if v->>'ok'<>'true' then raise exception 'restriction';end if;
 v:=public.hag_admin_workspace_read('inquiry-history','',null,0,i);
 if strpos(v::text,'Synthetic private wording')>0 or strpos(v::text,'Restricted from routine review')=0 or strpos(v::text,'note-restriction')=0 then raise exception 'restricted note leaked or audit absent';end if;
 execute 'reset role';
 if (select count(*) from hag_private.admin_task_audit where task_id=task)<>2 or (select note from hag_private.admin_inquiry_notes where id=note_id_fixture)<>'Synthetic private wording' or (select display_name from hag_private.hag_contacts where id=u)<>'Synthetic Alpha' or (select revision from hag_private.sport_preferences where channel='email')<>1 then raise exception 'audit or consent isolation';end if;
end $qa$;
rollback;
select 'PASS: advanced filters, owner-only tasks, replay and stale revisions, contact review, note restriction and unchanged evidence' as result;

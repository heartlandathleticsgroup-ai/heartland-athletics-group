-- Synthetic identities, no real staff, credentials or sessions.
create table hag_private.hag_staff(user_id uuid primary key,role text,active boolean);
create table auth.users(id uuid primary key,email_confirmed_at timestamptz,email text,is_anonymous boolean,banned_until timestamptz);
create table auth.mfa_factors(user_id uuid,factor_type text,status text);
insert into hag_private.hag_staff values
 ('00000000-0000-4000-8000-000000000001','admin',true),('00000000-0000-4000-8000-000000000002','admin',true),('00000000-0000-4000-8000-000000000003','admin',false),('00000000-0000-4000-8000-000000000004','admin',true);
insert into auth.users select user_id,now(),'fixture-'||right(user_id::text,1)||'@example.invalid',false,null from hag_private.hag_staff;
insert into auth.mfa_factors select user_id,'totp','verified' from hag_private.hag_staff where user_id<>'00000000-0000-4000-8000-000000000004';
\ir ../release/admin-workspace-governance-candidate.sql
-- All candidate APIs must deny fresh authenticated requests when admission is closed.
begin;
update hag_private.admin_workspace_admission set enabled=false where singleton;
do $locked$
declare u uuid:='00000000-0000-4000-8000-000000000001';i uuid:='00000000-0000-4000-8000-000000000020';
begin
 execute 'set local role authenticated';
 perform set_config('hag.test.uid',u::text,true);perform set_config('hag.test.proof','yes',true);
 begin perform public.hag_admin_workspace_queue('summary');raise exception 'queue read admitted';exception when insufficient_privilege then null;end;
 begin perform public.hag_admin_workspace_task_write('create',gen_random_uuid(),0,'operations-review',current_date,'normal',null,'open',true);raise exception 'task write admitted';exception when insufficient_privilege then null;end;
 begin perform public.hag_admin_workspace_privacy_write('contact-review',u,0,'privacy-review',true);raise exception 'privacy write admitted';exception when insufficient_privilege then null;end;
 begin perform public.hag_workspace_governance_read('summary');raise exception 'governance read admitted';exception when insufficient_privilege then null;end;
 begin perform public.hag_workspace_handoff_write('offer',gen_random_uuid(),i,1,u,true);raise exception 'task handoff admitted';exception when insufficient_privilege then null;end;
 begin perform public.hag_workspace_case_write('create',gen_random_uuid(),u,'access',0,'received',null,true);raise exception 'case write admitted';exception when insufficient_privilege then null;end;
 begin perform public.hag_workspace_case_handoff_write('offer',gen_random_uuid(),i,1,u,true);raise exception 'case handoff admitted';exception when insufficient_privilege then null;end;
 execute 'reset role';
end $locked$;
rollback;
begin;
do $qa$
declare u uuid:='00000000-0000-4000-8000-000000000001';v uuid:='00000000-0000-4000-8000-000000000002';disabled uuid:='00000000-0000-4000-8000-000000000003';no_factor uuid:='00000000-0000-4000-8000-000000000004';i uuid:='00000000-0000-4000-8000-000000000020';task uuid:=gen_random_uuid();offer uuid:=gen_random_uuid();caseid uuid:=gen_random_uuid();x jsonb;today date:=(now() at time zone 'America/Chicago')::date;
begin
 if has_table_privilege('authenticated','hag_private.admin_privacy_cases','select') or has_table_privilege('authenticated','hag_private.admin_task_handoffs','insert') or has_function_privilege('anon','public.hag_workspace_governance_read(text,integer,uuid)','execute') or has_function_privilege('authenticated','hag_private.workspace_eligible_admin(uuid)','execute') then raise exception 'ACL';end if;
 execute 'set local role authenticated';
 begin perform public.hag_workspace_governance_read('summary');raise exception 'missing proof accepted';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.uid',u::text,true);perform set_config('hag.test.proof','yes',true);
 x:=public.hag_workspace_governance_read('administrators');if jsonb_array_length(x->'rows')<>1 or x#>>'{rows,0,id}'<>v::text or x#>>'{rows,0,account_label}'<>'fixture-2@example.invalid' then raise exception 'eligibility list';end if;
 x:=public.hag_admin_workspace_task_write('create',task,0,'inquiry-followup',today,'normal',i,'open',true);if x->>'ok'<>'true' then raise exception 'task fixture';end if;
 if (public.hag_workspace_handoff_write('offer',offer,task,1,disabled,true)->>'ok')::boolean or (public.hag_workspace_handoff_write('offer',offer,task,1,no_factor,true)->>'ok')::boolean then raise exception 'ineligible target';end if;
 x:=public.hag_workspace_handoff_write('offer',offer,task,1,v,true);if x->>'state'<>'offered' then raise exception 'offer';end if;
 if (public.hag_workspace_handoff_write('offer',gen_random_uuid(),task,1,v,true)->>'ok')::boolean then raise exception 'duplicate offer';end if;
 if (public.hag_workspace_handoff_write('accept',offer,null,1,null,true)->>'ok')::boolean then raise exception 'self acceptance';end if;
 perform set_config('hag.test.uid',disabled::text,true);
 if jsonb_array_length(public.hag_workspace_governance_read('handoffs')->'rows')<>0 then raise exception 'unrelated handoff visibility';end if;
 perform set_config('hag.test.uid',v::text,true);
 if jsonb_array_length(public.hag_admin_workspace_queue('tasks','','open')->'rows')<>0 then raise exception 'offer grants ownership';end if;
 perform set_config('hag.test.proof','no',true);
 begin perform public.hag_workspace_handoff_write('accept',offer,null,1,null,true);raise exception 'accept without fresh proof';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.proof','yes',true);
 execute 'reset role';
 update hag_private.hag_staff set active=false where user_id=u;
 execute 'set local role authenticated';
 if (public.hag_workspace_handoff_write('accept',offer,null,1,null,true)->>'ok')::boolean then raise exception 'revoked source accepted';end if;
 execute 'reset role';
 update hag_private.hag_staff set active=true where user_id=u;
 execute 'set local role authenticated';
 x:=public.hag_workspace_handoff_write('accept',offer,null,1,null,true);if x->>'state'<>'accepted' then raise exception 'acceptance';end if;
 if (public.hag_workspace_handoff_write('accept',offer,null,1,null,true)->>'ok')::boolean then raise exception 'duplicate acceptance';end if;
 x:=public.hag_admin_workspace_queue('tasks','','open');if x#>>'{rows,0,id}'<>task::text or x#>>'{rows,0,revision}'<>'2' then raise exception 'new ownership';end if;
 perform set_config('hag.test.uid',u::text,true);
 if jsonb_array_length(public.hag_admin_workspace_queue('tasks','','all')->'rows')<>0 then raise exception 'old ownership';end if;
 -- A second task tests stale offers after an ordinary owner edit.
 declare t2 uuid:=gen_random_uuid();o2 uuid:=gen_random_uuid();
 begin
 x:=public.hag_admin_workspace_task_write('create',t2,0,'operations-review',today,'normal',null,'open',true);
 if x->>'ok'<>'true' then raise exception 'second task';end if;
 x:=public.hag_workspace_handoff_write('offer',o2,t2,1,v,true);if x->>'state'<>'offered' then raise exception 'second offer';end if;
 x:=public.hag_admin_workspace_task_write('update',t2,1,null,today,'high',null,'open',true);if x->>'revision'<>'2' then raise exception 'edit';end if;
 perform set_config('hag.test.uid',v::text,true);
 if (public.hag_workspace_handoff_write('accept',o2,null,1,null,true)->>'ok')::boolean then raise exception 'stale offer accepted';end if;
 perform set_config('hag.test.uid',u::text,true);
 x:=public.hag_workspace_handoff_write('cancel',o2,null,1,null,true);if x->>'state'<>'cancelled' then raise exception 'stale cancellation';end if;
 end;
 x:=public.hag_workspace_case_write('create',caseid,u,'erasure',0,'received',null,true);if x->>'revision'<>'1' then raise exception 'case creation';end if;
 if (public.hag_workspace_case_write('advance',caseid,null,null,1,'closed','handled-externally',true)->>'ok')::boolean then raise exception 'skipped review';end if;
 perform set_config('hag.test.uid',v::text,true);
 if jsonb_array_length(public.hag_workspace_governance_read('cases')->'rows')<>0 or jsonb_array_length(public.hag_workspace_governance_read('case-history',0,caseid)->'rows')<>0 or (public.hag_workspace_case_write('advance',caseid,null,null,1,'identity-reviewed',null,true)->>'ok')::boolean then raise exception 'case isolation';end if;
 perform set_config('hag.test.uid',u::text,true);
 x:=public.hag_workspace_case_write('advance',caseid,null,null,1,'identity-reviewed',null,true);if x->>'revision'<>'2' then raise exception 'identity review';end if;
 x:=public.hag_workspace_case_write('advance',caseid,null,null,2,'in-review',null,true);if x->>'revision'<>'3' then raise exception 'review';end if;
 x:=public.hag_workspace_case_write('advance',caseid,null,null,3,'closed','handled-externally',true);if x->>'revision'<>'4' then raise exception 'closure';end if;
 if jsonb_array_length(public.hag_workspace_governance_read('case-history',0,caseid)->'rows')<>4 then raise exception 'case audit';end if;
 -- New case transfer must not expose subject/category or inherit identity review.
 declare c2 uuid:=gen_random_uuid();h2 uuid:=gen_random_uuid();h3 uuid:=gen_random_uuid();
 begin
 x:=public.hag_workspace_case_write('create',c2,u,'access',0,'received',null,true);
 x:=public.hag_workspace_case_write('advance',c2,null,null,1,'identity-reviewed',null,true);
 x:=public.hag_workspace_case_handoff_write('offer',h2,c2,2,v,true);if x->>'state'<>'offered' then raise exception 'case offer';end if;
 if (public.hag_workspace_case_handoff_write('offer',gen_random_uuid(),c2,2,v,true)->>'ok')::boolean then raise exception 'duplicate case offer';end if;
 if (public.hag_workspace_case_handoff_write('accept',h2,null,2,null,true)->>'ok')::boolean then raise exception 'self case acceptance';end if;
 perform set_config('hag.test.uid',v::text,true);
 x:=public.hag_workspace_governance_read('case-handoffs');if jsonb_array_length(x->'rows')<>1 or (x->'rows'->0) ?| array['case_id','contact_id','category'] then raise exception 'case offer leakage';end if;
 if jsonb_array_length(public.hag_workspace_governance_read('cases')->'rows')<>0 then raise exception 'premature case access';end if;
 perform set_config('hag.test.uid',u::text,true);
 x:=public.hag_workspace_case_write('advance',c2,null,null,2,'in-review',null,true);
 x:=public.hag_workspace_governance_read('summary');if x#>>'{summary,staleOutgoingOffers}'<>'1' then raise exception 'stale report';end if;
 perform set_config('hag.test.uid',v::text,true);
 if (public.hag_workspace_case_handoff_write('accept',h2,null,2,null,true)->>'ok')::boolean then raise exception 'stale case offer';end if;
 perform set_config('hag.test.uid',u::text,true);
 x:=public.hag_workspace_case_handoff_write('cancel',h2,null,2,null,true);if x->>'state'<>'cancelled' then raise exception 'case cancellation';end if;
 x:=public.hag_workspace_case_handoff_write('offer',h3,c2,3,v,true);
 perform set_config('hag.test.uid',v::text,true);
 perform set_config('hag.test.proof','no',true);
 begin perform public.hag_workspace_case_handoff_write('accept',h3,null,3,null,true);raise exception 'case acceptance without proof';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.proof','yes',true);
 x:=public.hag_workspace_case_handoff_write('accept',h3,null,3,null,true);if x->>'state'<>'accepted' then raise exception 'case acceptance';end if;
 x:=public.hag_workspace_governance_read('cases');if x#>>'{rows,0,id}'<>c2::text or x#>>'{rows,0,state}'<>'received' or x#>>'{rows,0,revision}'<>'4' then raise exception 'case identity review reset';end if;
 if jsonb_array_length(public.hag_workspace_governance_read('case-history',0,c2)->'rows')<>4 then raise exception 'case transfer audit';end if;
 perform set_config('hag.test.uid',u::text,true);
 if jsonb_array_length(public.hag_workspace_governance_read('case-history',0,c2)->'rows')<>0 or (public.hag_workspace_case_write('advance',c2,null,null,4,'identity-reviewed',null,true)->>'ok')::boolean then raise exception 'former owner case access';end if;
 end;
 -- Detect stranded open work without granting access or mutating source records.
 x:=public.hag_workspace_governance_read('summary');
 if x#>>'{summary,myOpenTasks}'<>'1' or x#>>'{summary,inactiveOwnerTasks}'<>'0' then raise exception 'baseline offboarding counts';end if;
 x:=public.hag_admin_workspace_write('claim',i,0,'',null,true);
 if x->>'ok'<>'true' then raise exception 'fixture claim';end if;
 execute 'reset role';
 update hag_private.hag_staff set active=false where user_id=u;
 execute 'set local role authenticated';
 perform set_config('hag.test.uid',v::text,true);
 x:=public.hag_workspace_governance_read('summary');
 if x#>>'{summary,inactiveOwnerTasks}'<>'1' or x#>>'{summary,inactiveOwnerInquiries}'<>'1' then raise exception 'stranded owner count';end if;
 execute 'reset role';
 if (select count(*) from hag_private.hag_contacts where id=u)<>1 or (select revision from hag_private.sport_preferences where channel='email')<>1 or (select count(*) from hag_private.admin_task_audit where task_id=task)<>2 then raise exception 'consent, identity or audit drift';end if;
end $qa$;
rollback;
select 'PASS: eligible administrator handoffs, independent fresh acceptance, task transfer and owner-scoped privacy case lifecycle, private reassignment and review reset without source record changes' as result;

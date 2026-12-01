-- Disposable fixture only; appended to existing records and catalog test suite.
alter table hag_private.hag_suppressions add column id uuid default gen_random_uuid();
alter table hag_private.hag_suppressions add column reason text default 'manual';
alter table hag_private.hag_suppressions add column created_at timestamptz default now();
create table hag_private.hag_subscriptions(id uuid primary key,contact_method_id uuid,topic_code text);
create table hag_private.hag_consent_events(id uuid primary key,subscription_id uuid,channel text,event_kind text,consent_version text,consent_text text,source text,occurred_at timestamptz default now());
create table hag_private.sport_consent_events(id uuid primary key,method_id uuid,channel text,event_kind text,version text,wording text,sports text[],update_types text[],occurred_at timestamptz default now());
create table hag_private.gmail_connection(enabled boolean);
create table hag_private.subscription_email_outbox(state text);
insert into hag_private.gmail_connection values(false);
insert into hag_private.subscription_email_outbox values('accepted');
insert into hag_private.hag_subscriptions values('00000000-0000-4000-8000-000000000031','00000000-0000-4000-8000-000000000010','general');
insert into hag_private.hag_consent_events(id,subscription_id,channel,event_kind,consent_version,consent_text,source) values('00000000-0000-4000-8000-000000000032','00000000-0000-4000-8000-000000000031','email','requested','fixture-v1','Legacy fixture wording','website');
insert into hag_private.sport_consent_events(id,method_id,channel,event_kind,version,wording,sports,update_types) values('00000000-0000-4000-8000-000000000033','00000000-0000-4000-8000-000000000010','email','requested','fixture-v2','Sport fixture wording',array['basketball'],array['events']);
\ir ../release/admin-workspace-candidate.sql
-- Verify default closed admission even with a valid synthetic fresh proof.
begin;
do $closed$
begin
 if (select enabled from hag_private.admin_workspace_admission) or has_table_privilege('authenticated','hag_private.admin_workspace_admission','update') or has_function_privilege('authenticated','hag_private.workspace_assert_admission()','execute') then raise exception 'admission ACL';end if;
 execute 'set local role authenticated';
 perform set_config('hag.test.uid','00000000-0000-4000-8000-000000000001',true);perform set_config('hag.test.proof','yes',true);
 begin perform public.hag_admin_workspace_read('health');raise exception 'disabled read admitted';exception when insufficient_privilege then null;end;
 begin perform public.hag_admin_workspace_write('claim','00000000-0000-4000-8000-000000000020',0,'',null,true);raise exception 'disabled write admitted';exception when insufficient_privilege then null;end;
 execute 'reset role';
end $closed$;
rollback;
-- Synthetic fixture only. Never set this in hosted acceptance without separate authorization.
update hag_private.admin_workspace_admission set enabled=true where singleton;
begin;
do $qa$
declare u uuid:='00000000-0000-4000-8000-000000000001';other uuid:='00000000-0000-4000-8000-000000000002';i uuid:='00000000-0000-4000-8000-000000000020';req uuid:=gen_random_uuid();v jsonb;f text;
begin
 foreach f in array array['admin_inquiry_assignment','admin_inquiry_assignment_audit','admin_inquiry_notes','admin_contact_labels','admin_contact_label_audit'] loop
  if has_table_privilege('authenticated','hag_private.'||f,'select') or has_table_privilege('hag_campaign_email','hag_private.'||f,'insert') or not exists(select 1 from pg_class where oid=to_regclass('hag_private.'||f) and relrowsecurity and relforcerowsecurity) then raise exception 'table permissions';end if;
 end loop;
 if has_function_privilege('anon','public.hag_admin_workspace_read(text,text,text,integer,uuid)','execute') or has_function_privilege('service_role','public.hag_admin_workspace_write(text,uuid,bigint,text,uuid,boolean)','execute') or has_function_privilege('hag_campaign_email','hag_private.admin_workspace_write(text,uuid,bigint,text,uuid,boolean)','execute') then raise exception 'function permissions';end if;
 execute 'set local role authenticated';
 begin perform public.hag_admin_workspace_read('health');raise exception 'missing identity accepted';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.uid',u::text,true);
 begin perform public.hag_admin_workspace_read('health');raise exception 'missing proof accepted';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.proof','yes',true);
 v:=public.hag_admin_workspace_read('consent','ALPHA','email');
 if jsonb_array_length(v->'rows')<>2 or not exists(select 1 from jsonb_array_elements(v->'rows') e where e->>'kind'='sport') then raise exception 'combined ledgers';end if;
 if jsonb_array_length(public.hag_admin_workspace_read('consent','ALPHA','sms')->'rows')<>0 or jsonb_array_length(public.hag_admin_workspace_read('consent','%_')->'rows')<>0 then raise exception 'channel or literal search';end if;
 v:=public.hag_admin_workspace_read('suppressions','manual');
 if jsonb_array_length(v->'rows')<>1 or v#>>'{rows,0,active}'<>'true' then raise exception 'suppression';end if;
 begin perform public.hag_admin_workspace_write('claim',i,0,'',null,false);raise exception 'confirmation bypass';exception when invalid_parameter_value then null;end;
 v:=public.hag_admin_workspace_write('claim',i,0,'',null,true);if v->>'revision'<>'1' then raise exception 'assignment claim';end if;
 perform set_config('hag.test.uid',other::text,true);
 if (public.hag_admin_workspace_write('release',i,1,'',null,true)->>'ok')::boolean or (public.hag_admin_workspace_write('claim',i,1,'',null,true)->>'ok')::boolean then raise exception 'foreign assignment changed';end if;
 perform set_config('hag.test.uid',u::text,true);
 if (public.hag_admin_workspace_write('release',i,0,'',null,true)->>'ok')::boolean then raise exception 'stale release';end if;
 if (public.hag_admin_workspace_write('release',i,1,'',null,true)->>'revision')::int<>2 then raise exception 'release';end if;
 if not (public.hag_admin_workspace_write('note',i,0,'Fixture note',req,true)->>'ok')::boolean or not (public.hag_admin_workspace_write('note',i,0,'Fixture note',req,true)->>'ok')::boolean then raise exception 'note idempotency';end if;
 if (public.hag_admin_workspace_write('note',i,0,'Different note',req,true)->>'ok')::boolean then raise exception 'note replay changed';end if;
 v:=public.hag_admin_workspace_read('inquiry-history','',null,0,i);if jsonb_array_length(v->'rows')<>3 then raise exception 'history';end if;
 if (public.hag_admin_workspace_write('label',u,0,'Internal fixture',null,true)->>'revision')::int<>1 then raise exception 'label';end if;
 if (public.hag_admin_workspace_write('label',u,0,'Stale',null,true)->>'ok')::boolean then raise exception 'stale label';end if;
 v:=public.hag_admin_workspace_read('contacts','Internal fixture');if v#>>'{rows,0,display_name}'<>'Synthetic Alpha' or v#>>'{rows,0,internal_label}'<>'Internal fixture' then raise exception 'private label projection';end if;
 if jsonb_array_length(public.hag_admin_workspace_read('contact-history','',null,0,u)->'rows')<>1 then raise exception 'label history';end if;
 v:=public.hag_admin_workspace_read('report');if jsonb_array_length(v->'rows')<>30 or (v#>>'{rows,29,inquiries}')::int<>1 or (v#>>'{rows,29,sport_events}')::int<>1 then raise exception 'date report';end if;
 v:=public.hag_admin_workspace_read('health');if v#>>'{health,gmailEnabled}'<>'false' or v#>>'{health,welcomeRecords}'<>'1' or v#>>'{health,activeEmailMethods}'<>'0' or v#>>'{health,activeSmsMethods}'<>'0' or v#>>'{health,unassignedOpenInquiries}'<>'1' then raise exception 'health report';end if;
 execute 'reset role';
 update hag_private.hag_inquiries set status='resolved' where id=i;
 execute 'set local role authenticated';
 if (public.hag_admin_workspace_write('claim',i,2,'',null,true)->>'ok')::boolean then raise exception 'closed inquiry claimed';end if;
 execute 'reset role';
 update hag_private.hag_inquiries set status='new' where id=i;
 if (select count(*) from hag_private.admin_inquiry_notes)<>1 or (select count(*) from hag_private.admin_inquiry_assignment_audit)<>2 or (select display_name from hag_private.hag_contacts where id=u)<>'Synthetic Alpha' or (select status from hag_private.hag_inquiries where id=i)<>'new' or (select revision from hag_private.sport_preferences where channel='email')<>1 then raise exception 'audit or preserved records';end if;
end $qa$;
rollback;
select 'PASS: workspace search, assignment ownership, note idempotency, contact isolation, history, Chicago reporting and aggregate health' as result;

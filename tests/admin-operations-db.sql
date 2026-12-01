-- ISOLATED CI ONLY. Existing subscriber fixture excludes the inquiry table.
-- Minimal column/constraint metadata, verified against hosted schema; no real records.
create table hag_private.hag_inquiries (
 id uuid primary key default gen_random_uuid(),
 request_id uuid not null unique,
 contact_id uuid references hag_private.hag_contacts(id) on delete restrict,
 topic_code text not null,
 topic_purpose text generated always as ('inquiry'::text) stored,
 contact_name text not null,
 contact_email text not null,
 contact_phone text,
 message text not null,
 status text not null default 'new' check(status in ('new','reviewing','contacted','resolved','archived')),
 source text not null check(source in ('website','legacy_import','manual')),
 created_at timestamptz not null default now(),
 foreign key(topic_code,topic_purpose) references hag_private.hag_topics(code,purpose)
);
\ir ../release/admin/operations-candidate.sql
begin;
do $qa$
declare i uuid:=gen_random_uuid(); c uuid:=gen_random_uuid(); m uuid:=gen_random_uuid(); v jsonb; baseline jsonb; n integer;
begin
 if has_table_privilege('authenticated','hag_private.admin_inquiry_triage','select') or has_table_privilege('authenticated','hag_private.admin_inquiry_triage_events','insert') or has_function_privilege('anon','public.hag_operations_read(text,text,text,integer)','execute') or has_function_privilege('service_role','public.hag_operations_triage(uuid,bigint,text)','execute') or has_function_privilege('hag_subscription_runtime','hag_private.operations_read(text,text,text,integer)','execute') then raise exception 'operations ACL leak';end if;
 if (select count(*) from pg_class where oid in ('hag_private.admin_inquiry_triage'::regclass,'hag_private.admin_inquiry_triage_events'::regclass) and relrowsecurity and relforcerowsecurity)<>2 then raise exception 'operations RLS';end if;
 execute 'set local role authenticated';
 begin perform public.hag_operations_read('contacts');raise exception 'denial missing';exception when insufficient_privilege then null;end;
 begin perform public.hag_operations_triage(i,0,'resolved');raise exception 'mutation denial missing';exception when insufficient_privilege then null;end;
 execute 'reset role';
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
 perform set_config('request.jwt.claims','{"session_id":"00000000-0000-4000-8000-000000000002","aal":"aal2"}',true);
 perform set_config('hag.fixture.gate','authorized',true);
 insert into auth.mfa_amr_claims(session_id,created_at,updated_at,authentication_method) values('00000000-0000-4000-8000-000000000002',now(),now(),'totp');
 execute 'set local role authenticated';
 baseline:=public.hag_operations_read('report')->'report';
 execute 'reset role';
 insert into hag_private.hag_topics(code,label,purpose) values('ops-qa-inquiry','Operations fixture','inquiry');
 insert into hag_private.hag_inquiries(id,request_id,topic_code,contact_name,contact_email,message,source) values(i,gen_random_uuid(),'ops-qa-inquiry','Fixture %_','ops-inquiry@example.com','Fixture only','manual');
 insert into hag_private.hag_contacts(id,display_name,adult_confirmed) values(c,'Fixture %_',true);
 insert into hag_private.hag_contact_methods(id,contact_id,channel,destination) values(m,c,'email','ops-sport@example.com');
 insert into hag_private.sport_preferences(method_id,channel,sports,update_types,status) values(m,'email',array['basketball'],array['general'],'pending');
 insert into hag_private.hag_contacts(display_name) select 'Operations page test '||g from generate_series(1,52) g;
 execute 'set local role authenticated';
 v:=public.hag_operations_read('contacts','%_');
 if jsonb_array_length(v->'rows')<>1 or v->'rows'->0->>'id'<>c::text then raise exception 'literal contact search';end if;
 if jsonb_array_length(public.hag_operations_read('contacts','Operations page test')->'rows')<>51 or jsonb_array_length(public.hag_operations_read('contacts','Operations page test',null,50)->'rows')<>2 then raise exception 'search pagination';end if;
 v:=public.hag_operations_read('sports','ops-sport@example.com','email');
 if jsonb_array_length(v->'rows')<>1 or v->'rows'->0->>'status'<>'pending' or v->'rows'->0->'sports'<>'["basketball"]'::jsonb then raise exception 'sport projection';end if;
 if jsonb_array_length(public.hag_operations_read('sports','ops-sport@example.com','sms')->'rows')<>0 then raise exception 'channel filter';end if;
 v:=public.hag_operations_read('inquiries','ops-inquiry@example.com');
 if jsonb_array_length(v->'rows')<>1 or v->'rows'->0->>'triage_state'<>'new' or (v->'rows'->0->>'triage_revision')::int<>0 then raise exception 'initial inquiry';end if;
 v:=public.hag_operations_triage(i,0,'in-progress');
 if v->>'ok'<>'true' or (v->>'revision')::int<>1 then raise exception 'first triage';end if;
 if (public.hag_operations_triage(i,0,'resolved')->>'ok')::boolean then raise exception 'stale triage accepted';end if;
 if (public.hag_operations_triage(gen_random_uuid(),0,'resolved')->>'ok')::boolean then raise exception 'unknown inquiry accepted';end if;
 v:=public.hag_operations_triage(i,1,'resolved');
 if v->>'ok'<>'true' or (v->>'revision')::int<>2 then raise exception 'second triage';end if;
 if (public.hag_operations_triage(i,2,'resolved')->>'ok')::boolean then raise exception 'duplicate state accepted';end if;
 begin perform public.hag_operations_read('contacts','x','sms');raise exception 'invalid channel accepted';exception when invalid_parameter_value then null;end;
 begin perform public.hag_operations_read('contacts','',null,1);raise exception 'invalid offset accepted';exception when invalid_parameter_value then null;end;
 begin perform public.hag_operations_triage(i,2,'sent');raise exception 'invalid state accepted';exception when invalid_parameter_value then null;end;
 v:=public.hag_operations_read('report')->'report';
 if (v->>'contacts')::int<>(baseline->>'contacts')::int+53 or (v->>'inquiries_resolved')::int<>(baseline->>'inquiries_resolved')::int+1 or (v->>'sport_pending')::int<>(baseline->>'sport_pending')::int+1 then raise exception 'report totals';end if;
 execute 'reset role';
 if (select count(*) from hag_private.admin_inquiry_triage_events where inquiry_id=i)<>2 or (select status from hag_private.hag_inquiries where id=i)<>'new' then raise exception 'audit or intake status isolation';end if;
 perform set_config('hag.fixture.gate','denied',true);
 execute 'set local role authenticated';
 begin perform public.hag_operations_read('report');raise exception 'revoked session accepted';exception when insufficient_privilege then null;end;
 execute 'reset role';
end $qa$;
rollback;
select 'PASS: isolated operations authorization, literal search, pagination, sport projection, audited triage, report totals' as result;

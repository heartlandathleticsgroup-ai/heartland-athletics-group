-- Disposable acceptance only: check every new relation and RPC, not just samples.
begin;
do $catalog$
declare t text; role_name text; f record; n integer; roles text[]:=array['anon','authenticated','service_role','hag_gmail_dispatch','hag_subscription_runtime','hag_campaign_email','hag_campaign_broker','hag_campaign_sms','hag_campaign_receipts'];
begin
 foreach t in array array['admin_workspace_admission','admin_inquiry_assignment','admin_inquiry_assignment_audit','admin_inquiry_notes','admin_inquiry_note_restrictions','admin_contact_labels','admin_contact_label_audit','admin_tasks','admin_task_audit','admin_contact_reviews','admin_contact_review_audit','admin_task_handoffs','admin_privacy_cases','admin_privacy_case_audit','admin_case_handoffs'] loop
  if not exists(select 1 from pg_class c join pg_namespace s on s.oid=c.relnamespace where s.nspname='hag_private' and c.relname=t and c.relrowsecurity and c.relforcerowsecurity and not exists(select 1 from pg_policy p where p.polrelid=c.oid)) then raise exception 'Missing private deny-by-default table: %',t;end if;
  foreach role_name in array roles loop
   if has_table_privilege(role_name,'hag_private.'||t,'select,insert,update,delete,truncate,references,trigger') then raise exception 'Unexpected direct table grant: % / %',t,role_name;end if;
  end loop;
 end loop;
 select count(*) into n from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname='public' and (p.proname like 'hag_admin_workspace_%' or p.proname like 'hag_workspace_%');
 if n<>9 then raise exception 'Unexpected public workspace RPC count: %',n;end if;
 select count(*) into n from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname='hag_private' and (p.proname like 'admin_workspace_%' or p.proname in ('workspace_governance_read','workspace_handoff_write','workspace_case_write','workspace_case_handoff_write'));
 if n<>9 then raise exception 'Unexpected private workspace RPC count: %',n;end if;
 for f in select p.oid,p.proname,p.prosecdef,p.proconfig,s.nspname,pg_get_functiondef(p.oid) as source from pg_proc p join pg_namespace s on s.oid=p.pronamespace where (s.nspname='public' and (p.proname like 'hag_admin_workspace_%' or p.proname like 'hag_workspace_%')) or (s.nspname='hag_private' and (p.proname like 'admin_workspace_%' or p.proname in ('workspace_governance_read','workspace_handoff_write','workspace_case_write','workspace_case_handoff_write'))) loop
  if f.prosecdef<>(f.nspname='hag_private') or not coalesce('search_path=""'=any(f.proconfig),false) then raise exception 'Function boundary: %',f.proname;end if;
  if f.nspname='hag_private' and (strpos(f.source,'gmail_admin_proof()')=0 or strpos(f.source,'workspace_assert_admission()')=0) then raise exception 'Missing proof or admission: %',f.proname;end if;
  foreach role_name in array roles loop
   if has_function_privilege(role_name,f.oid,'execute')<>(role_name='authenticated') then raise exception 'Unexpected function ACL: % / %',f.proname,role_name;end if;
  end loop;
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f.oid and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'PUBLIC execute: %',f.proname;end if;
 end loop;
end $catalog$;
-- Missing admission row fails closed, not open.
delete from hag_private.admin_workspace_admission;
do $missing$
begin
 execute 'set local role authenticated';
 perform set_config('hag.test.uid','00000000-0000-4000-8000-000000000001',true);
 perform set_config('hag.test.proof','yes',true);
 begin perform public.hag_admin_workspace_read('health');raise exception 'Missing admission row admitted';exception when insufficient_privilege then null;end;
 execute 'reset role';
end $missing$;
rollback;
-- Final fixture state closed; does not touch any actual deployment.
update hag_private.admin_workspace_admission set enabled=false where singleton;
select 'PASS: complete candidate catalog ACLs, forced RLS, private definer/public invoker boundaries, nine admission-gated RPCs and missing-row fail-closed' as result;

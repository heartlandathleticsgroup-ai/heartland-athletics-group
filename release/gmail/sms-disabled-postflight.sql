-- READ ONLY when run alone; also embedded inside atomic transaction.
begin read only;
do $audit$
declare k text; role_name text; login_name text; allowed text[]; actual text[];
begin
 if not exists(select 1 from hag_private.sms_enrollment_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_release_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)
 or not exists(select 1 from hag_private.gmail_connection where singleton and not enabled)
 or exists(select 1 from hag_private.sms_jurisdiction_policy)
 or exists(select 1 from hag_private.sms_confirmation_outbox) then raise exception 'Disabled baseline invariant';end if;
 foreach k in array array['intake','inbound','receipts','dispatch'] loop
  role_name:='hag_sms_'||k;login_name:=role_name||'_login';
  if (select count(*) from pg_roles where rolname in (role_name,login_name) and not (rolcanlogin or rolinherit or rolsuper or rolcreatedb or rolcreaterole or rolreplication or rolbypassrls))<>2 then raise exception 'Unsafe SMS identity: %',k;end if;
  if not pg_has_role(login_name,role_name,'MEMBER') or pg_has_role(login_name,role_name,'USAGE') or (select count(*) from pg_auth_members m join pg_roles r on r.oid=m.member where r.rolname=login_name)<>1 or exists(select 1 from pg_auth_members m join pg_roles r on r.oid=m.member where r.rolname=login_name and m.admin_option) then raise exception 'Unsafe membership: %',k;end if;
  allowed:=case k when 'intake' then array['sms_intake_stage'] when 'inbound' then array['sms_inbound_event'] when 'receipts' then array['sms_receive_receipt'] else array['sms_finish_reconcile','sms_quiet_start','sms_worker_claim'] end;
  select array_agg(p.proname::text order by p.proname) into actual from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hag_private' and has_function_privilege(role_name,p.oid,'EXECUTE');
  if actual is distinct from allowed then raise exception 'Unexpected executable private functions for %: %',k,actual;end if;
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hag_private' and has_function_privilege(login_name,p.oid,'EXECUTE')) then raise exception 'Direct login execution: %',k;end if;
  if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='hag_private' and c.relkind in ('r','v','m','p') and (has_table_privilege(role_name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_table_privilege(login_name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'Direct SMS table privilege: %',k;end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='hag_private' and (c.relname like 'sms_%' or c.relname='sport_campaign_reviews') and c.relkind='r' and (not c.relrowsecurity or not c.relforcerowsecurity or has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE') or has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE'))) then raise exception 'Private SMS RLS or direct browser access';end if;
end $audit$;
select 'PASS: disabled SMS gates, zero budget, exact private capabilities, NOLOGIN identities and forced RLS' as result;
rollback;

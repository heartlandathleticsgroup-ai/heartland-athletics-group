begin read only;
do $audit$
declare k text; r text; l text; actual text[]; allowed text[];
begin
 foreach k in array array['email','sms','receipts','broker'] loop
  r:='hag_campaign_'||k;l:=r||'_login';
  if (select count(*) from pg_roles where rolname in (r,l) and not (rolcanlogin or rolinherit or rolsuper or rolcreatedb or rolcreaterole or rolreplication or rolbypassrls))<>2 then raise exception 'Unsafe campaign identity';end if;
  if not pg_has_role(l,r,'MEMBER') or pg_has_role(l,r,'USAGE') or (select count(*) from pg_auth_members m join pg_roles u on u.oid=m.member where u.rolname=l)<>1 or exists(select 1 from pg_auth_members m join pg_roles u on u.oid=m.member where u.rolname=l and m.admin_option) then raise exception 'Unsafe campaign membership';end if;
  allowed:=case k when 'email' then array['authorize','claim','finish','generation','prepare','ready'] when 'sms' then array['authorize','claim','finish','ready','start'] when 'receipts' then array['record'] else array['read'] end;
  select array_agg(substring(p.proname::text from length('campaign_runtime_'||k||'_')+1) order by p.proname) into actual from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hag_private' and has_function_privilege(r,p.oid,'EXECUTE');
  if actual is distinct from allowed then raise exception 'Unexpected campaign capability: %',k;end if;
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hag_private' and has_function_privilege(l,p.oid,'EXECUTE')) then raise exception 'Direct login execution';end if;
  if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='hag_private' and c.relkind in ('r','p','v','m') and (has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_table_privilege(l,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'Direct private table access';end if;
 end loop;
 if hag_private.campaign_runtime_email_ready() or hag_private.campaign_runtime_sms_ready() or hag_private.campaign_runtime_receipts_record('SM'||repeat('a',32),'+12025550123','delivered',null) then raise exception 'Wrong session accepted';end if;
 if (select count(*) from pg_authid where rolname like 'hag_campaign_%' and not rolcanlogin and rolpassword is null)<>8 then raise exception 'Passwordless campaign role invariant';end if;
 if (select count(*) from pg_roles where rolname like 'hag_campaign_%')<>8 or exists(select 1 from pg_roles where rolname like 'hag_campaign_%' and rolcanlogin) then raise exception 'Campaign role count or login';end if;
 if exists(select 1 from hag_private.campaign_final_send_fence) or exists(select 1 from hag_private.campaign_email_sender_review where reviewed_scope is not null) then raise exception 'Final-send baseline not empty';end if;
 if not exists(select 1 from pg_class c where c.oid='hag_private.campaign_final_send_fence'::regclass and c.relrowsecurity and c.relforcerowsecurity) then raise exception 'Final fence RLS';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where n.nspname='hag_private' and p.proname in ('campaign_final_eligible','campaign_final_authorize','campaign_runtime_broker_read','campaign_runtime_email_authorize','campaign_runtime_sms_authorize') and a.privilege_type='EXECUTE' and (a.grantee=0 or (a.grantee<>p.proowner and a.grantee is distinct from (select oid from pg_roles where rolname=case p.proname when 'campaign_runtime_broker_read' then 'hag_campaign_broker' when 'campaign_runtime_email_authorize' then 'hag_campaign_email' when 'campaign_runtime_sms_authorize' then 'hag_campaign_sms' end)))) then raise exception 'Final send unexpected grant';end if;
 if hag_private.campaign_runtime_broker_read(gen_random_uuid(),0) is not null or hag_private.campaign_runtime_email_authorize(gen_random_uuid(),0,'fixture@example.com','subject','body') or hag_private.campaign_runtime_sms_authorize(gen_random_uuid(),'+12025550123','body') then raise exception 'Wrong session accepted final send';end if;
end $audit$;
select 'PASS: final-send ledger empty, exact four campaign capability pairs, NOLOGIN, no extra grant, wrong-session denial' as result;
rollback;

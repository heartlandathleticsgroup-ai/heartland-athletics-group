begin;
do $audit$
declare k text; r text; l text; actual text[]; allowed text[];
begin
 foreach k in array array['email','sms','receipts'] loop
  r:='hag_campaign_'||k;l:=r||'_login';
  if (select count(*) from pg_roles where rolname in (r,l) and not (rolcanlogin or rolinherit or rolsuper or rolcreatedb or rolcreaterole or rolreplication or rolbypassrls))<>2 then raise exception 'Unsafe campaign identity';end if;
  if not pg_has_role(l,r,'MEMBER') or pg_has_role(l,r,'USAGE') or (select count(*) from pg_auth_members m join pg_roles u on u.oid=m.member where u.rolname=l)<>1 or exists(select 1 from pg_auth_members m join pg_roles u on u.oid=m.member where u.rolname=l and m.admin_option) then raise exception 'Unsafe campaign membership';end if;
  allowed:=case k when 'email' then array['claim','finish','generation','prepare','ready'] when 'sms' then array['claim','finish','ready','start'] else array['record'] end;
  select array_agg(substring(p.proname::text from length('campaign_runtime_'||k||'_')+1) order by p.proname) into actual from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hag_private' and has_function_privilege(r,p.oid,'EXECUTE');
  if actual is distinct from allowed then raise exception 'Unexpected campaign capability: %',k;end if;
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hag_private' and has_function_privilege(l,p.oid,'EXECUTE')) then raise exception 'Direct login execution';end if;
  if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='hag_private' and c.relkind in ('r','p','v','m') and (has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_table_privilege(l,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'Direct private table access';end if;
 end loop;
 if hag_private.campaign_runtime_email_ready() or hag_private.campaign_runtime_sms_ready() or hag_private.campaign_runtime_receipts_record('SM'||repeat('a',32),'+12025550123','delivered',null) then raise exception 'Wrong session accepted';end if;
end $audit$;
set session authorization hag_campaign_email_login;
set local role hag_campaign_email;
do $qa$
begin
 if hag_private.campaign_runtime_email_ready() or hag_private.campaign_runtime_email_claim(gen_random_uuid(),floor(extract(epoch from clock_timestamp()))::bigint) is not null or hag_private.campaign_runtime_email_generation() is not null then raise exception 'Disabled email callable';end if;
 if has_function_privilege(current_user,'hag_private.campaign_runtime_sms_ready()','execute') then raise exception 'Cross lane email';end if;
end $qa$;
reset role;
reset session authorization;
set session authorization hag_campaign_sms_login;
set local role hag_campaign_sms;
do $qa$
begin
 if hag_private.campaign_runtime_sms_ready() or hag_private.campaign_runtime_sms_claim(gen_random_uuid(),floor(extract(epoch from clock_timestamp()))::bigint) is not null then raise exception 'Disabled SMS callable';end if;
 if has_function_privilege(current_user,'hag_private.campaign_runtime_email_ready()','execute') then raise exception 'Cross lane SMS';end if;
end $qa$;
reset role;
reset session authorization;
set session authorization hag_campaign_receipts_login;
set local role hag_campaign_receipts;
do $qa$
begin
 if hag_private.campaign_runtime_receipts_record('SM'||repeat('b',32),'+12025550123','delivered',null) then raise exception 'Unknown receipt accepted';end if;
 if has_function_privilege(current_user,'hag_private.campaign_runtime_sms_claim(uuid,bigint)','execute') then raise exception 'Receipt role dispatch';end if;
end $qa$;
reset role;
reset session authorization;
rollback;
select 'PASS: three dedicated NOLOGIN campaign capability pairs, exact private permissions, session identity, cross-channel denial and disabled worker calls' as result;

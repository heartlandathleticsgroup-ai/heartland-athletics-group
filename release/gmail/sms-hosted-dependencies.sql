-- READ ONLY; verify exact live dependency signatures and baseline grants.
begin read only;
do $check$
declare sig text; p regprocedure; missing text[]:='{}'; bad text[]:='{}';
begin
 foreach sig in array array[
 'gmail_admin_proof()','admin_session_state()','sport_initial(uuid,text[],text[],boolean,boolean,text)',
 'sport_email_signup(uuid,text,boolean,text,text[],text[],boolean,text,text,text)',
 'sport_edit(text,text[],text[],boolean,boolean,text)','sport_suppression_withdraw()',
 'sport_sms_signup(uuid,text,boolean,text,text[],text[],boolean,text)','sport_sms_confirm(text)',
 'sport_selection_valid(text[],text[])','sport_wording(text)','sport_target_valid(text,text,text)',
 'sport_audience(text,text,text)','sport_audience_union(jsonb,text)','sport_plan_review(uuid,jsonb,text)',
 'sport_admin(text,text,text,boolean,text,text)','sport_admin_drafts(text,uuid,bigint,text,text,jsonb,text)',
 'sport_manage(text)','sport_public_catalog()','subscription_allow(text,text,integer,integer)',
 'subscription_destination_valid(text,text)','subscription_issue_budget(text,text)',
 'subscription_email_opt_in_welcome(uuid,text,boolean,text,text[],boolean,text,text,text)',
 'subscription_request(text,boolean,text,text,text[],boolean,text)','subscription_redeem(text,text)',
 'subscription_take(text,text)','subscription_edit(text,text[],text[],boolean,boolean,text)'
 ] loop
  p:=to_regprocedure('hag_private.'||sig);
  if p is null then missing:=array_append(missing,sig);
  elsif has_function_privilege('anon',p,'EXECUTE') then bad:=array_append(bad,sig);
  end if;
 end loop;
 if cardinality(missing)>0 then raise exception 'Missing signatures: %',missing;end if;
 if cardinality(bad)>0 then raise exception 'Unexpected anonymous grant: %',bad;end if;
 if not has_function_privilege('hag_subscription_runtime','hag_private.sport_email_signup(uuid,text,boolean,text,text[],text[],boolean,text,text,text)','execute')
 or not has_function_privilege('hag_subscription_runtime','hag_private.sport_edit(text,text[],text[],boolean,boolean,text)','execute')
 or has_function_privilege('hag_subscription_runtime','hag_private.sport_sms_signup(uuid,text,boolean,text,text[],text[],boolean,text)','execute')
 or has_function_privilege('hag_subscription_runtime','hag_private.subscription_email_opt_in_welcome(uuid,text,boolean,text,text[],boolean,text,text,text)','execute')
 or has_function_privilege('hag_subscription_runtime','hag_private.subscription_edit(text,text[],text[],boolean,boolean,text)','execute')
 then raise exception 'Unexpected gateway grants';end if;
 if exists(select 1 from pg_roles where rolname in ('hag_sms_intake_login','hag_sms_inbound_login','hag_sms_receipts_login','hag_sms_dispatch_login')) then raise exception 'SMS login role collision';end if;
 if to_regprocedure('hag_private.manual_email_optout(text)') is not null or to_regprocedure('public.hag_manual_email_optout(text)') is not null then raise exception 'Manual email opt-out already present; reconcile separately';end if;
 if not has_function_privilege('authenticated','public.hag_sport_admin(text,text,text,boolean,text,text)','execute') or has_function_privilege('anon','public.hag_sport_admin(text,text,text,boolean,text,text)','execute') then raise exception 'Unexpected admin RPC grant';end if;
end $check$;
select 'PASS: exact baseline function signatures, anonymous denial, gateway isolation, no SMS login collisions; manual email opt-out migration required' as result;
rollback;

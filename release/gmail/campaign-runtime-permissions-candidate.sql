-- REVIEW ONLY: separate runtime permission candidate; never rerun either installed migration.
-- No passwords, LOGIN, provider calls, schedule, or gate changes. Dedicated fixed-channel capabilities.
begin;
create role hag_campaign_email nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role hag_campaign_email_login nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant hag_campaign_email to hag_campaign_email_login;
grant usage on schema hag_private to hag_campaign_email;
create role hag_campaign_sms nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role hag_campaign_sms_login nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant hag_campaign_sms to hag_campaign_sms_login;
grant usage on schema hag_private to hag_campaign_sms;
create role hag_campaign_receipts nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role hag_campaign_receipts_login nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant hag_campaign_receipts to hag_campaign_receipts_login;
grant usage on schema hag_private to hag_campaign_receipts;
create function hag_private.campaign_runtime_email_ready() returns boolean
language plpgsql security definer set search_path='' as $$
begin
 if session_user<>'hag_campaign_email_login' or not pg_catalog.pg_has_role(session_user,'hag_campaign_email','MEMBER') then return false;end if;
 return hag_private.campaign_channel_ready('email');
end$$;
revoke all on function hag_private.campaign_runtime_email_ready() from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
grant execute on function hag_private.campaign_runtime_email_ready() to hag_campaign_email;
create function hag_private.campaign_runtime_email_claim(p_nonce uuid,p_epoch bigint) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 if session_user<>'hag_campaign_email_login' or not pg_catalog.pg_has_role(session_user,'hag_campaign_email','MEMBER') then return null;end if;
 return hag_private.campaign_signed_claim('email',p_nonce,p_epoch);
end$$;
revoke all on function hag_private.campaign_runtime_email_claim(uuid,bigint) from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
grant execute on function hag_private.campaign_runtime_email_claim(uuid,bigint) to hag_campaign_email;
create function hag_private.campaign_runtime_email_generation() returns bigint
language plpgsql security definer set search_path='' as $$
begin
 if session_user<>'hag_campaign_email_login' or not pg_catalog.pg_has_role(session_user,'hag_campaign_email','MEMBER') then return null;end if;
 return hag_private.campaign_email_generation();
end$$;
revoke all on function hag_private.campaign_runtime_email_generation() from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
grant execute on function hag_private.campaign_runtime_email_generation() to hag_campaign_email;
create function hag_private.campaign_runtime_email_prepare(p_ticket uuid,p_review uuid,p_revision bigint,p_method uuid,p_destination text,p_generation bigint) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 if session_user<>'hag_campaign_email_login' or not pg_catalog.pg_has_role(session_user,'hag_campaign_email','MEMBER') then return null;end if;
 return hag_private.campaign_prepare_email(p_ticket,p_review,p_revision,p_method,p_destination,p_generation);
end$$;
revoke all on function hag_private.campaign_runtime_email_prepare(uuid,uuid,bigint,uuid,text,bigint) from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
grant execute on function hag_private.campaign_runtime_email_prepare(uuid,uuid,bigint,uuid,text,bigint) to hag_campaign_email;
create function hag_private.campaign_runtime_email_finish(p_ticket uuid,p_outcome text,p_receipt text) returns boolean
language plpgsql security definer set search_path='' as $$
begin
 if session_user<>'hag_campaign_email_login' or not pg_catalog.pg_has_role(session_user,'hag_campaign_email','MEMBER') then return false;end if;
 return hag_private.campaign_finish_provider(p_ticket,'email',p_outcome,p_receipt);
end$$;
revoke all on function hag_private.campaign_runtime_email_finish(uuid,text,text) from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
grant execute on function hag_private.campaign_runtime_email_finish(uuid,text,text) to hag_campaign_email;
create function hag_private.campaign_runtime_sms_ready() returns boolean
language plpgsql security definer set search_path='' as $$
begin
 if session_user<>'hag_campaign_sms_login' or not pg_catalog.pg_has_role(session_user,'hag_campaign_sms','MEMBER') then return false;end if;
 return hag_private.campaign_channel_ready('sms');
end$$;
revoke all on function hag_private.campaign_runtime_sms_ready() from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
grant execute on function hag_private.campaign_runtime_sms_ready() to hag_campaign_sms;
create function hag_private.campaign_runtime_sms_claim(p_nonce uuid,p_epoch bigint) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 if session_user<>'hag_campaign_sms_login' or not pg_catalog.pg_has_role(session_user,'hag_campaign_sms','MEMBER') then return null;end if;
 return hag_private.campaign_signed_claim('sms',p_nonce,p_epoch);
end$$;
revoke all on function hag_private.campaign_runtime_sms_claim(uuid,bigint) from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
grant execute on function hag_private.campaign_runtime_sms_claim(uuid,bigint) to hag_campaign_sms;
create function hag_private.campaign_runtime_sms_start(p_ticket uuid,p_review uuid,p_revision bigint,p_method uuid,p_destination text,p_rendered text) returns boolean
language plpgsql security definer set search_path='' as $$
begin
 if session_user<>'hag_campaign_sms_login' or not pg_catalog.pg_has_role(session_user,'hag_campaign_sms','MEMBER') then return false;end if;
 return hag_private.campaign_start_rendered(p_ticket,p_review,p_revision,p_method,'sms',p_destination,p_rendered,null);
end$$;
revoke all on function hag_private.campaign_runtime_sms_start(uuid,uuid,bigint,uuid,text,text) from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
grant execute on function hag_private.campaign_runtime_sms_start(uuid,uuid,bigint,uuid,text,text) to hag_campaign_sms;
create function hag_private.campaign_runtime_sms_finish(p_ticket uuid,p_outcome text,p_receipt text) returns boolean
language plpgsql security definer set search_path='' as $$
begin
 if session_user<>'hag_campaign_sms_login' or not pg_catalog.pg_has_role(session_user,'hag_campaign_sms','MEMBER') then return false;end if;
 return hag_private.campaign_finish_provider(p_ticket,'sms',p_outcome,p_receipt);
end$$;
revoke all on function hag_private.campaign_runtime_sms_finish(uuid,text,text) from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
grant execute on function hag_private.campaign_runtime_sms_finish(uuid,text,text) to hag_campaign_sms;
create function hag_private.campaign_runtime_receipts_record(p_sid text,p_dest text,p_status text,p_error text) returns boolean
language plpgsql security definer set search_path='' as $$
begin
 if session_user<>'hag_campaign_receipts_login' or not pg_catalog.pg_has_role(session_user,'hag_campaign_receipts','MEMBER') then return false;end if;
 return hag_private.campaign_receive_receipt(p_sid,p_dest,p_status,p_error);
end$$;
revoke all on function hag_private.campaign_runtime_receipts_record(text,text,text,text) from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
grant execute on function hag_private.campaign_runtime_receipts_record(text,text,text,text) to hag_campaign_receipts;
commit;

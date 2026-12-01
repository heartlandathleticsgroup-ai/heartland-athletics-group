begin;
-- Non-sending acceptance only. No raw proof or credential is persisted.
create table hag_private.email_campaign_identity_probe (
 singleton boolean primary key default true check(singleton),
 nonce uuid not null,proof_hash bytea,issued_at timestamptz not null,expires_at timestamptz not null,
 email_verified_at timestamptz,broker_verified_at timestamptz,
 check(expires_at>issued_at and expires_at<=issued_at+interval '3 minutes')
);
alter table hag_private.email_campaign_identity_probe enable row level security;
revoke all on hag_private.email_campaign_identity_probe from public,anon,authenticated,service_role,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts,hag_gmail_dispatch,hag_subscription_runtime;
create function hag_private.email_campaign_identity_probe_locked() returns boolean
language sql stable set search_path='' as $$
 select exists(select 1 from hag_private.email_campaign_execution_gate where singleton and not enabled)
 and not exists(select 1 from hag_private.campaign_channel_gate where enabled or provider_reviewed or daily_units<>0 or monthly_units<>0)
 and not exists(select 1 from hag_private.email_campaign_execution_permit)
 and not exists(select 1 from hag_private.campaign_send_authorization)
 and not exists(select 1 from hag_private.campaign_delivery_queue)
$$;
revoke all on function hag_private.email_campaign_identity_probe_locked() from public,anon,authenticated,service_role,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts,hag_gmail_dispatch,hag_subscription_runtime;
create function hag_private.email_campaign_identity_probe_redeem(p_nonce uuid,p_proof text) returns boolean
language plpgsql security definer set search_path='' as $$
begin
 if session_user<>'hag_campaign_email_login' or not pg_catalog.pg_has_role(session_user,'hag_campaign_email','MEMBER') or not hag_private.email_campaign_identity_probe_locked() then return false;end if;
 if p_nonce is null or p_proof is null or p_proof !~ '^[a-f0-9]{64}$' then return false;end if;
 update hag_private.email_campaign_identity_probe set proof_hash=null,email_verified_at=clock_timestamp()
 where singleton and nonce=p_nonce and expires_at>clock_timestamp() and proof_hash=extensions.digest(p_proof,'sha256') and email_verified_at is null;
 return found;
end $$;
create function hag_private.email_campaign_identity_probe_complete(p_nonce uuid) returns boolean
language plpgsql security definer set search_path='' as $$
begin
 if session_user<>'hag_campaign_broker_login' or not pg_catalog.pg_has_role(session_user,'hag_campaign_broker','MEMBER') or not hag_private.email_campaign_identity_probe_locked() then return false;end if;
 update hag_private.email_campaign_identity_probe set broker_verified_at=clock_timestamp()
 where singleton and nonce=p_nonce and expires_at>clock_timestamp() and proof_hash is null and email_verified_at is not null and broker_verified_at is null;
 return found;
end $$;
revoke all on function hag_private.email_campaign_identity_probe_redeem(uuid,text),hag_private.email_campaign_identity_probe_complete(uuid) from public,anon,authenticated,service_role,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts,hag_gmail_dispatch,hag_subscription_runtime;
grant execute on function hag_private.email_campaign_identity_probe_redeem(uuid,text) to hag_campaign_email;
grant execute on function hag_private.email_campaign_identity_probe_complete(uuid) to hag_campaign_broker;
commit;

-- REVIEW ONLY. Do not apply to production. Fixed inbound identity lane.
begin;
create table hag_private.sms_identity_admission(
 id uuid primary key,
 singleton boolean not null default true unique check(singleton),
 user_id uuid not null,
 session_id uuid not null,
 issued_at timestamptz not null default clock_timestamp(),
 expires_at timestamptz not null,
 consumed_at timestamptz,
 revoked_at timestamptz,
 check(expires_at>issued_at and expires_at<=issued_at+interval '2 minutes')
);
alter table hag_private.sms_identity_admission enable row level security;
revoke all on hag_private.sms_identity_admission from public,anon,authenticated,service_role;
-- No issue RPC, no automatic renewal, no reset/delete/retry of consumed rows.
-- Owner explicitly issues one ticket after separate approval and preflight.
create function hag_private.consume_sms_identity_admission(p_ticket uuid)
returns boolean language plpgsql security definer set search_path='' as $admit$
declare t hag_private.sms_identity_admission; sid text:=auth.jwt()->>'session_id'; uid uuid:=auth.uid();
begin
 if p_ticket is null or uid is null or sid is null or sid !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
 or hag_private.admin_session_state() is distinct from 'authorized' then return false;end if;
 select * into t from hag_private.sms_identity_admission where id=p_ticket for update;
 if not found or t.user_id<>uid or t.session_id<>sid::uuid or t.consumed_at is not null or t.revoked_at is not null
 or t.issued_at>clock_timestamp() or t.expires_at<=clock_timestamp()+interval '12 seconds' then return false;end if;
 if not exists(select 1 from hag_private.sms_enrollment_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_release_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled and not provider_reviewed)
 or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)
 or not exists(select 1 from pg_catalog.pg_roles where rolname='hag_sms_inbound_login' and rolcanlogin and rolvaliduntil>clock_timestamp()+interval '12 seconds' and rolvaliduntil<=clock_timestamp()+interval '2 minutes')
 or (select count(*) from pg_catalog.pg_roles where rolname in ('hag_sms_receipts_login','hag_sms_intake_login','hag_sms_dispatch_login') and not rolcanlogin and rolvaliduntil='2000-01-01 UTC'::timestamptz)<>3
 or exists(select 1 from pg_catalog.pg_stat_activity where usename in ('hag_sms_inbound_login','hag_sms_receipts_login','hag_sms_intake_login','hag_sms_dispatch_login')) then return false;end if;
 -- Recheck current staff/session/MFA after the row lock.
 if hag_private.admin_session_state() is distinct from 'authorized' then return false;end if;
 update hag_private.sms_identity_admission set consumed_at=clock_timestamp() where id=p_ticket and consumed_at is null and revoked_at is null and expires_at>clock_timestamp()+interval '12 seconds';
 return found;
end$admit$;
revoke all on function hag_private.consume_sms_identity_admission(uuid) from public,anon,authenticated,service_role;
create function public.hag_sms_identity_consume(p_ticket uuid)
returns boolean language sql security invoker set search_path='' as $rpc$
 select hag_private.consume_sms_identity_admission(p_ticket)
$rpc$;
revoke all on function public.hag_sms_identity_consume(uuid) from public,anon,authenticated,service_role;
-- Deliberately no runtime grant. Future separately authorized grants only to
-- authenticated for these two exact functions, after owner reviews ACL.
commit;

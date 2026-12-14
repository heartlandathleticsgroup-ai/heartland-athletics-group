-- Candidate only: no production installation or activation.
-- Read-only aggregate snapshot; no provider credentials, identities or mutation.
begin;
create function hag_private.sms_admin_readiness()
returns jsonb language plpgsql stable security definer set search_path to ''
as $$
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated' or hag_private.gmail_admin_proof() is null then
   raise exception 'Access unavailable' using errcode='42501';
 end if;
 return jsonb_build_object(
 'ok',true,'freshAdmin',true,
 'intake',coalesce((select intake_enabled from hag_private.sms_fixed_rpc_gate where singleton),false),
 'enrollment',coalesce((select enabled from hag_private.sms_enrollment_gate where singleton),false),
 'cycle',coalesce((select enabled from hag_private.sms_cycle_gate where singleton),false),
 'release',coalesce((select enabled from hag_private.sms_release_gate where singleton),false),
 'practical',coalesce((select enabled from hag_private.sms_practical_gate where singleton),false),
 'machine',coalesce((select machine_enabled from hag_private.sms_fixed_rpc_gate where singleton),false),
 'ack',coalesce((select enabled from hag_private.sms_native_machine_lanes where lane='ack'),false),
 'campaign',coalesce((select enabled from hag_private.sms_native_machine_lanes where lane='campaign'),false),
 'inbound',coalesce((select enabled from hag_private.sms_native_machine_lanes where lane='inbound'),false),
 'receipts',coalesce((select enabled from hag_private.sms_native_machine_lanes where lane='receipts'),false),
 'campaignEnabled',coalesce((select enabled from hag_private.campaign_channel_gate where channel='sms'),false),
 'campaignProviderReviewed',coalesce((select provider_reviewed from hag_private.campaign_channel_gate where channel='sms'),false),
 'dailySegments',coalesce((select daily_segments from hag_private.sms_budget_limits where singleton),0),
 'monthlySegments',coalesce((select monthly_segments from hag_private.sms_budget_limits where singleton),0),
 'recentTimezones',(select count(*) from hag_private.sms_recipient_timezone where verified_by is not null and verified_at<=now() and verified_at>now()-interval '30 days'),
 'reviewedPolicies',(select count(*) from hag_private.sms_jurisdiction_policy where review_expires_at>now()),
 'confirmedCycles',(select count(*) from hag_private.sms_consent_cycles where confirmed_at is not null),
 'legacyPending',(select count(*) from hag_private.sms_confirmation_outbox where state='pending'),
 'cyclePending',(select count(*) from hag_private.sms_cycle_ack where state='pending'),
 'attempts',(select count(*) from hag_private.sms_practical_attempts));
end $$;
create function public.hag_sms_admin_readiness()
returns jsonb language sql stable security invoker set search_path to ''
as $$ select hag_private.sms_admin_readiness() $$;
revoke all on function hag_private.sms_admin_readiness(),public.hag_sms_admin_readiness() from public,anon,authenticated;
grant execute on function hag_private.sms_admin_readiness(),public.hag_sms_admin_readiness() to authenticated;
commit;

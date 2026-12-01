begin;
-- Fixed aggregate-only projection for an already-authorized administrator.
-- No recipient identifiers, tokens, credential content, provider errors, or mutation.
create function hag_private.admin_email_overview() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare r jsonb;
begin
 if auth.uid() is null or hag_private.admin_session_state() is distinct from 'authorized' then
  raise exception 'Access denied' using errcode='42501';
 end if;
 select jsonb_build_object(
  'version',1,
  'connected',coalesce((select credential is not null from hag_private.gmail_connection where singleton),false),
  'deliveryEnabled',coalesce((select enabled from hag_private.gmail_connection where singleton),false),
  'schedulerHealthy',hag_private.gmail_native_ready(),
  'lastHeartbeat',(select last_completed_at from hag_private.gmail_native_schedule where singleton),
  'activeEmailContacts',(select count(*) from hag_private.sport_preferences p join hag_private.hag_contact_methods m on m.id=p.method_id and m.channel='email' where p.channel='email' and p.status='active' and cardinality(p.update_types)>0 and exists(select 1 from hag_private.hag_subscriptions s where s.contact_method_id=p.method_id and s.channel='email' and s.status='active') and not exists(select 1 from hag_private.hag_suppressions x where x.contact_method_id=p.method_id and x.active)),
  'pending',(select count(*) from hag_private.subscription_email_outbox where state in ('queued','retry','leased')),
  'expiredPending',(select count(*) from hag_private.subscription_email_outbox where state in ('queued','retry','leased') and deadline<=statement_timestamp()),
  'accepted',(select count(*) from hag_private.subscription_email_outbox where state='accepted'),
  'reviewRequired',(select count(*) from hag_private.gmail_dispatch_receipt where outcome='ambiguous-hold-no-resend' and reviewed_at is null),
  'dailyLimit',(select daily from hag_private.subscription_email_limits where singleton),
  'monthlyLimit',(select monthly from hag_private.subscription_email_limits where singleton),
  'dailyReserved',coalesce((select reserved from hag_private.subscription_email_quota where period='day' and bucket=(statement_timestamp() at time zone 'UTC')::date),0),
  'monthlyReserved',coalesce((select reserved from hag_private.subscription_email_quota where period='month' and bucket=date_trunc('month',statement_timestamp() at time zone 'UTC')::date),0),
  'campaignEnabled',coalesce((select enabled from hag_private.campaign_channel_gate where channel='email'),false),
  'smsEnabled',coalesce((select enabled from hag_private.sms_release_gate where singleton),false)
 ) into r;
 return r;
end $$;
revoke all on function hag_private.admin_email_overview() from public,anon,authenticated,service_role;
grant execute on function hag_private.admin_email_overview() to authenticated;
create function public.hag_admin_email_overview() returns jsonb
language sql stable security invoker set search_path='' as $$
 select hag_private.admin_email_overview()
$$;
revoke all on function public.hag_admin_email_overview() from public,anon,authenticated,service_role;
grant execute on function public.hag_admin_email_overview() to authenticated;
commit;

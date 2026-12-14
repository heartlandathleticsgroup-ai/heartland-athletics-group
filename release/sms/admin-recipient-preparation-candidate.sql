-- Candidate: read-only preparation from PR 88's reviewed owner re-consent predicate.
-- Never invoke staging, timezone writes, policy writes, send workers or gate updates.
begin;
create function hag_private.sms_admin_recipient_preparation()
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare proof jsonb; matches bigint; tz bigint; policy_ok boolean;
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated' or auth.uid() is null then raise exception 'Access unavailable' using errcode='42501';end if;
 proof:=hag_private.gmail_admin_proof();
 if proof is null or proof->>'actor' is distinct from auth.uid()::text then raise exception 'Access unavailable' using errcode='42501';end if;
 select count(*) into matches from hag_private.sms_invalid_join_review_audit a
 join hag_private.sms_review_queue q on q.message_sid=a.message_sid and q.resolved_at is not null
 join hag_private.hag_contact_methods m on m.id=a.method_id and m.channel='sms' 
 join hag_private.sport_preferences p on p.method_id=m.id and p.status='withdrawn' and p.revision=a.revision
 join hag_private.sms_provider_blocks b on b.destination=m.destination and b.blocked_at=a.blocked_at and b.provider_unblocked_at=a.unblocked_at
 where a.actor=auth.uid() and (select count(*) from hag_private.sms_invalid_join_review_audit a0 where a0.actor=auth.uid())=1 and a.decision='invalid-join-not-opt-out'
 and m.verified_at is not null and a.unblocked_at<=clock_timestamp()
 and exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.reason='stop' and s.active)
 and not exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.reason<>'stop' and s.active)
 and not exists(select 1 from hag_private.hag_subscriptions s where s.contact_method_id=m.id and s.status<>'withdrawn')
 and not exists(select 1 from hag_private.sms_review_queue u join hag_private.sms_provider_events e on e.message_sid=u.message_sid where e.destination=m.destination and u.resolved_at is null)
 and not exists(select 1 from hag_private.sms_join_pending j where j.destination=m.destination)
 and not exists(select 1 from hag_private.sms_consent_cycles c where c.method_id=m.id and c.revision=p.revision and c.confirmed_at is null and c.expires_at>clock_timestamp())
 and not exists(select 1 from hag_private.sms_confirmation_outbox x where x.method_id=m.id and x.state in ('queued','reserved','started','held'))
 and not exists(select 1 from hag_private.sms_cycle_ack x where x.method_id=m.id and x.state in ('queued','reserved','started','held'))
 and not exists(select 1 from hag_private.campaign_delivery_queue x where x.method_id=m.id and x.channel='sms' and x.state in ('queued','reserved','started','held'));
 -- Descriptive counts only. Not a consent, eligibility token, or authorization.
 select count(distinct m.id) into tz from hag_private.hag_contact_methods m
 join hag_private.sport_preferences p on p.method_id=m.id and p.status='active'
 join hag_private.sms_invalid_join_review_audit a on a.method_id=m.id and a.actor=auth.uid()
 where m.channel='sms' and m.verified_at is not null
 and not exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.active)
 and not exists(select 1 from hag_private.sms_provider_blocks b where b.destination=m.destination);
 select exists(select 1 from hag_private.sms_jurisdiction_policy j where j.jurisdiction='IL' and j.opens_at=time '09:00' and j.closes_at=time '19:00' and j.allowed_weekdays @> array[1,2,3,4,5,6,7] and j.allowed_weekdays <@ array[1,2,3,4,5,6,7] and j.review_expires_at>now()) into policy_ok;
 return jsonb_build_object('ok',true,'freshAdmin',true,'reviewMatches',matches,'timezonePrerequisites',tz,'currentIllinoisPolicyMatches',policy_ok,'stagingAvailable',false,'sendAuthorized',false);
end $$;
create function public.hag_sms_admin_recipient_preparation()
returns jsonb language sql stable security invoker set search_path=''
as $$ select hag_private.sms_admin_recipient_preparation() $$;
revoke all on function hag_private.sms_admin_recipient_preparation(),public.hag_sms_admin_recipient_preparation() from public,anon,authenticated,service_role;
grant execute on function hag_private.sms_admin_recipient_preparation(),public.hag_sms_admin_recipient_preparation() to authenticated;
commit;

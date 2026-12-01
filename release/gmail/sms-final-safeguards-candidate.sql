-- Review only: no schedule, credentials, login, provider calls or activation.
-- Conservative H.A.G. send window: 08:00 <= recipient local time < 19:00.
-- Unknown or unverified recipient location is ineligible. Never infer from area code.
begin;
create table hag_private.sms_recipient_timezone(
 method_id uuid primary key references hag_private.hag_contact_methods(id),
 zone text not null check(zone in ('America/New_York','America/Chicago','America/Denver','America/Los_Angeles','America/Phoenix','America/Anchorage','America/Adak','Pacific/Honolulu','America/Puerto_Rico','America/Indiana/Indianapolis','Pacific/Guam','Pacific/Pago_Pago')),
 verified_at timestamptz not null
);
create table hag_private.sms_worker_nonces(
 nonce uuid primary key, issued_at timestamptz not null, consumed_at timestamptz not null default clock_timestamp()
);
alter table hag_private.sms_review_queue add column redacted_at timestamptz;
alter table hag_private.sms_recipient_timezone enable row level security;
alter table hag_private.sms_recipient_timezone force row level security;
alter table hag_private.sms_worker_nonces enable row level security;
alter table hag_private.sms_worker_nonces force row level security;
revoke all on hag_private.sms_recipient_timezone,hag_private.sms_worker_nonces from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_dispatch,hag_gmail_control,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
create function hag_private.sms_quiet_allowed(p_method uuid,p_at timestamptz)
returns boolean language sql stable security invoker set search_path='' as $$
 select coalesce((select (p_at at time zone z.zone)::time >= time '08:00'
 and (p_at at time zone z.zone)::time < time '19:00'
 from hag_private.sms_recipient_timezone z join hag_private.hag_contact_methods c on c.id=z.method_id
 where z.method_id=p_method and c.channel='sms' and z.verified_at<=p_at and z.verified_at>p_at-interval '30 days'),false)
$$;
create function hag_private.sms_worker_claim(p_nonce uuid,p_epoch bigint)
returns jsonb language plpgsql security definer set search_path='' as $$
declare issued timestamptz; j hag_private.sms_confirmation_outbox; d text;
begin
 if p_nonce is null or p_epoch is null or p_epoch not between 1000000000 and 9999999999 then return null;end if;
 issued:=to_timestamp(p_epoch);
 if issued>clock_timestamp()+interval '5 seconds' or issued<clock_timestamp()-interval '60 seconds' then return null;end if;
 if not exists(select 1 from hag_private.sms_release_gate where singleton and enabled) then return null;end if;
 insert into hag_private.sms_worker_nonces(nonce,issued_at) values(p_nonce,issued) on conflict do nothing;
 if not found then return null;end if;
 if not hag_private.subscription_allow('sms-ack-minute','all',1,1) then return null;end if;
 select q.* into j from hag_private.sms_confirmation_outbox q
 join hag_private.hag_contact_methods m on m.id=q.method_id
 join hag_private.sport_preferences p on p.method_id=m.id
 where q.state='queued' and q.expires_at>clock_timestamp() and m.channel='sms' and m.verified_at is not null and p.status='active'
 and hag_private.sms_quiet_allowed(m.id,clock_timestamp())
 and not exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.active)
 and not exists(select 1 from hag_private.sms_provider_blocks b where b.destination=m.destination)
 order by q.created_at limit 1 for update of q skip locked;
 if j.method_id is null then return null;end if;
 select destination into d from hag_private.hag_contact_methods where id=j.method_id;
 update hag_private.sms_confirmation_outbox set state='reserved',ticket=gen_random_uuid(),reserved_at=clock_timestamp() where method_id=j.method_id returning * into j;
 return jsonb_build_object('ticket',j.ticket,'destination',d);
end$$;
create function hag_private.sms_quiet_start(p_ticket uuid)
returns boolean language plpgsql security definer set search_path='' as $$
declare m uuid; d text;
begin
 select q.method_id,c.destination into m,d from hag_private.sms_confirmation_outbox q join hag_private.hag_contact_methods c on c.id=q.method_id where q.ticket=p_ticket;
 if m is null then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||d,0));
 if not hag_private.sms_quiet_allowed(m,clock_timestamp()) then return false;end if;
 -- Existing atomic consent, expiry and budget fence remains authoritative.
 return hag_private.sms_ack_start(p_ticket);
end$$;
-- Bounded maintenance: never delete consent, suppression, provider replay IDs,
-- delivery receipts, budget reservations or held/ambiguous send evidence.
-- Expired joins contain names and phone numbers. Reply text is redacted after
-- 30 days, including unresolved replies, but review/suppression state persists.
create function hag_private.sms_privacy_maintenance()
returns jsonb language plpgsql security definer set search_path='' as $$
declare joins int; replies int; nonces int; stale int;
begin
 delete from hag_private.sms_join_pending where request_id in
 (select request_id from hag_private.sms_join_pending where expires_at<=clock_timestamp() order by expires_at limit 200 for update skip locked);
 get diagnostics joins=row_count;
 update hag_private.sms_review_queue set reply_text='',redacted_at=clock_timestamp() where message_sid in
 (select message_sid from hag_private.sms_review_queue where redacted_at is null and created_at<clock_timestamp()-interval '30 days' order by created_at limit 200 for update skip locked);
 get diagnostics replies=row_count;
 delete from hag_private.sms_worker_nonces where nonce in
 (select nonce from hag_private.sms_worker_nonces where consumed_at<clock_timestamp()-interval '24 hours' order by consumed_at limit 200 for update skip locked);
 get diagnostics nonces=row_count;
 update hag_private.sms_confirmation_outbox set state=case when started_at is not null then 'held' else 'cancelled' end,finished_at=clock_timestamp() where method_id in
 (select method_id from hag_private.sms_confirmation_outbox where state in ('queued','reserved') and expires_at<=clock_timestamp() order by expires_at limit 200 for update skip locked);
 get diagnostics stale=row_count;
 return jsonb_build_object('expiredJoins',joins,'redactedReplies',replies,'expiredNonces',nonces,'expiredAttempts',stale);
end$$;
revoke all on function hag_private.sms_quiet_allowed(uuid,timestamptz),hag_private.sms_worker_claim(uuid,bigint),hag_private.sms_quiet_start(uuid),hag_private.sms_privacy_maintenance() from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_dispatch,hag_gmail_control,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
revoke execute on function hag_private.sms_ack_claim(),hag_private.sms_ack_start(uuid) from hag_sms_dispatch;
grant execute on function hag_private.sms_worker_claim(uuid,bigint),hag_private.sms_quiet_start(uuid) to hag_sms_dispatch;
-- No grants for timezone provisioning or maintenance, no jobs, no live runtime.
commit;

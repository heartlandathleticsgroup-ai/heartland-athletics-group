-- Review-only, explicit single owner notification after successful private intake.
-- Never run for an ambiguous submission, a held/accepted notification, or public operation.
-- Does not enable or register the scheduler. After the observed outcome, run containment-review.sql.
begin;
set local lock_timeout='2s';
do $pilot$
declare r bigint;
begin
 perform 1 from hag_private.native_inquiry_dispatch_gate where singleton and not enabled for update;
 if not found then raise exception 'Pilot dispatch gate not closed';end if;
 perform 1 from hag_private.native_inquiry_gate where singleton and enabled and not public_enabled and pilot_request is not null and pilot_expires_at>clock_timestamp()+interval '2 minutes' for update;
 if not found or not exists(select 1 from hag_private.native_inquiry_scheduler_gate where singleton and not enabled)
 or exists(select 1 from cron.job where jobname like 'hag-inquiry-%')
 or exists(select 1 from hag_private.native_inquiry_credential_slot)
 or exists(select 1 from hag_private.native_inquiry_wake_slot)
 or (select count(*) from hag_private.native_inquiry_machine_lanes where enabled)<>3
 or (select count(*) from hag_private.native_inquiry_notification)<>1
 or (select count(*) from hag_private.native_inquiry_notification n join hag_private.hag_inquiries i on i.id=n.inquiry_id where n.state='queued' and n.created_at>clock_timestamp()-interval '15 minutes' and hag_private.native_inquiry_scope_allows(i.request_id,i.contact_email))<>1
 or not exists(select 1 from hag_private.gmail_connection c join hag_private.gmail_sender_review s on s.generation=c.generation where c.singleton and c.enabled and c.credential is not null and s.sender='no-reply@heartlandathleticsgroup.com')
 or not hag_private.gmail_scheduler_capacity()
 then raise exception 'Pilot dispatch preconditions failed';end if;
 update hag_private.native_inquiry_dispatch_gate set enabled=true where singleton;
 if not hag_private.native_inquiry_issue_wake() then raise exception 'Pilot wake unavailable';end if;
 select net.http_post(url:='https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-inquiry-worker',body:='{}'::jsonb,headers:='{"Content-Type":"application/json"}'::jsonb,timeout_milliseconds:=15000) into r;
 if r is null then raise exception 'Pilot wake not queued';end if;
end
$pilot$;
commit;
-- Observe only aggregate queue state and the actual owner's inbox; do not repeat this script on uncertainty.

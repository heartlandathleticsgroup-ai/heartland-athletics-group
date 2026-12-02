-- Read-only owner-operated baseline. No identity or message columns in the result.
-- Do not publish outputs in a public repository; do not infer unique new subscribers from consent events.
with bounds as (
 select (date_trunc('day', statement_timestamp() at time zone 'America/Chicago') at time zone 'America/Chicago') as finish,
 ((date_trunc('day', statement_timestamp() at time zone 'America/Chicago')-interval '28 days') at time zone 'America/Chicago') as start,
 ((date_trunc('day', statement_timestamp() at time zone 'America/Chicago')-interval '56 days') at time zone 'America/Chicago') as prior
)
select b.start,b.finish,b.prior,
(select count(*) from hag_private.sport_preferences p join hag_private.hag_contact_methods m on m.id=p.method_id and m.channel='email'
 where p.channel='email' and p.status='active' and cardinality(p.update_types)>0
 and exists(select 1 from hag_private.hag_subscriptions s where s.contact_method_id=p.method_id and s.channel='email' and s.status='active')
 and not exists(select 1 from hag_private.hag_suppressions x where x.contact_method_id=p.method_id and x.active)) as active_email_methods_snapshot,
(select count(*) from hag_private.hag_inquiries i where i.created_at>=b.start and i.created_at<b.finish) as stored_inquiries_current,
(select count(*) from hag_private.hag_inquiries i where i.created_at>=b.prior and i.created_at<b.start) as stored_inquiries_prior,
(select count(*) from hag_private.sport_consent_events e where e.channel='email' and e.event_kind='requested' and e.occurred_at>=b.start and e.occurred_at<b.finish) as sport_email_request_events_current,
(select count(*) from hag_private.sport_consent_events e where e.channel='email' and e.event_kind='requested' and e.occurred_at>=b.prior and e.occurred_at<b.start) as sport_email_request_events_prior
from bounds b;

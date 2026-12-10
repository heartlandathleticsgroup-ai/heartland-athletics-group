-- Review only. Reproduce relevant hosted constraints without production records.
-- Run only after the earlier rollback-based synthetic suites and before the
-- independent committed disposable concurrency test. No production migration.
begin;
alter table hag_private.hag_contact_methods add constraint review_method_channel_unique unique(id,channel);
alter table hag_private.hag_contact_methods alter column contact_id set not null;
alter table hag_private.hag_subscriptions alter column channel set not null,alter column topic_code set not null;
alter table hag_private.hag_subscriptions drop column topic_purpose;
alter table hag_private.hag_subscriptions add column topic_purpose text generated always as ('subscription'::text) stored;
alter table hag_private.hag_subscriptions add constraint review_subscription_channel_unique unique(id,channel);
alter table hag_private.hag_subscriptions add column confirmation_event_kind text generated always as ('confirmed'::text) stored;
alter table hag_private.hag_subscriptions add constraint review_subscription_method_fk foreign key(contact_method_id,channel) references hag_private.hag_contact_methods(id,channel);
alter table hag_private.hag_subscriptions add constraint review_subscription_topic_fk foreign key(topic_code,topic_purpose) references hag_private.hag_topics(code,purpose);
alter table hag_private.hag_consent_events add constraint review_consent_unique unique(id,subscription_id,event_kind);
alter table hag_private.hag_consent_events add constraint review_consent_subscription_fk foreign key(subscription_id,channel) references hag_private.hag_subscriptions(id,channel);
alter table hag_private.hag_subscriptions add column email_opt_in_event_id uuid,add column email_opt_in_event_kind text generated always as ('requested'::text) stored;
alter table hag_private.hag_subscriptions drop constraint fixture_active_evidence;
alter table hag_private.hag_subscriptions add constraint review_active_evidence check(status<>'active' or confirmation_event_id is not null or (channel='email' and email_opt_in_event_id is not null));
alter table hag_private.hag_subscriptions add constraint review_email_event_channel check(email_opt_in_event_id is null or channel='email');
alter table hag_private.hag_subscriptions add constraint review_email_event_fk foreign key(email_opt_in_event_id,id,email_opt_in_event_kind) references hag_private.hag_consent_events(id,subscription_id,event_kind);
alter table hag_private.hag_subscriptions add constraint review_confirmation_fk foreign key(confirmation_event_id,id,confirmation_event_kind) references hag_private.hag_consent_events(id,subscription_id,event_kind);
alter table hag_private.hag_consent_events add constraint review_consent_source check(
 (event_kind='requested' and source='website') or
 (event_kind='confirmed' and ((channel='email' and source='email_confirmation') or (channel='sms' and source='sms_confirmation'))) or
 (event_kind='withdrawn' and (source in ('unsubscribe','manual_revocation') or (channel='sms' and source='provider_stop'))));
alter table hag_private.hag_suppressions add constraint review_suppression_reason check(reason in ('unsubscribe','stop','bounce','complaint','manual'));
alter table hag_private.hag_suppressions add constraint review_suppression_method_fk foreign key(contact_method_id) references hag_private.hag_contact_methods(id);
alter table hag_private.sport_preferences add constraint review_sport_method_fk foreign key(method_id,channel) references hag_private.hag_contact_methods(id,channel);
alter table hag_private.sport_consent_events add constraint review_sport_consent_method_fk foreign key(method_id) references hag_private.sport_preferences(method_id);
alter table hag_private.sms_confirmation_outbox add constraint review_ack_method_fk foreign key(method_id) references hag_private.hag_contact_methods(id);
alter table hag_private.sms_budget_reservations add constraint review_legacy_budget_fk foreign key(ticket) references hag_private.sms_confirmation_outbox(ticket),add constraint review_legacy_segments check(segments=2);
alter table hag_private.sms_recipient_timezone add constraint review_timezone_method_fk foreign key(method_id) references hag_private.hag_contact_methods(id);
alter table hag_private.sms_recipient_timezone add constraint review_timezone_zone check(zone in ('America/New_York','America/Chicago','America/Denver','America/Los_Angeles','America/Phoenix','America/Anchorage','America/Adak','Pacific/Honolulu','America/Puerto_Rico','America/Indiana/Indianapolis','Pacific/Guam','Pacific/Pago_Pago'));
alter table hag_private.sms_recipient_timezone add constraint review_timezone_jurisdiction check(jurisdiction ~ '^[A-Z]{2}$');
alter table hag_private.sms_jurisdiction_policy add constraint review_jurisdiction check(jurisdiction ~ '^[A-Z]{2}$' and opens_at>=time '08:00' and closes_at<=time '19:00' and opens_at<closes_at);
alter table hag_private.sms_provider_events add constraint review_inbound_sid check(message_sid ~ '^SM[0-9A-Fa-f]{32}$'),add constraint review_inbound_kind check(kind in ('stop','start','help','join','review'));
alter table hag_private.sms_provider_blocks add constraint review_block_destination check(destination ~ '^[+]1[2-9][0-9]{9}$');
commit;

-- Catalog-only SMS table and recursive foreign-key dependency closure, captured 2026-12-08.
-- Disposable CI database only. No row data, secret values, role grants, policies or deployment.
create schema hag_private;
create schema extensions;
create extension pgcrypto with schema extensions;
create table hag_private.campaign_channel_gate (
channel text NOT NULL,
enabled boolean DEFAULT false NOT NULL,
provider_reviewed boolean DEFAULT false NOT NULL,
daily_units integer DEFAULT 0 NOT NULL,
monthly_units integer DEFAULT 0 NOT NULL
);
create table hag_private.campaign_delivery_queue (
ticket uuid DEFAULT gen_random_uuid() NOT NULL,
review_id uuid NOT NULL,
method_id uuid NOT NULL,
revision bigint NOT NULL,
channel text NOT NULL,
subject text NOT NULL,
body text NOT NULL,
state text DEFAULT 'queued'::text NOT NULL,
created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
expires_at timestamp with time zone NOT NULL,
reserved_at timestamp with time zone,
started_at timestamp with time zone,
finished_at timestamp with time zone,
receipt text,
rendered_digest text,
delivery_status text,
review_required boolean DEFAULT false NOT NULL
);
create table hag_private.campaign_early_receipts (
provider_sid text NOT NULL,
method_id uuid NOT NULL,
status text NOT NULL,
error_code text DEFAULT ''::text NOT NULL,
received_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);
create table hag_private.campaign_send_authorization (
review_id uuid NOT NULL,
channel text NOT NULL,
authorized boolean DEFAULT false NOT NULL,
expires_at timestamp with time zone NOT NULL,
max_units integer NOT NULL
);
create table hag_private.campaign_sms_receipts (
ticket uuid NOT NULL,
provider_sid text NOT NULL,
status text NOT NULL,
error_code text DEFAULT ''::text NOT NULL,
received_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);
create table hag_private.campaign_unit_reservations (
ticket uuid NOT NULL,
channel text NOT NULL,
review_id uuid NOT NULL,
local_day date NOT NULL,
local_month date NOT NULL,
units integer NOT NULL
);
create table hag_private.hag_consent_events (
id uuid DEFAULT gen_random_uuid() NOT NULL,
subscription_id uuid NOT NULL,
event_kind text NOT NULL,
consent_version text NOT NULL,
consent_text text NOT NULL,
source text NOT NULL,
occurred_at timestamp with time zone DEFAULT now() NOT NULL,
channel text NOT NULL
);
create table hag_private.hag_contact_methods (
id uuid DEFAULT gen_random_uuid() NOT NULL,
contact_id uuid NOT NULL,
channel text NOT NULL,
destination text NOT NULL,
verified_at timestamp with time zone,
created_at timestamp with time zone DEFAULT now() NOT NULL,
email_welcome_queued_at timestamp with time zone
);
create table hag_private.hag_contacts (
id uuid DEFAULT gen_random_uuid() NOT NULL,
display_name text NOT NULL,
adult_confirmed boolean DEFAULT false NOT NULL,
created_at timestamp with time zone DEFAULT now() NOT NULL
);
create table hag_private.hag_subscriptions (
id uuid DEFAULT gen_random_uuid() NOT NULL,
contact_method_id uuid NOT NULL,
channel text NOT NULL,
topic_code text NOT NULL,
topic_purpose text GENERATED ALWAYS AS ('subscription'::text) STORED,
status text DEFAULT 'pending'::text NOT NULL,
confirmation_event_id uuid,
confirmation_event_kind text GENERATED ALWAYS AS ('confirmed'::text) STORED,
created_at timestamp with time zone DEFAULT now() NOT NULL,
email_opt_in_event_id uuid,
email_opt_in_event_kind text GENERATED ALWAYS AS ('requested'::text) STORED
);
create table hag_private.hag_suppressions (
id uuid DEFAULT gen_random_uuid() NOT NULL,
contact_method_id uuid NOT NULL,
reason text NOT NULL,
active boolean DEFAULT true NOT NULL,
created_at timestamp with time zone DEFAULT now() NOT NULL
);
create table hag_private.hag_topics (
code text NOT NULL,
label text NOT NULL,
purpose text NOT NULL,
active boolean DEFAULT true NOT NULL
);
create table hag_private.sms_budget_limits (
singleton boolean NOT NULL,
daily_segments integer DEFAULT 0 NOT NULL,
monthly_segments integer DEFAULT 0 NOT NULL
);
create table hag_private.sms_budget_reservations (
ticket uuid NOT NULL,
local_day date NOT NULL,
local_month date NOT NULL,
segments integer NOT NULL
);
create table hag_private.sms_confirmation_outbox (
method_id uuid NOT NULL,
created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
expires_at timestamp with time zone DEFAULT (clock_timestamp() + '00:15:00'::interval) NOT NULL,
state text DEFAULT 'queued'::text NOT NULL,
ticket uuid,
reserved_at timestamp with time zone,
finished_at timestamp with time zone,
started_at timestamp with time zone,
provider_sid text
);
create table hag_private.sms_delivery_receipts (
provider_sid text NOT NULL,
status text NOT NULL,
error_code text DEFAULT ''::text NOT NULL,
received_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);
create table hag_private.sms_delivery_state (
provider_sid text NOT NULL,
status text NOT NULL,
review_required boolean DEFAULT false NOT NULL,
updated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);
create table hag_private.sms_early_receipts (
ticket uuid NOT NULL,
provider_sid text NOT NULL,
status text NOT NULL,
error_code text DEFAULT ''::text NOT NULL,
received_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);
create table hag_private.sms_enrollment_gate (
singleton boolean NOT NULL,
enabled boolean DEFAULT false NOT NULL
);
create table hag_private.sms_join_pending (
request_id uuid NOT NULL,
destination text NOT NULL,
display_name text NOT NULL,
sports text[] NOT NULL,
updates text[] NOT NULL,
code_hash bytea NOT NULL,
version text NOT NULL,
requested_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
expires_at timestamp with time zone DEFAULT (clock_timestamp() + '00:15:00'::interval) NOT NULL
);
create table hag_private.sms_jurisdiction_policy (
jurisdiction text NOT NULL,
opens_at time without time zone NOT NULL,
closes_at time without time zone NOT NULL,
allowed_weekdays integer[] NOT NULL,
review_expires_at timestamp with time zone NOT NULL
);
create table hag_private.sms_provider_blocks (
destination text NOT NULL,
blocked_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
provider_unblocked_at timestamp with time zone
);
create table hag_private.sms_provider_events (
message_sid text NOT NULL,
destination text NOT NULL,
kind text NOT NULL,
received_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);
create table hag_private.sms_recipient_timezone (
method_id uuid NOT NULL,
zone text NOT NULL,
verified_at timestamp with time zone NOT NULL,
jurisdiction text,
verified_by uuid
);
create table hag_private.sms_release_gate (
singleton boolean NOT NULL,
enabled boolean DEFAULT false NOT NULL
);
create table hag_private.sms_review_queue (
message_sid text NOT NULL,
reply_text text NOT NULL,
created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
resolved_at timestamp with time zone,
redacted_at timestamp with time zone
);
create table hag_private.sms_worker_nonces (
nonce uuid NOT NULL,
issued_at timestamp with time zone NOT NULL,
consumed_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);
create table hag_private.sport_announcement_drafts (
id uuid NOT NULL,
channel text NOT NULL,
subject text NOT NULL,
body text NOT NULL,
targets jsonb NOT NULL,
created_by uuid NOT NULL,
updated_by uuid NOT NULL,
revision bigint DEFAULT 1 NOT NULL,
updated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);
create table hag_private.sport_campaign_plans (
id uuid NOT NULL,
channel text NOT NULL,
targets jsonb NOT NULL,
created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);
create table hag_private.sport_campaign_reviews (
id uuid NOT NULL,
draft_id uuid NOT NULL,
draft_revision bigint NOT NULL,
reviewed_by uuid NOT NULL,
reviewed_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
approved_by uuid,
approved_at timestamp with time zone,
state text NOT NULL
);
create table hag_private.sport_catalog (
code text NOT NULL,
label text NOT NULL,
active boolean DEFAULT true NOT NULL
);
create table hag_private.sport_consent_events (
id uuid DEFAULT gen_random_uuid() NOT NULL,
method_id uuid NOT NULL,
revision bigint NOT NULL,
channel text NOT NULL,
sports text[] NOT NULL,
update_types text[] NOT NULL,
event_kind text NOT NULL,
version text NOT NULL,
wording text NOT NULL,
occurred_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);
create table hag_private.sport_preferences (
method_id uuid NOT NULL,
channel text NOT NULL,
sports text[] NOT NULL,
update_types text[] NOT NULL,
status text NOT NULL,
revision bigint DEFAULT 1 NOT NULL,
updated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);
create table hag_private.sport_sms_confirmation (
token_hash bytea NOT NULL,
method_id uuid NOT NULL,
revision bigint NOT NULL
);
create table hag_private.sport_update_types (
code text NOT NULL,
label text NOT NULL,
legacy_topic text NOT NULL,
scope text NOT NULL
);
create table hag_private.subscription_abuse (
scope text NOT NULL,
bucket text NOT NULL,
window_start timestamp with time zone NOT NULL,
hits integer NOT NULL
);
create table hag_private.subscription_capabilities (
token_hash bytea NOT NULL,
method_id uuid NOT NULL,
purpose text NOT NULL,
snapshot uuid[] DEFAULT '{}'::uuid[] NOT NULL,
expires_at timestamp with time zone NOT NULL,
used_at timestamp with time zone,
created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);
create table hag_private.subscription_issue_keys (
request_id uuid NOT NULL,
channel text NOT NULL,
created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);
create table hag_private.subscription_rate_key (
singleton boolean NOT NULL,
secret bytea NOT NULL
);
alter table hag_private.campaign_channel_gate add constraint campaign_channel_gate_channel_check CHECK ((channel = ANY (ARRAY['email'::text, 'sms'::text])));
alter table hag_private.campaign_channel_gate add constraint campaign_channel_gate_check CHECK (((NOT enabled) OR provider_reviewed));
alter table hag_private.campaign_channel_gate add constraint campaign_channel_gate_daily_units_check CHECK (((daily_units >= 0) AND (daily_units <= 10000)));
alter table hag_private.campaign_channel_gate add constraint campaign_channel_gate_monthly_units_check CHECK (((monthly_units >= 0) AND (monthly_units <= 100000)));
alter table hag_private.campaign_channel_gate add constraint campaign_channel_gate_pkey PRIMARY KEY (channel);
alter table hag_private.campaign_delivery_queue add constraint campaign_delivery_queue_channel_check CHECK ((channel = ANY (ARRAY['email'::text, 'sms'::text])));
alter table hag_private.campaign_delivery_queue add constraint campaign_delivery_queue_check CHECK (((state = 'accepted'::text) = (receipt IS NOT NULL)));
alter table hag_private.campaign_delivery_queue add constraint campaign_delivery_queue_delivery_status_check CHECK ((delivery_status = ANY (ARRAY['accepted-not-delivered'::text, 'accepted'::text, 'queued'::text, 'sending'::text, 'sent'::text, 'delivered'::text, 'undelivered'::text, 'failed'::text, 'canceled'::text])));
alter table hag_private.campaign_delivery_queue add constraint campaign_delivery_queue_pkey PRIMARY KEY (ticket);
alter table hag_private.campaign_delivery_queue add constraint campaign_delivery_queue_receipt_check CHECK (((receipt IS NULL) OR (receipt ~ '^[A-Za-z0-9_-]{1,128}$'::text)));
alter table hag_private.campaign_delivery_queue add constraint campaign_delivery_queue_receipt_key UNIQUE (receipt);
alter table hag_private.campaign_delivery_queue add constraint campaign_delivery_queue_review_id_method_id_key UNIQUE (review_id, method_id);
alter table hag_private.campaign_delivery_queue add constraint campaign_delivery_queue_state_check CHECK ((state = ANY (ARRAY['queued'::text, 'reserved'::text, 'started'::text, 'accepted'::text, 'cancelled'::text, 'held'::text])));
alter table hag_private.campaign_early_receipts add constraint campaign_early_receipts_error_code_check CHECK ((error_code ~ '^([0-9]{1,8})?$'::text));
alter table hag_private.campaign_early_receipts add constraint campaign_early_receipts_pkey PRIMARY KEY (provider_sid, method_id, status, error_code);
alter table hag_private.campaign_early_receipts add constraint campaign_early_receipts_provider_sid_check CHECK ((provider_sid ~ '^SM[0-9A-Fa-f]{32}$'::text));
alter table hag_private.campaign_early_receipts add constraint campaign_early_receipts_status_check CHECK ((status = ANY (ARRAY['accepted'::text, 'queued'::text, 'sending'::text, 'sent'::text, 'delivered'::text, 'undelivered'::text, 'failed'::text, 'canceled'::text])));
alter table hag_private.campaign_send_authorization add constraint campaign_send_authorization_max_units_check CHECK (((max_units >= 0) AND (max_units <= 10000)));
alter table hag_private.campaign_send_authorization add constraint campaign_send_authorization_pkey PRIMARY KEY (review_id);
alter table hag_private.campaign_sms_receipts add constraint campaign_sms_receipts_error_code_check CHECK ((error_code ~ '^([0-9]{1,8})?$'::text));
alter table hag_private.campaign_sms_receipts add constraint campaign_sms_receipts_pkey PRIMARY KEY (ticket, provider_sid, status, error_code);
alter table hag_private.campaign_sms_receipts add constraint campaign_sms_receipts_provider_sid_check CHECK ((provider_sid ~ '^SM[0-9A-Fa-f]{32}$'::text));
alter table hag_private.campaign_sms_receipts add constraint campaign_sms_receipts_status_check CHECK ((status = ANY (ARRAY['accepted'::text, 'queued'::text, 'sending'::text, 'sent'::text, 'delivered'::text, 'undelivered'::text, 'failed'::text, 'canceled'::text])));
alter table hag_private.campaign_unit_reservations add constraint campaign_unit_reservations_pkey PRIMARY KEY (ticket);
alter table hag_private.campaign_unit_reservations add constraint campaign_unit_reservations_units_check CHECK (((units >= 1) AND (units <= 10)));
alter table hag_private.hag_consent_events add constraint hag_consent_events_channel_check CHECK ((channel = ANY (ARRAY['email'::text, 'sms'::text])));
alter table hag_private.hag_consent_events add constraint hag_consent_events_check CHECK (((event_kind <> 'confirmed'::text) OR (source = ANY (ARRAY['email_confirmation'::text, 'sms_confirmation'::text]))));
alter table hag_private.hag_consent_events add constraint hag_consent_events_consent_text_check CHECK (((char_length(btrim(consent_text)) >= 1) AND (char_length(btrim(consent_text)) <= 4000)));
alter table hag_private.hag_consent_events add constraint hag_consent_events_consent_version_check CHECK (((char_length(btrim(consent_version)) >= 1) AND (char_length(btrim(consent_version)) <= 80)));
alter table hag_private.hag_consent_events add constraint hag_consent_events_event_kind_check CHECK ((event_kind = ANY (ARRAY['requested'::text, 'confirmed'::text, 'withdrawn'::text])));
alter table hag_private.hag_consent_events add constraint hag_consent_events_id_subscription_id_event_kind_key UNIQUE (id, subscription_id, event_kind);
alter table hag_private.hag_consent_events add constraint hag_consent_events_pkey PRIMARY KEY (id);
alter table hag_private.hag_consent_events add constraint hag_consent_events_source_check CHECK ((source = ANY (ARRAY['website'::text, 'email_confirmation'::text, 'sms_confirmation'::text, 'unsubscribe'::text, 'provider_stop'::text, 'manual_revocation'::text])));
alter table hag_private.hag_consent_events add constraint hag_consent_source_channel_check CHECK ((((event_kind = 'requested'::text) AND (source = 'website'::text)) OR ((event_kind = 'confirmed'::text) AND (((channel = 'email'::text) AND (source = 'email_confirmation'::text)) OR ((channel = 'sms'::text) AND (source = 'sms_confirmation'::text)))) OR ((event_kind = 'withdrawn'::text) AND ((source = ANY (ARRAY['unsubscribe'::text, 'manual_revocation'::text])) OR ((channel = 'sms'::text) AND (source = 'provider_stop'::text))))));
alter table hag_private.hag_contact_methods add constraint email_welcome_channel CHECK (((email_welcome_queued_at IS NULL) OR (channel = 'email'::text)));
alter table hag_private.hag_contact_methods add constraint hag_contact_methods_channel_check CHECK ((channel = ANY (ARRAY['email'::text, 'sms'::text])));
alter table hag_private.hag_contact_methods add constraint hag_contact_methods_channel_destination_key UNIQUE (channel, destination);
alter table hag_private.hag_contact_methods add constraint hag_contact_methods_check CHECK ((((channel = 'email'::text) AND (destination = lower(btrim(destination))) AND (char_length(destination) <= 254) AND (destination ~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'::text)) OR ((channel = 'sms'::text) AND (destination ~ '^[+][1-9][0-9]{7,14}$'::text))));
alter table hag_private.hag_contact_methods add constraint hag_contact_methods_id_channel_key UNIQUE (id, channel);
alter table hag_private.hag_contact_methods add constraint hag_contact_methods_pkey PRIMARY KEY (id);
alter table hag_private.hag_contacts add constraint hag_contacts_display_name_check CHECK (((char_length(btrim(display_name)) >= 1) AND (char_length(btrim(display_name)) <= 120)));
alter table hag_private.hag_contacts add constraint hag_contacts_pkey PRIMARY KEY (id);
alter table hag_private.hag_subscriptions add constraint hag_subscriptions_channel_check CHECK ((channel = ANY (ARRAY['email'::text, 'sms'::text])));
alter table hag_private.hag_subscriptions add constraint hag_subscriptions_contact_method_id_topic_code_key UNIQUE (contact_method_id, topic_code);
alter table hag_private.hag_subscriptions add constraint hag_subscriptions_id_channel_key UNIQUE (id, channel);
alter table hag_private.hag_subscriptions add constraint hag_subscriptions_id_topic_code_channel_key UNIQUE (id, topic_code, channel);
alter table hag_private.hag_subscriptions add constraint hag_subscriptions_pkey PRIMARY KEY (id);
alter table hag_private.hag_subscriptions add constraint hag_subscriptions_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'active'::text, 'withdrawn'::text])));
alter table hag_private.hag_subscriptions add constraint subscription_active_evidence CHECK (((status <> 'active'::text) OR (confirmation_event_id IS NOT NULL) OR ((channel = 'email'::text) AND (email_opt_in_event_id IS NOT NULL))));
alter table hag_private.hag_subscriptions add constraint subscription_email_opt_in_channel CHECK (((email_opt_in_event_id IS NULL) OR (channel = 'email'::text)));
alter table hag_private.hag_suppressions add constraint hag_suppressions_contact_method_id_reason_key UNIQUE (contact_method_id, reason);
alter table hag_private.hag_suppressions add constraint hag_suppressions_pkey PRIMARY KEY (id);
alter table hag_private.hag_suppressions add constraint hag_suppressions_reason_check CHECK ((reason = ANY (ARRAY['unsubscribe'::text, 'stop'::text, 'bounce'::text, 'complaint'::text, 'manual'::text])));
alter table hag_private.hag_topics add constraint hag_topics_code_check CHECK ((code ~ '^[a-z0-9]+(-[a-z0-9]+)*$'::text));
alter table hag_private.hag_topics add constraint hag_topics_code_purpose_key UNIQUE (code, purpose);
alter table hag_private.hag_topics add constraint hag_topics_label_check CHECK (((char_length(label) >= 1) AND (char_length(label) <= 160)));
alter table hag_private.hag_topics add constraint hag_topics_pkey PRIMARY KEY (code);
alter table hag_private.hag_topics add constraint hag_topics_purpose_check CHECK ((purpose = ANY (ARRAY['inquiry'::text, 'subscription'::text])));
alter table hag_private.sms_budget_limits add constraint sms_budget_limits_daily_segments_check CHECK (((daily_segments >= 0) AND (daily_segments <= 10000)));
alter table hag_private.sms_budget_limits add constraint sms_budget_limits_monthly_segments_check CHECK (((monthly_segments >= 0) AND (monthly_segments <= 100000)));
alter table hag_private.sms_budget_limits add constraint sms_budget_limits_pkey PRIMARY KEY (singleton);
alter table hag_private.sms_budget_limits add constraint sms_budget_limits_singleton_check CHECK (singleton);
alter table hag_private.sms_budget_reservations add constraint sms_budget_reservations_pkey PRIMARY KEY (ticket);
alter table hag_private.sms_budget_reservations add constraint sms_budget_reservations_segments_check CHECK ((segments = 2));
alter table hag_private.sms_confirmation_outbox add constraint sms_confirmation_outbox_pkey PRIMARY KEY (method_id);
alter table hag_private.sms_confirmation_outbox add constraint sms_confirmation_outbox_provider_sid_check CHECK ((provider_sid ~ '^SM[0-9A-Fa-f]{32}$'::text));
alter table hag_private.sms_confirmation_outbox add constraint sms_confirmation_outbox_provider_sid_key UNIQUE (provider_sid);
alter table hag_private.sms_confirmation_outbox add constraint sms_confirmation_outbox_state_check CHECK ((state = ANY (ARRAY['queued'::text, 'reserved'::text, 'accepted'::text, 'held'::text, 'cancelled'::text])));
alter table hag_private.sms_confirmation_outbox add constraint sms_confirmation_outbox_ticket_key UNIQUE (ticket);
alter table hag_private.sms_delivery_receipts add constraint sms_delivery_receipts_error_code_check CHECK ((error_code ~ '^([0-9]{1,8})?$'::text));
alter table hag_private.sms_delivery_receipts add constraint sms_delivery_receipts_pkey PRIMARY KEY (provider_sid, status, error_code);
alter table hag_private.sms_delivery_receipts add constraint sms_delivery_receipts_status_check CHECK ((status = ANY (ARRAY['accepted'::text, 'queued'::text, 'sending'::text, 'sent'::text, 'delivered'::text, 'undelivered'::text, 'failed'::text, 'canceled'::text])));
alter table hag_private.sms_delivery_state add constraint sms_delivery_state_pkey PRIMARY KEY (provider_sid);
alter table hag_private.sms_delivery_state add constraint sms_delivery_state_status_check CHECK ((status = ANY (ARRAY['accepted'::text, 'queued'::text, 'sending'::text, 'sent'::text, 'delivered'::text, 'undelivered'::text, 'failed'::text, 'canceled'::text])));
alter table hag_private.sms_early_receipts add constraint sms_early_receipts_error_code_check CHECK ((error_code ~ '^([0-9]{1,8})?$'::text));
alter table hag_private.sms_early_receipts add constraint sms_early_receipts_pkey PRIMARY KEY (ticket, provider_sid, status, error_code);
alter table hag_private.sms_early_receipts add constraint sms_early_receipts_provider_sid_check CHECK ((provider_sid ~ '^SM[0-9A-Fa-f]{32}$'::text));
alter table hag_private.sms_early_receipts add constraint sms_early_receipts_status_check CHECK ((status = ANY (ARRAY['accepted'::text, 'queued'::text, 'sending'::text, 'sent'::text, 'delivered'::text, 'undelivered'::text, 'failed'::text, 'canceled'::text])));
alter table hag_private.sms_enrollment_gate add constraint sms_enrollment_gate_pkey PRIMARY KEY (singleton);
alter table hag_private.sms_enrollment_gate add constraint sms_enrollment_gate_singleton_check CHECK (singleton);
alter table hag_private.sms_join_pending add constraint sms_join_pending_code_hash_check CHECK ((octet_length(code_hash) = 32));
alter table hag_private.sms_join_pending add constraint sms_join_pending_code_hash_key UNIQUE (code_hash);
alter table hag_private.sms_join_pending add constraint sms_join_pending_destination_check CHECK ((destination ~ '^[+]1[2-9][0-9]{9}$'::text));
alter table hag_private.sms_join_pending add constraint sms_join_pending_destination_key UNIQUE (destination);
alter table hag_private.sms_join_pending add constraint sms_join_pending_display_name_check CHECK (((char_length(btrim(display_name)) >= 1) AND (char_length(btrim(display_name)) <= 120)));
alter table hag_private.sms_join_pending add constraint sms_join_pending_pkey PRIMARY KEY (request_id);
alter table hag_private.sms_join_pending add constraint sms_join_pending_version_check CHECK ((version = 'hag-sports-v1'::text));
alter table hag_private.sms_jurisdiction_policy add constraint sms_jurisdiction_policy_allowed_weekdays_check CHECK ((((cardinality(allowed_weekdays) >= 1) AND (cardinality(allowed_weekdays) <= 7)) AND (allowed_weekdays <@ ARRAY[1, 2, 3, 4, 5, 6, 7])));
alter table hag_private.sms_jurisdiction_policy add constraint sms_jurisdiction_policy_check CHECK ((opens_at < closes_at));
alter table hag_private.sms_jurisdiction_policy add constraint sms_jurisdiction_policy_closes_at_check CHECK ((closes_at <= '19:00:00'::time without time zone));
alter table hag_private.sms_jurisdiction_policy add constraint sms_jurisdiction_policy_jurisdiction_check CHECK ((jurisdiction ~ '^[A-Z]{2}$'::text));
alter table hag_private.sms_jurisdiction_policy add constraint sms_jurisdiction_policy_opens_at_check CHECK ((opens_at >= '08:00:00'::time without time zone));
alter table hag_private.sms_jurisdiction_policy add constraint sms_jurisdiction_policy_pkey PRIMARY KEY (jurisdiction);
alter table hag_private.sms_provider_blocks add constraint sms_provider_blocks_destination_check CHECK ((destination ~ '^[+]1[2-9][0-9]{9}$'::text));
alter table hag_private.sms_provider_blocks add constraint sms_provider_blocks_pkey PRIMARY KEY (destination);
alter table hag_private.sms_provider_events add constraint sms_provider_events_destination_check CHECK ((destination ~ '^[+]1[2-9][0-9]{9}$'::text));
alter table hag_private.sms_provider_events add constraint sms_provider_events_kind_check CHECK ((kind = ANY (ARRAY['stop'::text, 'start'::text, 'help'::text, 'join'::text, 'review'::text])));
alter table hag_private.sms_provider_events add constraint sms_provider_events_message_sid_check CHECK ((message_sid ~ '^SM[0-9A-Fa-f]{32}$'::text));
alter table hag_private.sms_provider_events add constraint sms_provider_events_pkey PRIMARY KEY (message_sid);
alter table hag_private.sms_recipient_timezone add constraint sms_recipient_timezone_jurisdiction_check CHECK ((jurisdiction ~ '^[A-Z]{2}$'::text));
alter table hag_private.sms_recipient_timezone add constraint sms_recipient_timezone_pkey PRIMARY KEY (method_id);
alter table hag_private.sms_recipient_timezone add constraint sms_recipient_timezone_zone_check CHECK ((zone = ANY (ARRAY['America/New_York'::text, 'America/Chicago'::text, 'America/Denver'::text, 'America/Los_Angeles'::text, 'America/Phoenix'::text, 'America/Anchorage'::text, 'America/Adak'::text, 'Pacific/Honolulu'::text, 'America/Puerto_Rico'::text, 'America/Indiana/Indianapolis'::text, 'Pacific/Guam'::text, 'Pacific/Pago_Pago'::text])));
alter table hag_private.sms_release_gate add constraint sms_release_gate_pkey PRIMARY KEY (singleton);
alter table hag_private.sms_release_gate add constraint sms_release_gate_singleton_check CHECK (singleton);
alter table hag_private.sms_review_queue add constraint sms_review_queue_pkey PRIMARY KEY (message_sid);
alter table hag_private.sms_review_queue add constraint sms_review_queue_reply_text_check CHECK ((char_length(reply_text) <= 1600));
alter table hag_private.sms_worker_nonces add constraint sms_worker_nonces_pkey PRIMARY KEY (nonce);
alter table hag_private.sport_announcement_drafts add constraint sport_announcement_drafts_body_check CHECK (((length(body) >= 1) AND (length(body) <= 10000)));
alter table hag_private.sport_announcement_drafts add constraint sport_announcement_drafts_channel_check CHECK ((channel = ANY (ARRAY['email'::text, 'sms'::text])));
alter table hag_private.sport_announcement_drafts add constraint sport_announcement_drafts_pkey PRIMARY KEY (id);
alter table hag_private.sport_announcement_drafts add constraint sport_announcement_drafts_subject_check CHECK ((((length(subject) >= 1) AND (length(subject) <= 150)) AND (subject !~ '[[:cntrl:]]'::text)));
alter table hag_private.sport_campaign_plans add constraint sport_campaign_plans_channel_check CHECK ((channel = ANY (ARRAY['email'::text, 'sms'::text])));
alter table hag_private.sport_campaign_plans add constraint sport_campaign_plans_pkey PRIMARY KEY (id);
alter table hag_private.sport_campaign_reviews add constraint approval_record CHECK (((approved_by IS NULL) = (approved_at IS NULL)));
alter table hag_private.sport_campaign_reviews add constraint sport_campaign_reviews_pkey PRIMARY KEY (id);
alter table hag_private.sport_campaign_reviews add constraint sport_campaign_reviews_state_check CHECK ((state = ANY (ARRAY['reviewed'::text, 'approved'::text, 'revoked'::text, 'superseded'::text])));
alter table hag_private.sport_catalog add constraint sport_catalog_code_check CHECK (((code ~ '^[a-z][a-z0-9-]{0,39}$'::text) AND (code <> 'all-sports'::text)));
alter table hag_private.sport_catalog add constraint sport_catalog_label_check CHECK (((length(btrim(label)) >= 1) AND (length(btrim(label)) <= 80)));
alter table hag_private.sport_catalog add constraint sport_catalog_pkey PRIMARY KEY (code);
alter table hag_private.sport_consent_events add constraint sport_consent_events_channel_check CHECK ((channel = ANY (ARRAY['email'::text, 'sms'::text])));
alter table hag_private.sport_consent_events add constraint sport_consent_events_event_kind_check CHECK ((event_kind = ANY (ARRAY['requested'::text, 'withdrawn'::text, 'confirmed'::text])));
alter table hag_private.sport_consent_events add constraint sport_consent_events_pkey PRIMARY KEY (id);
alter table hag_private.sport_preferences add constraint sport_preferences_pkey PRIMARY KEY (method_id);
alter table hag_private.sport_preferences add constraint sport_preferences_status_check CHECK ((status = ANY (ARRAY['active'::text, 'pending'::text, 'withdrawn'::text])));
alter table hag_private.sport_sms_confirmation add constraint sport_sms_confirmation_pkey PRIMARY KEY (token_hash);
alter table hag_private.sport_update_types add constraint sport_update_types_pkey PRIMARY KEY (code);
alter table hag_private.sport_update_types add constraint sport_update_types_scope_check CHECK ((scope = ANY (ARRAY['general'::text, 'basketball'::text, 'sport'::text, 'either'::text])));
alter table hag_private.subscription_abuse add constraint subscription_abuse_hits_check CHECK ((hits > 0));
alter table hag_private.subscription_abuse add constraint subscription_abuse_pkey PRIMARY KEY (scope, bucket, window_start);
alter table hag_private.subscription_capabilities add constraint subscription_capabilities_pkey PRIMARY KEY (token_hash);
alter table hag_private.subscription_capabilities add constraint subscription_capabilities_purpose_check CHECK ((purpose = ANY (ARRAY['confirm'::text, 'manage'::text, 'edit'::text, 'unsubscribe'::text])));
alter table hag_private.subscription_capabilities add constraint subscription_capabilities_token_hash_check CHECK ((octet_length(token_hash) = 32));
alter table hag_private.subscription_issue_keys add constraint subscription_issue_keys_channel_check CHECK ((channel = ANY (ARRAY['email'::text, 'sms'::text])));
alter table hag_private.subscription_issue_keys add constraint subscription_issue_keys_pkey PRIMARY KEY (request_id, channel);
alter table hag_private.subscription_rate_key add constraint subscription_rate_key_pkey PRIMARY KEY (singleton);
alter table hag_private.subscription_rate_key add constraint subscription_rate_key_secret_check CHECK ((octet_length(secret) = 32));
alter table hag_private.subscription_rate_key add constraint subscription_rate_key_singleton_check CHECK (singleton);
alter table hag_private.campaign_delivery_queue add constraint campaign_delivery_queue_method_id_fkey FOREIGN KEY (method_id) REFERENCES hag_private.hag_contact_methods(id);
alter table hag_private.campaign_delivery_queue add constraint campaign_delivery_queue_review_id_fkey FOREIGN KEY (review_id) REFERENCES hag_private.campaign_send_authorization(review_id);
alter table hag_private.campaign_early_receipts add constraint campaign_early_receipts_method_id_fkey FOREIGN KEY (method_id) REFERENCES hag_private.hag_contact_methods(id);
alter table hag_private.campaign_send_authorization add constraint campaign_send_authorization_channel_fkey FOREIGN KEY (channel) REFERENCES hag_private.campaign_channel_gate(channel);
alter table hag_private.campaign_send_authorization add constraint campaign_send_authorization_review_id_fkey FOREIGN KEY (review_id) REFERENCES hag_private.sport_campaign_reviews(id);
alter table hag_private.campaign_sms_receipts add constraint campaign_sms_receipts_ticket_fkey FOREIGN KEY (ticket) REFERENCES hag_private.campaign_delivery_queue(ticket);
alter table hag_private.campaign_unit_reservations add constraint campaign_unit_reservations_channel_fkey FOREIGN KEY (channel) REFERENCES hag_private.campaign_channel_gate(channel);
alter table hag_private.campaign_unit_reservations add constraint campaign_unit_reservations_review_id_fkey FOREIGN KEY (review_id) REFERENCES hag_private.campaign_send_authorization(review_id);
alter table hag_private.campaign_unit_reservations add constraint campaign_unit_reservations_ticket_fkey FOREIGN KEY (ticket) REFERENCES hag_private.campaign_delivery_queue(ticket);
alter table hag_private.hag_consent_events add constraint hag_consent_event_channel_fk FOREIGN KEY (subscription_id, channel) REFERENCES hag_private.hag_subscriptions(id, channel);
alter table hag_private.hag_consent_events add constraint hag_consent_events_subscription_id_fkey FOREIGN KEY (subscription_id) REFERENCES hag_private.hag_subscriptions(id) ON DELETE RESTRICT;
alter table hag_private.hag_contact_methods add constraint hag_contact_methods_contact_id_fkey FOREIGN KEY (contact_id) REFERENCES hag_private.hag_contacts(id) ON DELETE RESTRICT;
alter table hag_private.hag_subscriptions add constraint hag_subscriptions_contact_method_id_channel_fkey FOREIGN KEY (contact_method_id, channel) REFERENCES hag_private.hag_contact_methods(id, channel);
alter table hag_private.hag_subscriptions add constraint hag_subscriptions_topic_code_topic_purpose_fkey FOREIGN KEY (topic_code, topic_purpose) REFERENCES hag_private.hag_topics(code, purpose);
alter table hag_private.hag_subscriptions add constraint subscription_confirmation_fk FOREIGN KEY (confirmation_event_id, id, confirmation_event_kind) REFERENCES hag_private.hag_consent_events(id, subscription_id, event_kind);
alter table hag_private.hag_subscriptions add constraint subscription_email_opt_in_fk FOREIGN KEY (email_opt_in_event_id, id, email_opt_in_event_kind) REFERENCES hag_private.hag_consent_events(id, subscription_id, event_kind);
alter table hag_private.hag_suppressions add constraint hag_suppressions_contact_method_id_fkey FOREIGN KEY (contact_method_id) REFERENCES hag_private.hag_contact_methods(id) ON DELETE RESTRICT;
alter table hag_private.sms_budget_reservations add constraint sms_budget_reservations_ticket_fkey FOREIGN KEY (ticket) REFERENCES hag_private.sms_confirmation_outbox(ticket);
alter table hag_private.sms_confirmation_outbox add constraint sms_confirmation_outbox_method_id_fkey FOREIGN KEY (method_id) REFERENCES hag_private.hag_contact_methods(id);
alter table hag_private.sms_delivery_receipts add constraint sms_delivery_receipts_provider_sid_fkey FOREIGN KEY (provider_sid) REFERENCES hag_private.sms_delivery_state(provider_sid);
alter table hag_private.sms_delivery_state add constraint sms_delivery_state_provider_sid_fkey FOREIGN KEY (provider_sid) REFERENCES hag_private.sms_confirmation_outbox(provider_sid);
alter table hag_private.sms_early_receipts add constraint sms_early_receipts_ticket_fkey FOREIGN KEY (ticket) REFERENCES hag_private.sms_confirmation_outbox(ticket);
alter table hag_private.sms_recipient_timezone add constraint sms_recipient_timezone_method_id_fkey FOREIGN KEY (method_id) REFERENCES hag_private.hag_contact_methods(id);
alter table hag_private.sms_review_queue add constraint sms_review_queue_message_sid_fkey FOREIGN KEY (message_sid) REFERENCES hag_private.sms_provider_events(message_sid);
alter table hag_private.sport_campaign_reviews add constraint sport_campaign_reviews_draft_id_fkey FOREIGN KEY (draft_id) REFERENCES hag_private.sport_announcement_drafts(id);
alter table hag_private.sport_campaign_reviews add constraint sport_campaign_reviews_id_fkey FOREIGN KEY (id) REFERENCES hag_private.sport_campaign_plans(id);
alter table hag_private.sport_consent_events add constraint sport_consent_events_method_id_fkey FOREIGN KEY (method_id) REFERENCES hag_private.sport_preferences(method_id) ON DELETE RESTRICT;
alter table hag_private.sport_preferences add constraint sport_preferences_method_id_channel_fkey FOREIGN KEY (method_id, channel) REFERENCES hag_private.hag_contact_methods(id, channel) ON DELETE RESTRICT;
alter table hag_private.sport_sms_confirmation add constraint sport_sms_confirmation_method_id_fkey FOREIGN KEY (method_id) REFERENCES hag_private.sport_preferences(method_id);
alter table hag_private.sport_sms_confirmation add constraint sport_sms_confirmation_token_hash_fkey FOREIGN KEY (token_hash) REFERENCES hag_private.subscription_capabilities(token_hash) ON DELETE CASCADE;
alter table hag_private.sport_update_types add constraint sport_update_types_legacy_topic_fkey FOREIGN KEY (legacy_topic) REFERENCES hag_private.hag_topics(code);
alter table hag_private.subscription_capabilities add constraint subscription_capabilities_method_id_fkey FOREIGN KEY (method_id) REFERENCES hag_private.hag_contact_methods(id) ON DELETE RESTRICT;
CREATE INDEX campaign_delivery_claim_idx ON hag_private.campaign_delivery_queue USING btree (channel, state, created_at);
CREATE INDEX hag_consent_events_sub_idx ON hag_private.hag_consent_events USING btree (subscription_id, occurred_at DESC);
CREATE INDEX hag_consent_events_subscription_channel_idx ON hag_private.hag_consent_events USING btree (subscription_id, channel);
CREATE INDEX hag_methods_contact_idx ON hag_private.hag_contact_methods USING btree (contact_id);
CREATE INDEX hag_subscriptions_topic_idx ON hag_private.hag_subscriptions USING btree (topic_code, topic_purpose);
CREATE INDEX hag_subscriptions_confirmation_idx ON hag_private.hag_subscriptions USING btree (confirmation_event_id, id, confirmation_event_kind);
CREATE INDEX hag_subscriptions_method_channel_idx ON hag_private.hag_subscriptions USING btree (contact_method_id, channel);
CREATE UNIQUE INDEX sport_one_current_review ON hag_private.sport_campaign_reviews USING btree (draft_id) WHERE (state = ANY (ARRAY['reviewed'::text, 'approved'::text]));
CREATE INDEX subscription_capabilities_method_id_idx ON hag_private.subscription_capabilities USING btree (method_id);
CREATE INDEX subscription_capabilities_expires_at_idx ON hag_private.subscription_capabilities USING btree (expires_at);
CREATE INDEX subscription_issue_keys_created_at_idx ON hag_private.subscription_issue_keys USING btree (created_at);
alter table hag_private.campaign_channel_gate enable row level security;
alter table hag_private.campaign_channel_gate force row level security;
alter table hag_private.campaign_delivery_queue enable row level security;
alter table hag_private.campaign_delivery_queue force row level security;
alter table hag_private.campaign_early_receipts enable row level security;
alter table hag_private.campaign_early_receipts force row level security;
alter table hag_private.campaign_send_authorization enable row level security;
alter table hag_private.campaign_send_authorization force row level security;
alter table hag_private.campaign_sms_receipts enable row level security;
alter table hag_private.campaign_sms_receipts force row level security;
alter table hag_private.campaign_unit_reservations enable row level security;
alter table hag_private.campaign_unit_reservations force row level security;
alter table hag_private.hag_consent_events enable row level security;
alter table hag_private.hag_consent_events force row level security;
alter table hag_private.hag_contact_methods enable row level security;
alter table hag_private.hag_contact_methods force row level security;
alter table hag_private.hag_contacts enable row level security;
alter table hag_private.hag_contacts force row level security;
alter table hag_private.hag_subscriptions enable row level security;
alter table hag_private.hag_subscriptions force row level security;
alter table hag_private.hag_suppressions enable row level security;
alter table hag_private.hag_suppressions force row level security;
alter table hag_private.hag_topics enable row level security;
alter table hag_private.hag_topics force row level security;
alter table hag_private.sms_budget_limits enable row level security;
alter table hag_private.sms_budget_limits force row level security;
alter table hag_private.sms_budget_reservations enable row level security;
alter table hag_private.sms_budget_reservations force row level security;
alter table hag_private.sms_confirmation_outbox enable row level security;
alter table hag_private.sms_confirmation_outbox force row level security;
alter table hag_private.sms_delivery_receipts enable row level security;
alter table hag_private.sms_delivery_receipts force row level security;
alter table hag_private.sms_delivery_state enable row level security;
alter table hag_private.sms_delivery_state force row level security;
alter table hag_private.sms_early_receipts enable row level security;
alter table hag_private.sms_early_receipts force row level security;
alter table hag_private.sms_enrollment_gate enable row level security;
alter table hag_private.sms_enrollment_gate force row level security;
alter table hag_private.sms_join_pending enable row level security;
alter table hag_private.sms_join_pending force row level security;
alter table hag_private.sms_jurisdiction_policy enable row level security;
alter table hag_private.sms_jurisdiction_policy force row level security;
alter table hag_private.sms_provider_blocks enable row level security;
alter table hag_private.sms_provider_blocks force row level security;
alter table hag_private.sms_provider_events enable row level security;
alter table hag_private.sms_provider_events force row level security;
alter table hag_private.sms_recipient_timezone enable row level security;
alter table hag_private.sms_recipient_timezone force row level security;
alter table hag_private.sms_release_gate enable row level security;
alter table hag_private.sms_release_gate force row level security;
alter table hag_private.sms_review_queue enable row level security;
alter table hag_private.sms_review_queue force row level security;
alter table hag_private.sms_worker_nonces enable row level security;
alter table hag_private.sms_worker_nonces force row level security;
alter table hag_private.sport_announcement_drafts enable row level security;
alter table hag_private.sport_announcement_drafts force row level security;
alter table hag_private.sport_campaign_plans enable row level security;
alter table hag_private.sport_campaign_plans force row level security;
alter table hag_private.sport_campaign_reviews enable row level security;
alter table hag_private.sport_campaign_reviews force row level security;
alter table hag_private.sport_catalog enable row level security;
alter table hag_private.sport_catalog force row level security;
alter table hag_private.sport_consent_events enable row level security;
alter table hag_private.sport_consent_events force row level security;
alter table hag_private.sport_preferences enable row level security;
alter table hag_private.sport_preferences force row level security;
alter table hag_private.sport_sms_confirmation enable row level security;
alter table hag_private.sport_sms_confirmation force row level security;
alter table hag_private.sport_update_types enable row level security;
alter table hag_private.sport_update_types force row level security;
alter table hag_private.subscription_abuse enable row level security;
alter table hag_private.subscription_abuse force row level security;
alter table hag_private.subscription_capabilities enable row level security;
alter table hag_private.subscription_capabilities force row level security;
alter table hag_private.subscription_issue_keys enable row level security;
alter table hag_private.subscription_issue_keys force row level security;
alter table hag_private.subscription_rate_key enable row level security;
alter table hag_private.subscription_rate_key force row level security;

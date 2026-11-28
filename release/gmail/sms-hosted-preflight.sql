-- READ ONLY: exact live upgrade preflight, not a migration.
-- Re-run immediately before any future separately reviewed production schema change.
begin read only;
do $preflight$
declare missing text[]; occupied text[]; wrong_version text[];
begin
 select array_agg(n) into missing from unnest(array['sport_preferences','sport_consent_events','sport_campaign_plans','sport_campaign_plan_recipients','sport_announcement_drafts','hag_subscriptions','hag_contact_methods','hag_suppressions','subscription_email_outbox','gmail_connection']) n where to_regclass('hag_private.'||n) is null;
 if missing is not null then raise exception 'Missing baseline tables: %',missing;end if;
 select array_agg(n) into occupied from unnest(array['sms_join_pending','sms_provider_events','sms_provider_blocks','sms_review_queue','sms_confirmation_outbox','sms_release_gate','sms_delivery_state','sms_delivery_receipts','sms_budget_limits','sms_budget_reservations','sms_enrollment_gate','sms_early_receipts','sport_campaign_reviews','sms_recipient_timezone','sms_worker_nonces','sms_jurisdiction_policy']) n where to_regclass('hag_private.'||n) is not null;
 if occupied is not null then raise exception 'Partial or existing SMS installation: %',occupied;end if;
 if exists(select 1 from pg_roles where rolname in ('hag_sms_intake','hag_sms_inbound','hag_sms_receipts','hag_sms_dispatch')) then raise exception 'SMS role already exists';end if;
 if exists(select 1 from hag_private.gmail_connection where enabled) or exists(select 1 from hag_private.subscription_email_outbox) or exists(select 1 from hag_private.sport_preferences) or exists(select 1 from hag_private.sport_consent_events) or exists(select 1 from hag_private.hag_subscriptions) then raise exception 'Consent cutover requires empty consent baseline and disabled delivery';end if;
 select array_agg(n) into wrong_version from unnest(array['sport_initial','sport_sms_signup','sport_sms_confirm','sport_email_signup','sport_suppression_withdraw','sport_edit']) n where not exists(select 1 from pg_proc p join pg_namespace ns on ns.oid=p.pronamespace where ns.nspname='hag_private' and p.proname=n and position('draft-sports-v2' in p.prosrc)>0 and position('hag-sports-v1' in p.prosrc)=0);
 if wrong_version is not null then raise exception 'Unexpected consent baseline: %',wrong_version;end if;
 if exists(select 1 from pg_attribute where attrelid='hag_private.sport_campaign_plan_recipients'::regclass and attname='preference_revision' and not attisdropped) then raise exception 'Partial campaign upgrade';end if;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='hag_private' and c.relkind='r' and (c.relname like 'sport_%' or c.relname in ('hag_contact_methods','hag_subscriptions','hag_suppressions','gmail_connection','subscription_email_outbox')) and (not c.relrowsecurity or not c.relforcerowsecurity or has_table_privilege('anon',c.oid,'SELECT'))) then raise exception 'Baseline RLS or anonymous read exposure';end if;
end $preflight$;
select 'PASS: empty consent baseline, expected old consent version, no SMS role/table collisions, RLS and disabled Gmail dispatch' as result;
rollback;

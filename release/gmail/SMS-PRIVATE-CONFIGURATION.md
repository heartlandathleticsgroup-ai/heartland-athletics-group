# Private SMS credential provisioning — prepare only
No new secrets provisioned; the four passwordless SMS login identities are installed and disabled. Do not provision until the atomic migration, disabled runtime, provider verification and owner-local procedure are reviewed. Never paste secret values into chat, GitHub, shell arguments or screenshots. Do not overwrite existing Gmail or authentication secrets.
## Owner-only configuration
- Twilio Console: https://www.twilio.com/console — use the existing US1 account, toll-free number and Messaging Service. Check verification status manually; no connected console access.
- Restricted API key: create a dedicated key named HAG SMS dispatch only when approved, with only the currently documented Messaging Messages create permission, after confirming the exact console permission name and restrictions. No Main key. Separate read-only reconciliation key later, if necessary; do not grant account administration. The account Auth Token is used only for validating inbound Twilio signatures, not outbound requests.
- Supabase Edge Function Secrets: https://supabase.com/dashboard/project/unrqbfngcgvqnytxbtgj/functions/secrets — private owner entry only. Names below are a proposed contract for the future release adapter, not evidence that secrets exist or that hosted placeholders consume them.
| Name | Intended source |
|---|---|
| HAG_SMS_ACCOUNT_SID | Existing Twilio account SID |
| HAG_SMS_SERVICE_SID | Existing messaging service SID |
| HAG_SMS_NUMBER | Existing verified toll-free sender |
| HAG_SMS_WEBHOOK_AUTH_TOKEN | Existing regional account Auth Token |
| HAG_SMS_API_KEY_SID | Dedicated restricted key SID |
| HAG_SMS_API_KEY_SECRET | Dedicated restricted key secret |
| HAG_SMS_JOIN_KEY | Independent 32-byte random hex |
| HAG_SMS_WORKER_KEY | Independent 32-byte random hex |
| HAG_SMS_INTAKE_DATABASE_URL | Dedicated hag_sms_intake_login |
| HAG_SMS_INBOUND_DATABASE_URL | Dedicated hag_sms_inbound_login |
| HAG_SMS_RECEIPTS_DATABASE_URL | Dedicated hag_sms_receipts_login |
| HAG_SMS_DISPATCH_DATABASE_URL | Dedicated hag_sms_dispatch_login |
| HAG_SMS_DATABASE_CA_PEM | Verified project pooler CA |
## Provisioning boundary
The updated atomic candidate creates four capability roles and four passwordless NOLOGIN identities, each with one non-inherited membership in its assigned capability. These roles are installed in production under migration 20261128163249; the campaign database increment 20261128182653 is also installed. Do not rerun either migration. The postflight audits exact private function permissions, forced RLS, no direct private table privileges, zero budgets and disabled gates. The owner-local connectivity pilot tests only the intake identity; permanent credential provisioning remains blocked until isolation review. The prior Gmail pooler password-authentication difficulty is a reason to test one narrow role first, not to weaken TLS or use postgres/service-role credentials. Keep all runtime gates false and zero budgets. Do not put credentials in environment flags that enable sending. The current source lock intentionally ignores configuration, and no production runtime adapter reads these names yet.
Supabase project-wide secrets are available to functions in that project; separate SQL identities and fixed query allowlists limit database capabilities, but do not establish per-function secret isolation. Review this boundary before adding real credentials. A scoped or isolated secret-management design must be accepted before functional deployment.
## Acceptance order
1. Both disabled database migrations installed and audited. Do not reapply.
2. Recheck both production postflights, zero budget, disabled gates, NOLOGIN and no Gmail or CMS regression before any next release.
3. Confirm carrier verification directly in Twilio. Prepare private runtime and signed callbacks; review actual Twilio form fields, scheduler, jurisdiction rules and retention.
4. Owner provisions secrets directly only after reviewed credential entry and role test plan. Validate names/status only; no secret values retrieved. Do not configure Twilio to the current v1 inert endpoints.
5. Separately authorize one controlled test with bounded spend, then public launch. No marketing campaign transport is implemented by this document.
References: https://www.twilio.com/docs/iam/api-keys/restricted-api-keys ; https://www.twilio.com/docs/usage/security ; https://supabase.com/docs/guides/functions/secrets

## Owner-local connectivity pilot (deferred; do not run until the owner is at the Mac)
`python3 release/gmail/private-sms-pilot.py --self-test` runs offline with synthetic data. After separate approval of the disabled database migration and the pilot, `--approved-pilot` requires interactive confirmation, the verified Ohio pooler hostname, official CA and existing owner password entered without echo. The script tests one role using a random temporary password and SCRAM, a five-minute expiry, verify-full TLS and a read-only identity check. It restores NOLOGIN, clears the password and terminates exact-role sessions in all normal failure paths. It never uploads or persists a credential. The prior Gmail pooler issue remains an actual connectivity risk. If interrupted or shutdown is unconfirmed, use the correct project's SQL editor: `ALTER ROLE hag_sms_intake_login NOLOGIN PASSWORD NULL; SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE usename='hag_sms_intake_login' AND pid<>pg_backend_pid();` Then run `sms-disabled-postflight.sql` and stop; do not repeatedly retry. No secret is requested or created in this preparation batch. The final production secret-storage isolation decision and permanent credential provisioning are separate gates.

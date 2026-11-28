# Private SMS credential provisioning — prepare only
No secrets or login identities created. Do not provision until the atomic migration, disabled runtime, provider verification and owner-local procedure are reviewed. Never paste secret values into chat, GitHub, shell arguments or screenshots. Do not overwrite existing Gmail or authentication secrets.
## Owner-only configuration
- Twilio Console: https://www.twilio.com/console — use the existing US1 account, toll-free number and Messaging Service. Check verification status manually; no connected console access.
- Restricted API key: create a dedicated key named HAG SMS dispatch only when approved, with only Messaging Messages create permission (/twilio/messaging/messages/create). No Main key. Separate read-only reconciliation key later, if necessary; do not grant account administration. The account Auth Token is used only for validating inbound Twilio signatures, not outbound requests.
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
The candidate database migration creates capability roles NOLOGIN only; no credentials, memberships or login roles exist. Next acceptance work must prepare and test owner-local creation of four separate NOLOGIN login identities and role memberships, secure password generation, certificate-verified connectivity and immediate NOLOGIN restoration after any isolated test. The prior Gmail pooler password-authentication difficulty is a reason to test one narrow role first, not to weaken TLS or use postgres/service-role credentials. Keep all runtime gates false and zero budgets. Do not put credentials in environment flags that enable sending. The current source lock intentionally ignores configuration, and no production runtime adapter reads these names yet.
Supabase project-wide secrets are available to functions in that project; separate SQL identities and fixed query allowlists limit database capabilities, but do not establish per-function secret isolation. Review this boundary before adding real credentials. A scoped or isolated secret-management design must be accepted before functional deployment.
## Acceptance order
1. Exact-head CI, atomic upgrade preflight and rollback acceptance; explicit reviewed migration step.
2. Verify production roles, zero budget, disabled gates and no Gmail or CMS regression. Check advisors.
3. Confirm carrier verification directly in Twilio. Prepare private runtime and signed callbacks; review actual Twilio form fields, scheduler, jurisdiction rules and retention.
4. Owner provisions secrets directly only after reviewed credential entry and role test plan. Validate names/status only; no secret values retrieved. Do not configure Twilio to the current v1 inert endpoints.
5. Separately authorize one controlled test with bounded spend, then public launch. No marketing campaign transport is implemented by this document.
References: https://www.twilio.com/docs/iam/api-keys/restricted-api-keys ; https://www.twilio.com/docs/usage/security ; https://supabase.com/docs/guides/functions/secrets

# H.A.G. SMS hosted transition — disabled release candidate
Status: review only. Do not execute production SQL or connect Twilio to placeholder URLs using this document alone.
## Read-only baseline observed 2026-11-28
H.A.G. Administration project unrqbfngcgvqnytxbtgj. Existing sport tables, drafts, campaign plans and Gmail infrastructure present. Zero sport preferences, sport consent events, subscriptions and email outbox rows; normal Gmail dispatch disabled. Existing six sport consent functions use draft-sports-v2, not hag-sports-v1. No SMS candidate tables or roles, no Twilio functions at initial inspection. The read-only sms-hosted-preflight.sql passed on the hosted database. Run it again immediately before any actual migration. Do not inspect credentials or subscriber records. Never reapply baseline consolidated, welcome or sport-preferences migrations. Do not disconnect or overwrite Gmail, CMS, authentication or existing website functions.
## Incremental migration order (review only)
1. consent-release-candidate.sql (empty baseline consent wording and version cutover)
2. manual-optout-candidate.sql (confirmed absent on hosted database; fresh administrator proof required)
3. twilio-consent-candidate.sql
4. twilio-dispatch-candidate.sql
5. twilio-delivery-candidate.sql
6. twilio-budget-candidate.sql
7. twilio-runtime-boundaries-candidate.sql
8. twilio-reconciliation-candidate.sql
9. optout-admin-candidate.sql
10. campaign-review-candidate.sql
Each file must be separately reviewed against the exact current hosted function signatures, grants and dependencies. These candidate files contain their own transactions; do not concatenate blindly or apply a partial release. The existing sender-test functions are present; do not reapply. Manual email opt-out is absent and explicitly included above. Gmail signed-worker functions are absent; that separate Gmail release is outside this SMS migration. Both sms-hosted-preflight.sql and sms-hosted-dependencies.sql must pass before migration. Use isolated CI with synthetic data first, then separately plan migration history, transaction and stop-on-failure behavior. No activation, login role credentials or budget changes in this batch.
## Inert endpoint package
package-sms-disabled.sh creates only hag-twilio-inbound and hag-twilio-status, each with JWT verification on, source-level false release constant and an unconditional empty 503 handler that never accesses the request, secrets, database or network. tests/sms-disabled-package-ci.sh tests the exact assembled files. Before deploying either name independently, require successful exact-head package tests, verify names are absent (never replace a live function), verify project plan/quota permits no new charge, and use only the two packaged files per function; never replace the existing project config. After deployment compare metadata, read back files and probe unauthenticated rejection without credentials or real messages. These placeholders must NOT be configured in Twilio. Production callback signature validation, official provider vector/transport checks, privacy retention, quiet hours, lost/ambiguous send reconciliation, provider verification and owner-controlled testing remain future acceptance gates.
## Security review
Supabase security advisor returned informational RLS-with-no-policy findings on 29 private tables (intended deny-by-default for private role/RPC paths; do not add permissive policies). Existing warning: leaked password protection disabled; investigate plan availability and owner authorization separately. Do not change auth settings or upgrade services. Remediation reference: https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection

## Verified hosted milestone
Both inert functions deployed at version 1 with JWT verification on; exact-source readback matched and GitHub Actions run 46161345797 confirmed unauthenticated HTTP 401 for both. Existing functions unchanged. Keep them inert and do not configure Twilio URLs. The read-only dependency preflight passed, including exact baseline signatures, gateway privilege isolation and absence of SMS login identities. New SMS runtime candidate uses distinct TLS-verified role drivers and exact query allowlists. Source lock prevents all hosted operations even with enabled environment flags; actual login provisioning, official Twilio SDK vectors, ingress and scheduler authorization, quiet hours, provider reconciliation and retention remain release gates. No hosted SQL changes or credentials were used.

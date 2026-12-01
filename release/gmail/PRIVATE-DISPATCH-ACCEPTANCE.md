# Controlled private Gmail dispatch connection acceptance
Status: draft-only preparation; **do not execute --approved-pilot before the owner's separate explicit confirmation.**
Reviewed code revision 82c5aee5d82e821c669758f96418d2877e9868ee. No hosted mutation performed. Existing Gmail connection generation 1 is connected and disabled, source lock and scheduler disabled; 20 recorded migrations including 20261130220110.

## Exact prerequisites and limitations
Hosted read-only exact CHECK passed December 1, 2026. Target hag_gmail_dispatch_login is NOLOGIN, original expired password validity 2026-11-28T04:24:53.830637Z; no active HAG sessions. Its sole membership is hag_gmail_dispatch with SET option true, inheritance/admin false. The capability has eight private function execute grants, including the three retained sender-test functions, no direct private table or sequence permissions; login itself has no direct private schema/function/table access. No active sender-test authorization. Do not call any of these functions during the pilot. No role grants changed.
The earlier first-time provisioning script generated random passwords and uploaded private secrets via a temporary file removed afterward. It did not deliberately retain a local password copy. The Supabase CLI secret inventory is names/digests, not retrievable plaintext. Owner-local pilot needs the already existing dispatch password from the owner's secure storage, if available. Do not use the owner database password, recover the stored secret through logs or ad hoc Edge code, reveal a key, reset/rotate a credential, or create a new secret. If unavailable, this pilot is blocked; separately approve a design for in-place non-disclosing hosted diagnostic or a narrowly scoped replacement only if necessary, not a general runtime unlock.
The shared Ohio pooler host must match the official Connect panel exactly: aws-1-us-east-2.pooler.supabase.com, transaction port 6543, project-qualified role, postgres database, official CA PEM. Verify client TLS with verify-full; backend pg_stat_ssl may describe the pooler-to-DB leg instead of client-to-pooler TLS. See https://supabase.com/docs/guides/database/connecting-to-postgres and https://supabase.com/kb/troubleshooting/pg_stat_ssl-shows-ssl-false-when-connecting-via-the-connection-pooler-59edc3 . No retry on 28P01 or transport failure. PostgreSQL password expiry constrains authentication, not active sessions or LOGIN attribute restoration.
Owner uses the existing authenticated Supabase CLI Management API for exact project-bound administrative operations; no owner database password or owner pooler session. CLI compatibility confirmed by help before use; original 26 secret names verified privately before any mutation. Actual owner-local CLI and actual hosted TLS still untested. No schedule, credentials, provider calls or messages. Do not invoke old provisioning scripts. No backups.

## Exact reviewed owner-local commands
From the existing local H.A.G. git repository, after confirming this is the intended origin, create an isolated temporary working tree (not a backup, no main-branch changes):
```sh
git fetch origin admin/phase-3c3-subscription-preview &&
review_dir=$(mktemp -d /tmp/hag-dispatch-review.XXXXXX) &&
git worktree add --detach "$review_dir" 82c5aee5d82e821c669758f96418d2877e9868ee &&
cd "$review_dir" &&
python3 release/gmail/private-dispatch-acceptance.py --self-test &&
python3 release/gmail/private-dispatch-acceptance.py --check
```
Both modes are nonmutating; check uses read-only Management SQL. Stop on failure. Only after separate confirmation and existing private credential availability, in that same reviewed working tree:
```sh
python3 release/gmail/private-dispatch-acceptance.py --approved-pilot
```
The script asks for an explicit confirmation phrase, verified pooler hostname, official local CA file path and hidden existing dispatch password. Enter password only in local hidden prompt; do not send to ChatGPT. If missing, stop before any write. No command argument or persistent password file. The script checks the exact 26 secret names, fresh dormant baseline, and absolute server-checked deadline no later than 180 seconds. It alters only dispatch LOGIN and validity, never PASSWORD; makes exactly one psql verify-full connection, read-only transaction and SET LOCAL ROLE to inspect catalog privileges, then restores original expiry and NOLOGIN in finally. It terminates only exact dispatch-role residual sessions after NOLOGIN and checks zero HAG sessions, original expiry and baseline. All other role states/credentials, encryption, Gmail, Twilio, subscriptions, data and provider integration unchanged. Management SQL uses fixed project target and private temporary SQL files; no raw errors displayed. Do not rerun on ambiguous failure.
If success, provide only the PASS line. If failure, provide only fixed STOP category, no raw output or credentials.

## Emergency recovery (only if approved pilot was actually attempted)
If interrupted, cleanup unconfirmed, or Management request result uncertain, do not run the pilot again. A hard process kill, network outage or delayed management request can defeat finally. Password expiry alone does not restore NOLOGIN or close existing sessions. Recheck independently after the original maximum three-minute window; if needed immediately shut off the exact dispatch identity using the correct project's SQL Editor, after confirming no other approved pilot is running:
```sql
ALTER ROLE hag_gmail_dispatch_login NOLOGIN VALID UNTIL '2026-11-28T04:24:53.830637Z';
SELECT pg_terminate_backend(pid,5000)
FROM pg_stat_activity
WHERE usename='hag_gmail_dispatch_login' AND pid<>pg_backend_pid();
SELECT rolcanlogin, rolvaliduntil FROM pg_roles WHERE rolname='hag_gmail_dispatch_login';
SELECT count(*) AS remaining_dispatch_sessions FROM pg_stat_activity WHERE usename='hag_gmail_dispatch_login';
```
Expect false, exact original expiry (same instant irrespective of display timezone), zero sessions. If activation result was uncertain, repeat the read-only check after its deadline and restore if needed. Run --check again only for read-only verification. Escalate if unable to confirm. Do not revoke memberships, disconnect Gmail, or touch other roles. This is not permission to use recovery SQL now (no pilot attempted).

## Acceptance evidence
All four applicable CI workflows passed at 82c5aee5d82e821c669758f96418d2877e9868ee; Twilio standalone skipped, public evidence probe passed. Disposable full-schema clone exercised exact catalog/preflight predicates with only test actor/database substituted, synthetic metadata and password, real loopback certificate/hostname verify-full TLS, exact membership and privileges, original expiry and synthetic verifier preserved, extra direct grant rejected, failed TLS probe cleanup and zero HAG sessions. Offline orchestration covers denied preflight, uncertain enable, denied probe, restore/termination failure, single attempt and no password DDL. Not actual hosted login acceptance; no real provider traffic. Internal sender test from merged PR #39 already passed; actual external delivery and full header authentication remain separate. Future private signing key handoff and runner activation remain separate approval gates.

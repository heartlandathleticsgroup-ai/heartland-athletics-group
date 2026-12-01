# Independent Administration Center operations candidate
Status: unpublished draft in PR #28. Independent of Phase 3D.5 campaign identity acceptance.
No hosted migration, publication, credential work, enrollment, sending, scheduling, provider change or purchase is authorized by this document.

## Scope
- Search all stored contact records (name/email/phone), including contacts without contact methods; bounded 50-row pages and literal, case-insensitive substring matching.
- Search legacy topic subscription rows separately from current sport-aware preferences, including channel, status, sports, update types and suppression. The two representations must not be summed as unique subscribers.
- Review and save sport catalog entries through the existing proof-gated catalog RPC; explicitly warn about all-current-and-future-sports selections. Staff cannot change a subscriber's actual consent or opt them in through this module.
- Search stored inquiry names, destinations, category and internal triage state. Internal new/in-progress/resolved workflow is deliberately distinct from the existing intake status. Revision-conditional updates and an append-only audit event share the same database transaction. No reply, form redirect, import or Formspree replacement.
- Administrative count snapshot: contacts, contact methods, stored inquiries by triage, legacy topic rows, active unsuppressed sport email/SMS methods, pending/withdrawn sport records and active suppression records. These are stored-record metrics, not send eligibility, billing or unique-person counts.
- Existing website/CMS, authentication, Gmail control, Twilio, consent history, suppressions, mobile app and club placeholders remain unchanged. No youth/roster or app backend expansion.

## Security and release
The new code is disabled by OPERATIONS_RELEASE_ENABLED=false. The original six reader views are retained as fallback. Independent read/triage RPCs use private SECURITY DEFINER implementations with the established administrator proof, explicit auth.uid check, empty search_path and fixed projections, plus exposed SECURITY INVOKER wrappers. Both new tables use forced RLS without direct client grants. No changes to existing roles, policies, authentication, mail provider or campaign gateways.
Search terms and results are transient; navigation, lock and sign-out clear records and invalidate late responses. Rendering uses textContent. No export or persistent browser cache. A stale or uncertain triage write requires reload before retrying.

## Acceptance gates (not waived)
1. Exact-head administrative, CMS, Gmail and subscriber regression checks; isolated operations JS and SQL tests, including unauthorized callers, invalid filters, literal search, pagination, separate sport records, concurrent/stale revision rejection, audit event and count accuracy.
2. Review actual production metadata and proof/role ownership, including authenticated, anon, service_role and every runtime identity; review privacy, retention, audit visibility and performance at expected scale. Confirm fresh proof behavior for both approved passkeys and password/TOTP. No data dump.
3. Separate approval before applying only release/admin/operations-candidate.sql; verify hosted functions, RLS, grants and advisor results with no private record disclosure. No historical migration replay. Keep client release flag false until non-sending browser acceptance.
4. Review desktop/iPhone usability, catalog confirmation and inquiry changes using disposable test records only in isolation. Confirm no data on logout, expiry or module switch. No live sends. Do not infer or recreate subscriber consent.
5. Separate publication approval. Rollback: leave flag false, revoke execute on both new public and private RPCs after review, retain any triage audit data; do not alter existing communication functions, drop existing data or replace credentials.

## Limitations
Formspree records still require a separately approved intake migration. Contact merge/edit, actual subscriber consent change, exports, audit-history browsing, staff assignment and notes are not part of this candidate. Campaign delivery acceptance remains a separate blocker, not a dependency of these operations. Mobile app and player records remain deferred.

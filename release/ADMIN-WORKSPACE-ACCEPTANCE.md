# Administrative workspace follow-up — unpublished candidate
Base: verified current main b7ea37b8551b32109022818f0e483f0b7190c4e3 (merged PR #56).
This is independent of campaign gateway acceptance and the older PR #28. Do not apply PR #28's overlapping operations schema alongside this candidate. Existing merged PRs #55/#56 provide guarded contact/subscriber/inquiry search, inquiry status and sport catalog; this candidate builds on them, not a parallel status table.
The initial staging branch admin/operations-followup-candidate used PR #28's stale base and is not a release candidate. Only the workspace-followup-review branch is intended for review.

## New features
- Search both legacy and sport consent ledgers with distinct origin, exact recorded wording, selections, event, version and channel; suppression search is read-only.
- Claim an open inquiry for yourself, release your own assignment, append a private note, and page through combined existing status audit plus new assignment/note history. No new workflow status model.
- Internal contact labels are private metadata, not identity corrections, canonical display names, subscriber destinations, consent, verification or merges.
- Chicago-local 30-day inbound inquiry and sport consent event counts; stored Gmail enablement, welcome/campaign record counts, campaign review flags, active unsuppressed channel methods and unassigned open inquiries. No provider readiness claim or billing estimate.
- New UI is disabled by WORKSPACE_RELEASE_ENABLED=false. Old UI remains intact; private session clearing follows current auth lifecycle.

## Safeguards and remaining limitations
Private definer implementations validate auth.uid and existing fresh administrator proof with matching actor; public invoker wrappers grant only authenticated execute. New tables forced RLS and no direct client access. Notes are append-only with exact request identity; assignment/label writes use parent row locks, revision compare and atomic audit. No direct assignment to another admin; no administrator roster exposure. No notes or labels in local storage; uncertain writes require reload and audit reconciliation. No deletion, contact merging, destination editing, exports, unblocking or subscriber re-consent. Audit actors shown as IDs. Existing status mutation uses its existing expected-status contract; this batch does not replace it.
Do not enter secrets, health information or unnecessary youth data in notes. Define access, retention and correction procedures before rollout; append-only notes need a separately reviewed privacy correction workflow. Formspree remains separate. Counts are not unique people, campaign eligibility, provider availability or confirmed delivery.

## Acceptance
1. Run exact-head existing Gmail/CMS/auth/records and new workspace tests, using disposable fixtures only. Tests cover denied requests, both ledgers, literal search, channel, assignment ownership/revision, note idempotency, audit and contact isolation, Chicago calendar day metrics and aggregate health. Separate real database acceptance required; no hosted test record creation.
2. Review all actual role memberships, function owner, proof, schema and advisors; compare with current main and verify passkey/TOTP proof on both desktop and iPhone without changing authentication. Review query scale, privacy/retention and device usability.
3. Separate authorization before applying candidate SQL. Keep flag false until non-sending device acceptance and explicit publication approval. Rollback: disable flag and revoke only new public/private RPCs, preserve new audit records and all existing functions.
4. No campaign gateway changes, provider calls, credential replacement, new services, backups, production activation or live sends in this batch.

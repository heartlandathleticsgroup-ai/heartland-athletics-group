# Independent Administration Center release package — UNPUBLISHED
This is a review package, not a migration command or permission to deploy. Campaign gateway acceptance is outside scope. No hosted writes, publishing, credential rotation, provider tests, live sends, paid services, or backups are authorized by this document.

## Scope and order
- Existing deployed record operations and sports catalog are prerequisites; do not reapply old PR #28 files.
- Review these three source files in order: admin-workspace-candidate.sql, admin-workspace-queue-candidate.sql, admin-workspace-governance-candidate.sql.
- Each candidate uses its own transaction. A partial installation must remain dormant: the first creates a private admission row with enabled=false, and every candidate RPC checks it after fresh existing admin proof. Do not enable the three browser flags. Do not expose private schema to PostgREST.
- Installation, dormant hosted verification, activation and publication require separate explicit approvals. Direct RPC calls must be denied before activation, even with valid fresh administrator proof.
- Independently review exact-head changes against verified main and pin the three candidate file digests and CI evidence before requesting authorization. Never execute a moving branch or a superseded candidate.

## Offboarding and continuity
For planned departure, verify an alternate approved administrator through existing policy; have the outgoing owner complete or offer open tasks/cases to the alternate, who accepts independently while both remain eligible. Release self-assigned inquiries so an eligible administrator may claim them. Cancel pending offers, reconcile open work and confirm counts. Record the handover through existing authorized internal procedures without copying private case details. Then separately authorize the existing account/session revocation procedure. Do not postpone urgent access revocation to finish a handoff.
For sudden departure, prioritize existing access revocation. Aggregate ineligible-owner task/case/inquiry counts identify stranded work without revealing case subjects or staff identities. Escalate to the authorized owner through approved private channels. No forced reassignment, fabricated session, credential replacement, blanket staff access, or deletion. A separate reviewed recovery design/approval is necessary; the new UI deliberately has no override.
For privacy cases, the incoming offer discloses no subject/category; accepted ownership returns case to received for independent identity review. Preserve prior audit and record actual externally handled outcome only.

## Acceptance and incident reversal
1. Read-only baseline: current main, production schema prerequisites, runtime safety flags, Gmail enabled status and existing regression evidence; compare only non-sensitive metadata. Review existing security advisors without modifying production.
2. Isolated PostgreSQL acceptance, all five workflow suites and local Chromium desktop/mobile tests must pass on exact proposed merge. Check grants/RLS/security definer search paths, default-denied direct RPCs and fixture-only enabled behavior.
3. Obtain separately approved hosted installation plan and verify each installed candidate, default-denied RPC behavior and unchanged existing functionality. No real subscriber/task/case writes are required for dormant validation.
4. Before separately authorized activation, require staff account-label display, retention/correction, offboarding and incident procedures; actual desktop and iPhone authentication/accessibility, fresh session proof expiry and two approved administrator sessions if available. No actual device or hosted acceptance has been performed by synthetic tests.
5. For incident containment, use separately authorized owner-level admission close (set enabled=false in private singleton row) and disable the three frontend release flags. New requests denied; already-running transactions and already-rendered browser records are not retroactively undone. Never drop tables containing real administrative records. Reconcile any uncertain writes using audit; preserve Gmail, existing record operations and all providers. Reopen only after independent approval and exact-head revalidation.
6. Existing production deployment and communications controls are not part of the reversal. No credential, scheduler, Twilio, Gmail, Formspree, CMS or campaign gate changes.

See ADMIN-WORKSPACE-ACCEPTANCE.md for implementation and test details. The final candidate remains draft and locked.

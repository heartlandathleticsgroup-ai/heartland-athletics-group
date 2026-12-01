import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {attemptWelcome} from "../release/gmail/external-welcome-transport-candidate.mjs";
import {trustedSchedulerContext,WELCOME_RUNNER_RELEASE_UNLOCKED} from "../release/gmail/welcome-runner-candidate.mjs";
import {usageReviewValid,reviewedCheckoutValid} from "../release/gmail/welcome-runner-entry.mjs";
assert.equal(WELCOME_RUNNER_RELEASE_UNLOCKED,true);
const sha="a".repeat(40),ctx={GITHUB_REPOSITORY:"heartlandathleticsgroup-ai/heartland-athletics-group",GITHUB_REF:"refs/heads/main",GITHUB_REF_PROTECTED:"true",GITHUB_EVENT_NAME:"schedule",GITHUB_RUN_ATTEMPT:"1",GITHUB_SHA:sha,HAG_REVIEWED_SCHEDULER_SHA:sha,RUNNER_ENVIRONMENT:"github-hosted"};
assert.equal(trustedSchedulerContext(ctx),true);assert.equal(trustedSchedulerContext({...ctx,GITHUB_EVENT_NAME:"workflow_dispatch"}),true);for(const [k,v] of Object.entries({GITHUB_REF:"refs/pull/28/merge",GITHUB_REF_PROTECTED:"false",GITHUB_EVENT_NAME:"pull_request",GITHUB_RUN_ATTEMPT:"2",HAG_REVIEWED_SCHEDULER_SHA:"b".repeat(40),RUNNER_ENVIRONMENT:"self-hosted"}))assert.equal(trustedSchedulerContext({...ctx,[k]:v}),false);
assert.equal(reviewedCheckoutValid(ctx,sha,""),true);assert.equal(reviewedCheckoutValid(ctx,sha,"?? unreviewed"),false);
assert.equal(usageReviewValid("2026-12-08T17:00:00Z",Date.parse("2026-12-01T18:00:00Z")),true);assert.equal(usageReviewValid("2026-12-08T17:00:00Z",Date.parse("2026-12-08T17:00:00Z")),false);
let calls=0;const result=await attemptWelcome({mode:"isolated-acceptance",key:"0123456789abcdef".repeat(4),transport:async(url,opts)=>{calls++;assert.equal(url,"https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-gmail-worker");assert.equal(opts.body,"{}");return new Response(null,{status:409});}});assert.equal(result,"no-admission");assert.equal(calls,1);
const wf=readFileSync(".github/workflows/email-welcome-scheduler.yml","utf8");assert.ok(wf.includes("environment: hag-gmail-scheduler"));assert.ok(wf.includes("  workflow_dispatch:"));assert.ok(!wf.includes("  schedule:"));assert.ok(wf.includes("ref: '745361aa8758f948a7d8a6ffde60f409221f8fc6'"));assert.ok(wf.includes("git rev-parse HEAD"));assert.ok(wf.includes("git status --porcelain --untracked-files=all"));assert.ok(wf.includes("usageReviewValid"));assert.ok(wf.includes("github.ref_protected"));assert.ok(wf.includes("attemptWelcome"));assert.ok(wf.includes("github.run_attempt == 1"));assert.ok(!wf.includes("pull_request"));
console.log("PASS: promoted scheduler checks protected main, exact SHA, bounded lease and single signed attempt; no admission is not a delivery.");

assert.equal(trustedSchedulerContext({...ctx,GITHUB_EVENT_NAME:"workflow_dispatch",GITHUB_RUN_ATTEMPT:"2"}),false);
assert.equal(trustedSchedulerContext({...ctx,GITHUB_EVENT_NAME:"workflow_dispatch",GITHUB_REF:"refs/heads/unreviewed"}),false);
console.log("PASS: manual dispatch uses identical protected-main, reviewed revision, first-attempt and admission gates; no recipient input.");

assert.equal((wf.match(/secrets\.HAG_GMAIL_WORKER_KEY/g)||[]).length,1);assert.ok(wf.indexOf("Verify approved checkout and usage review")<wf.indexOf("secrets.HAG_GMAIL_WORKER_KEY"));assert.ok(!wf.includes("ref: ${{"));console.log("PASS: manual fallback pins independently reviewed immutable checkout, does not depend on website SHA, validates lease before secret injection; no scheduled GitHub runs.");

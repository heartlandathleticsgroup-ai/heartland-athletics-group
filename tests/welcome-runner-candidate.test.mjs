import assert from "node:assert/strict";
import {WELCOME_RUNNER_RELEASE_UNLOCKED,trustedSchedulerContext,runWelcomeCandidate} from "../release/gmail/welcome-runner-candidate.mjs";
const sha="a".repeat(40);
const valid={GITHUB_REPOSITORY:"heartlandathleticsgroup-ai/heartland-athletics-group",GITHUB_REF:"refs/heads/main",GITHUB_REF_PROTECTED:"true",GITHUB_EVENT_NAME:"schedule",GITHUB_RUN_ATTEMPT:"1",GITHUB_SHA:sha,HAG_REVIEWED_SCHEDULER_SHA:sha,RUNNER_ENVIRONMENT:"github-hosted"};
assert.equal(WELCOME_RUNNER_RELEASE_UNLOCKED,false);
assert.equal(trustedSchedulerContext(valid),true);
for(const [k,v] of Object.entries({GITHUB_REPOSITORY:"fork/example",GITHUB_REF:"refs/pull/28/merge",GITHUB_REF_PROTECTED:"false",GITHUB_EVENT_NAME:"workflow_dispatch",GITHUB_RUN_ATTEMPT:"2",GITHUB_SHA:"b".repeat(40),HAG_REVIEWED_SCHEDULER_SHA:"b".repeat(40),RUNNER_ENVIRONMENT:"self-hosted"})){
 assert.equal(trustedSchedulerContext({...valid,[k]:v}),false,k);
}
let calls=0;
assert.equal(await runWelcomeCandidate({context:valid,key:"fictional",transport:()=>{calls++;throw Error("Unexpected network");}}),"disabled");
assert.equal(calls,0);
console.log("PASS: dormant runner lock, exact protected main context, reviewed SHA, scheduled first attempt and standard hosted runner");

import {usageReviewValid,reviewedCheckoutValid,runProductionWelcome} from "../release/gmail/welcome-runner-entry.mjs";
import {execFileSync} from "node:child_process";
import {readFileSync} from "node:fs";
const now=Date.parse("2026-11-30T00:00:00Z");
assert.equal(usageReviewValid("2026-12-07T00:00:00Z",now),true);
for(const invalid of [undefined,"2026-11-30T00:00:00Z","2026-12-07T00:00:01Z","2026-12-01T00:00:00+00:00","2026-11-31T00:00:00Z","2026-12-01",42]){
 assert.equal(usageReviewValid(invalid,now),false,String(invalid));
}
assert.equal(reviewedCheckoutValid(valid,sha,""),true);
assert.equal(reviewedCheckoutValid(valid,"b".repeat(40),""),false);
assert.equal(reviewedCheckoutValid(valid,sha,"?? unreviewed.mjs"),false);
assert.equal(reviewedCheckoutValid({...valid,GITHUB_REF_PROTECTED:"false"},sha,""),false);
// The source lock must precede any environment read or fetch. Do not
// alter the lock, inject a production context or perform any network call.
const desc=Object.getOwnPropertyDescriptor(process,"env"),savedFetch=globalThis.fetch;
let envReads=0,fetchCalls=0,outcome;
try{
 Object.defineProperty(process,"env",{configurable:true,get(){envReads++;throw Error("Unexpected environment read");}});
 globalThis.fetch=()=>{fetchCalls++;throw Error("Unexpected network");};
 outcome=await runProductionWelcome();
}finally{Object.defineProperty(process,"env",desc);globalThis.fetch=savedFetch;}
assert.equal(outcome,"disabled");assert.equal(envReads,0);assert.equal(fetchCalls,0);
const cli=execFileSync(process.execPath,["release/gmail/welcome-runner-entry.mjs"],{env:{},encoding:"utf8",timeout:3000,stdio:["ignore","pipe","ignore"]});
assert.equal(cli,"HAG welcome scheduler: disabled\n");
const yml=readFileSync("release/gmail/welcome-scheduler.workflow-candidate.yml","utf8");
assert.match(yml,/^on: \{\}$/m);assert.match(yml,/^permissions: \{\}$/m);assert.ok(yml.includes("if: ${{ false }}"));
console.log("PASS: executable runner lock before environment and fetch, exact reviewed checkout, expiring usage review, inert workflow and categorical CLI output");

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

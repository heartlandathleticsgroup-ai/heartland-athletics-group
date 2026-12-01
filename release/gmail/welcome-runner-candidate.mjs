// Dormant production runner candidate. Not imported by any executable workflow.
// The compile-time lock must remain false until separately approved.
import {attemptWelcome} from "./external-welcome-transport-candidate.mjs";
export const WELCOME_RUNNER_RELEASE_UNLOCKED=true;
export function trustedSchedulerContext(e){
 return e?.GITHUB_REPOSITORY==="heartlandathleticsgroup-ai/heartland-athletics-group"
 &&e.GITHUB_REF==="refs/heads/main"&&e.GITHUB_REF_PROTECTED==="true"
 &&["schedule","workflow_dispatch"].includes(e.GITHUB_EVENT_NAME)&&e.GITHUB_RUN_ATTEMPT==="1"
 &&typeof e.GITHUB_SHA==="string"&&/^[a-f0-9]{40}$/.test(e.GITHUB_SHA)
 &&typeof e.HAG_REVIEWED_SCHEDULER_SHA==="string"&&e.HAG_REVIEWED_SCHEDULER_SHA===e.GITHUB_SHA
 &&e.RUNNER_ENVIRONMENT==="github-hosted";
}
// No environment read, real fetch, or executable entrypoint in this candidate.
// The injected transport is strictly a synthetic test double; the production
// adapter and actual secret injection are separate release gates.
export async function runWelcomeCandidate({context,key,transport,clock,nonce}={}){
 if(!WELCOME_RUNNER_RELEASE_UNLOCKED)return "disabled";
 if(!trustedSchedulerContext(context))return "context-denied";
 return attemptWelcome({mode:"isolated-acceptance",key,transport,clock,nonce});
}

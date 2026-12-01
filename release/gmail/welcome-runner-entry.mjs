// Review-only executable candidate, outside .github/workflows.
import {execFileSync} from "node:child_process";
import {fileURLToPath,pathToFileURL} from "node:url";
import {WELCOME_RUNNER_RELEASE_UNLOCKED,trustedSchedulerContext} from "./welcome-runner-candidate.mjs";
import {attemptWelcome} from "./external-welcome-transport-candidate.mjs";

// Non-secret, short-lived owner attestation. Not a live billing meter.
export function usageReviewValid(value,now=Date.now()){
 if(typeof value!=="string"||!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/.test(value)||!Number.isFinite(now))return false;
 const expiry=Date.parse(value);
 return Number.isFinite(expiry)&&new Date(expiry).toISOString().replace(".000Z","Z")===value&&expiry>now&&expiry-now<=7*86400000;
}
export function reviewedCheckoutValid(context,head,status){
 return trustedSchedulerContext(context)&&head===context.GITHUB_SHA&&status==="";
}
const root=fileURLToPath(new URL("../../",import.meta.url));
const git=(args)=>execFileSync("/usr/bin/git",args,{cwd:root,encoding:"utf8",timeout:3000,maxBuffer:65536,stdio:["ignore","pipe","ignore"],env:{PATH:"/usr/bin:/bin",LC_ALL:"C",GIT_CONFIG_NOSYSTEM:"1",GIT_CONFIG_GLOBAL:"/dev/null"}}).trim();
export async function runProductionWelcome(){
 // Do not read environment, checkout, proof key or network until explicitly unlocked.
 if(!WELCOME_RUNNER_RELEASE_UNLOCKED)return "disabled";
 try{
  const names=["GITHUB_REPOSITORY","GITHUB_REF","GITHUB_REF_PROTECTED","GITHUB_EVENT_NAME","GITHUB_RUN_ATTEMPT","GITHUB_SHA","HAG_REVIEWED_SCHEDULER_SHA","RUNNER_ENVIRONMENT"];
  const context=Object.fromEntries(names.map(name=>[name,process.env[name]]));
  if(!trustedSchedulerContext(context))return "context-denied";
  if(!usageReviewValid(process.env.HAG_SCHEDULER_USAGE_REVIEW_UNTIL))return "usage-review-required";
  if(!reviewedCheckoutValid(context,git(["rev-parse","HEAD"]),git(["status","--porcelain","--untracked-files=all"])))return "checkout-denied";
  // Only the existing worker signing-key contract, never a database/provider token.
  const key=process.env.HAG_GMAIL_WORKER_KEY;
  return await attemptWelcome({mode:"isolated-acceptance",key,transport:(url,init)=>fetch(url,init)});
 }catch{return "runner-review";}
}
// No secrets, request headers, errors or provider payload in logs.
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){
 const result=await runProductionWelcome();
 process.stdout.write("HAG welcome scheduler: "+result+"\n");
 if(!["empty","accepted-not-delivered","no-admission","usage-review-required"].includes(result))process.exitCode=1;
}

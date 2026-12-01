// Run only from protected main, inside the existing main-only environment.
// No key, signatures, nonces, body content or raw errors are logged.
import {randomUUID} from "node:crypto";
import {WORKER_URL,workerSignature} from "./runtime/signed-worker-candidate.mjs";
import {pathToFileURL} from "node:url";
export async function checkSignedAcceptance({key,transport,clock=Date.now,nonce=randomUUID}){
 try{
  const stamp=Math.floor(clock()/1000),id=nonce(),sig=workerSignature({key,timestamp:stamp,nonce:id});
  const send=signature=>transport(WORKER_URL,{method:"POST",headers:{"Content-Type":"application/json","x-hag-timestamp":String(stamp),"x-hag-nonce":id,"x-hag-signature":signature},body:"{}",redirect:"error",credentials:"omit",cache:"no-store",signal:AbortSignal.timeout(8000)});
  // Invalid signature first, then valid proof with all delivery gates closed.
  const bad=await send((sig[0]==="0"?"1":"0")+sig.slice(1));
  if(bad.status!==403)return "denial-review";
  const good=await send(sig);
  if(good.status!==409)return "admission-review";
  return "pass";
 }catch{return "transport-review";}
}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){
 const e=process.env;
 if(e.GITHUB_REPOSITORY!=="heartlandathleticsgroup-ai/heartland-athletics-group"||e.GITHUB_REF!=="refs/heads/main"||e.GITHUB_REF_PROTECTED!=="true"||e.GITHUB_EVENT_NAME!=="workflow_dispatch"||e.GITHUB_RUN_ATTEMPT!=="1"||e.RUNNER_ENVIRONMENT!=="github-hosted"){console.log("HAG signed acceptance: context-denied");process.exitCode=1;}
 else {const result=await checkSignedAcceptance({key:e.HAG_GMAIL_WORKER_KEY,transport:fetch});console.log("HAG signed acceptance: "+result);if(result!=="pass")process.exitCode=1;}
}

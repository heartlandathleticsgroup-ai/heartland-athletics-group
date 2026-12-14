// Standalone candidate, not part of existing webhook packages.
// Proposed gateway verify_jwt=true; existing admin RPC still mandatory.
import {createHostedIdentityAdmission,lockedIdentityHandler,HOSTED_IDENTITY_HTTP_UNLOCKED} from "../../identity-admission-http-candidate.mjs";
import {runIdentityDiagnostic,HOSTED_IDENTITY_PROBE_UNLOCKED} from "../../identity-only-diagnostic.mjs";
import {SMS_POOLER_HOST,SMS_CA_PEM_SHA256} from "../../existing-config-candidate.mjs";
const readSecret=(name:string)=>Deno.env.get(name);
if(!HOSTED_IDENTITY_HTTP_UNLOCKED||!HOSTED_IDENTITY_PROBE_UNLOCKED){
 Deno.serve(lockedIdentityHandler());
}else{
 Deno.serve(createHostedIdentityAdmission({
  request:fetch,
  publishableKey:readSecret("SUPABASE_ANON_KEY"),
  readSecret,
  runProbe:async({lane,config}:{lane:string,config:{url:string,ca:string}})=>{
   const postgres=(await import("npm:postgres@3.4.7")).default;
   return runIdentityDiagnostic({mode:"hosted-review",lane,driver:postgres,config,approved:{host:SMS_POOLER_HOST,caSha256:SMS_CA_PEM_SHA256}});
  }
 }));
}

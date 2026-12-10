// Creates a portable review-only Edge Function source tree; no CLI deploy or network.
import {mkdir,copyFile,writeFile,mkdtemp} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join,dirname} from "node:path";
import {fileURLToPath} from "node:url";
const repo=fileURLToPath(new URL("../../",import.meta.url));
const files=["release/sms/native-machine-client-candidate.mjs","release/sms/native-machine-runtime-candidate.mjs","release/sms/fixed-rpc-runtime-candidate.mjs","release/sms/fixed-rpc-client-candidate.mjs","release/sms/operational-provider-candidate.mjs","release/sms/edge-bootstrap.ts","release/sms/runtime-composition.mjs","release/sms/postgres-driver-candidate.mjs","release/sms/existing-config-candidate.mjs","release/sms/twilio-profile-candidate.mjs","release/sms/role-query-candidate.mjs","release/sms/webhook-candidate.mjs","release/gmail/runtime/twilio-signature.mjs"];
export async function stageReviewPackage(){
 const root=await mkdtemp(join(tmpdir(),"hag-sms-review-"));
 for(const name of ["hag-twilio-inbound","hag-twilio-status","hag-sms-identity-diagnostic","hag-sms-ack-worker","hag-campaign-sms","hag-sms-vault-provision"]){
  const dir=join(root,"supabase","functions",name);
  const selected=name==="hag-sms-vault-provision"?["release/sms/vault-provisioning-candidate.mjs","release/sms/fixed-rpc-client-candidate.mjs"]:name==="hag-sms-identity-diagnostic"?["release/sms/identity-admission-http-candidate.mjs","release/sms/identity-only-diagnostic.mjs","release/sms/existing-config-candidate.mjs","release/sms/postgres-driver-candidate.mjs"]:files;
  for(const path of [...selected,"release/sms/entrypoints/"+name+"/index.ts"]){
   const dest=join(dir,path);await mkdir(dirname(dest),{recursive:true});await copyFile(join(repo,path),dest);
  }
  await writeFile(join(dir,"index.ts"),'import "./release/sms/entrypoints/'+name+'/index.ts";\n');
  await writeFile(join(dir,"deno.json"),JSON.stringify({lock:{path:"deno.lock",frozen:true}},null,2)+"\n");
  await copyFile(join(repo,"release/sms/deno.lock"),join(dir,"deno.lock"));
 }
 return root;
}

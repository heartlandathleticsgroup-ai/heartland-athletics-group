import assert from "node:assert/strict";
import {createDormantReadiness} from "../release/gm-dormant-readiness/handler.mjs";
const origin="https://www.heartlandathleticsgroup.com",email="machine-gm-volunteers@heartlandathleticsgroup.com";
const token="synthetic.machine.token.not-a-real-token",owner="synthetic.owner.token.not-a-real-token",password="SYNTHETIC_NEVER_EXPOSE",challenge="SYNTHETIC_CHALLENGE_NEVER_EXPOSE";
const env={SUPABASE_ANON_KEY:"synthetic-public-key",HAG_PROJECT_PUBLISHABLE_KEY:"synthetic-publishable-key",HAG_GM_VOLUNTEER_TURNSTILE_SECRET:challenge,HAG_GM_VOLUNTEER_MACHINE_EMAIL:email,HAG_GM_VOLUNTEER_MACHINE_PASSWORD:password};
const req=(o=origin,auth=owner,body="{}")=>new Request("https://example.invalid/diagnostic",{method:"POST",headers:{origin:o,authorization:"Bearer "+auth},body});
let reads=[],calls=[],proof=true,closed=true,loginOk=true,denied=true,cleanup=true;
const out=(data,status=200)=>new Response(JSON.stringify(data),{status});
const handler=createDormantReadiness({read:k=>{reads.push(k);return env[k];},request:async(url,options)=>{
 const p=new URL(url).pathname;calls.push(p);
 if(p.endsWith("hag_admin_gm_dormant_proof"))return proof?out({ok:true,documentClosed:closed,campaignClosed:true,machineDisabled:true,bucketsReady:true}):out({code:"42501"},403);
 if(p.endsWith("/token")){assert.equal(JSON.parse(options.body).email,email);return loginOk?out({access_token:token,user:{email}}):out({},400);}
 if(p.endsWith("hag_gm_volunteer_machine"))return denied?out({code:"42501"},403):out({},500);
 if(p.endsWith("/logout"))return out({},cleanup?200:500);
 throw Error("Unexpected request");
}});
assert.equal((await handler(req("https://example.invalid"))).status,403);assert.equal(reads.length,0);
assert.equal((await handler(req(origin,"short"))).status,403);assert.equal(reads.length,0);
proof=false;assert.equal((await handler(req())).status,403);assert.deepEqual(reads,["SUPABASE_ANON_KEY"]);proof=true;reads=[];calls=[];
closed=false;assert.equal((await handler(req())).status,409);assert.deepEqual(reads,["SUPABASE_ANON_KEY"]);closed=true;reads=[];calls=[];
let r=await handler(req());assert.equal(r.status,200);let raw=await r.text();for(const v of [email,password,challenge,token,owner])assert(!raw.includes(v));let j=JSON.parse(raw);
for(const k of ["ownerVerified","documentClosed","campaignClosed","publishableKeyPresent","turnstileSecretPresent","machineEmailMatches","machinePasswordPresent","machineLoginVerified","disabledMachineDenied","sessionCleanupConfirmed"])assert.equal(j[k],true,k);
assert.equal(j.turnstileChallengeVerified,false);assert.equal(calls.length,4);
env.HAG_GM_VOLUNTEER_MACHINE_EMAIL="other@example.invalid";calls=[];j=await (await handler(req())).json();assert.equal(j.machineEmailMatches,false);assert.equal(calls.length,1);env.HAG_GM_VOLUNTEER_MACHINE_EMAIL=email;
loginOk=false;calls=[];j=await(await handler(req())).json();assert.equal(j.machineLoginVerified,false);assert.equal(calls.length,2);loginOk=true;
denied=false;cleanup=false;j=await(await handler(req())).json();assert.equal(j.machineLoginVerified,true);assert.equal(j.disabledMachineDenied,false);assert.equal(j.sessionCleanupConfirmed,false);
console.log("PASS: owner and closed-state fences, exact machine identity, credential non-disclosure, honest denial and cleanup results, no write path");

import {summary,READINESS_RELEASED} from "../admin/gm-readiness.mjs";
assert.equal(READINESS_RELEASED,false);
assert.match(summary({...j,machineDisabled:false}),/unavailable/);
assert.match(summary(j),/session closed — unverified/);
assert(!summary({...j,details:password}).includes(password));
for(const key of ["machineDisabled","campaignClosed","documentClosed"]){
 const blocked=createDormantReadiness({read:k=>{assert.equal(k,"SUPABASE_ANON_KEY");return env[k];},
 request:async()=>out({ok:true,machineDisabled:true,campaignClosed:true,documentClosed:true,[key]:false})});
 assert.equal((await blocked(req())).status,409);
}

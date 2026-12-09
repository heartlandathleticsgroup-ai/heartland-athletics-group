import assert from "node:assert/strict";
import {createVaultProvisioning,PROVISION_URL,VAULT_PROVISIONING_UNLOCKED} from "../release/sms/vault-provisioning-candidate.mjs";
import {deriveLaneKey} from "../release/sms/fixed-rpc-client-candidate.mjs";
const id="00000000-0000-4000-8000-000000000121",origin="https://www.heartlandathleticsgroup.com",token="a".repeat(32),key="b".repeat(32),jwt="fixture.jwt.signature";
let calls=[],reads=[],result=true,ready=true,fail=false;
const read=n=>{reads.push(n);return {"HAG_PROJECT_PUBLISHABLE_KEY":"sb_publishable_fixture","HAG_SMS_TWILIO_AUTH_TOKEN":token,"HAG_SMS_TWILIO_API_KEY_SECRET":key}[n];};
const request=async(url,o)=>{
 assert.ok(url.startsWith("https://unrqbfngcgvqnytxbtgj.supabase.co/rest/v1/rpc/"));
 assert.equal(o.headers.Authorization,"Bearer "+jwt);assert.equal(o.redirect,"error");assert.equal(o.credentials,"omit");
 const p=JSON.parse(o.body);calls.push(url.split("/").pop());
 if(url.endsWith("_ready")){assert.deepEqual(p,{p_id:id});return Response.json(ready);}
 assert.equal(url.split("/").pop(),"hag_sms_vault_provision_commit");
 assert.deepEqual(p,{p_id:id,p_inbound:deriveLaneKey("inbound",token).toString("hex"),p_receipts:deriveLaneKey("receipts",token).toString("hex"),p_ack:deriveLaneKey("ack",key).toString("hex"),p_campaign:deriveLaneKey("campaign",key).toString("hex")});
 assert.ok(!o.body.includes(token)&&!o.body.includes(key));
 if(fail)throw Error("synthetic sensitive "+p.p_inbound);
 return Response.json(result);
};
const req=(body=JSON.stringify({authorizationId:id}),o={})=>new Request(PROVISION_URL,{method:"POST",headers:{origin,authorization:"Bearer "+jwt,"Content-Type":"application/json",...o},body});
const handler=createVaultProvisioning({mode:"isolated",read,request});
assert.equal(VAULT_PROVISIONING_UNLOCKED,false);
assert.equal((await createVaultProvisioning({mode:"hosted-review",read,request})(req())).status,503);assert.equal(reads.length,0);
assert.equal((await handler(req(undefined,{origin:"https://evil.invalid"}))).status,403);
assert.equal((await handler(req(undefined,{authorization:"invalid"}))).status,403);
assert.equal((await handler(req('{"authorizationId":"'+id+'","authorizationId":"'+id+'"}'))).status,403);
assert.equal((await handler(req('{"authorizationId":"'+id+'","key":"x"}'))).status,403);
assert.equal(reads.length,0);assert.equal(calls.length,0);
ready=false;assert.equal((await handler(req())).status,403);assert.deepEqual(reads,["HAG_PROJECT_PUBLISHABLE_KEY"]);
ready=true;reads=[];calls=[];
const response=await handler(req());assert.equal(response.status,200);assert.deepEqual(await response.json(),{passed:true});
assert.deepEqual(reads,["HAG_PROJECT_PUBLISHABLE_KEY","HAG_SMS_TWILIO_AUTH_TOKEN","HAG_SMS_TWILIO_API_KEY_SECRET"]);
assert.deepEqual(calls,["hag_sms_vault_provision_ready","hag_sms_vault_provision_commit"]);
const oldLog=console.log,oldError=console.error,logs=[];console.log=(...x)=>logs.push(x.join(" "));console.error=(...x)=>logs.push(x.join(" "));
try{fail=true;calls=[];const f=await handler(req());assert.equal(f.status,503);assert.deepEqual(await f.json(),{passed:false});assert.equal(calls.length,2);assert.deepEqual(logs,[]);}finally{console.log=oldLog;console.error=oldError;}
console.log("PASS: locked provisioning, exact request, no credentials before admin admission, lane derivation, bounded sanitized result, no retry or application log exposure");

import assert from "node:assert/strict";
import {createVaultProvisioning,PROVISION_URL,VAULT_PROVISIONING_UNLOCKED,VAULT_CANARY_UNLOCKED} from "../release/sms/vault-provisioning-candidate.mjs";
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

// Same URL, request shape and RPCs; synthetic mode cannot access provider secrets.
const cid="cafe0000-0000-4000-8000-000000000121",fixture=cid.replaceAll("-","");
const canaryReads=[],canaryCalls=[];
const canaryRead=n=>{canaryReads.push(n);assert.equal(n,"HAG_PROJECT_PUBLISHABLE_KEY");return "sb_publishable_fixture";};
const canaryRequest=async(url,o)=>{
 canaryCalls.push(url);const body=JSON.parse(o.body);
 assert.equal(body.p_id,cid);assert.equal(o.headers.Authorization,"Bearer "+jwt);
 if(url.endsWith("_ready"))return Response.json(true);
 assert.deepEqual(body,{p_id:cid,p_inbound:deriveLaneKey("inbound",fixture).toString("hex"),p_receipts:deriveLaneKey("receipts",fixture).toString("hex"),p_ack:deriveLaneKey("ack",fixture.split("").reverse().join("")).toString("hex"),p_campaign:deriveLaneKey("campaign",fixture.split("").reverse().join("")).toString("hex")});
 return Response.json(true);
};
assert.equal(VAULT_CANARY_UNLOCKED,false);
const cr=req(JSON.stringify({authorizationId:cid}));
assert.equal((await createVaultProvisioning({mode:"hosted-canary",read:canaryRead,request:canaryRequest})(cr)).status,503);
const ch=createVaultProvisioning({mode:"isolated-canary",read:canaryRead,request:canaryRequest});
assert.equal((await ch(req())).status,403);
assert.equal(canaryReads.length,0);
assert.equal((await ch(req(JSON.stringify({authorizationId:cid})))).status,200);
assert.deepEqual(canaryReads,["HAG_PROJECT_PUBLISHABLE_KEY"]);assert.equal(canaryCalls.length,2);
assert.equal((await handler(req(JSON.stringify({authorizationId:cid})))).status,403);
console.log("PASS: locked canary uses identical RPC path, synthetic inputs only, real ticket rejected");

/* Browser-compatible preflight matrix; no network, environment, or real secrets. */
const internal="https://edge-runtime.supabase.com/hag-sms-vault-provision";
const prefix="https://edge-runtime.supabase.com/functions/v1/hag-sms-vault-provision";
const pre=(url=PROVISION_URL,overrides={})=>new Request(url,{method:"OPTIONS",headers:{origin,"access-control-request-method":"POST","access-control-request-headers":"apikey,authorization,content-type",...overrides}});
const beforeReads=canaryReads.length,beforeCalls=canaryCalls.length;
for(const url of [PROVISION_URL,internal,prefix,"http://localhost:9000/hag-sms-vault-provision"]){
 for(const o of [origin,"https://heartlandathleticsgroup.com"]){
  const v=await ch(pre(url,{origin:o,"access-control-request-headers":"Authorization, Content-Type, Apikey"}));
  assert.equal(v.status,204);assert.equal(v.headers.get("access-control-allow-origin"),o);assert.equal(v.headers.get("access-control-allow-methods"),"POST");
  assert.deepEqual(v.headers.get("access-control-allow-headers").split(",").sort(),["apikey","authorization","content-type"]);
  assert.equal(v.headers.get("access-control-allow-credentials"),null);assert.equal(v.headers.get("access-control-max-age"),"0");assert.equal(await v.text(),"");
 }
}
for(const url of [internal+"/",internal+"/extra",internal+"?probe=1","https://edge-runtime.supabase.com/other/hag-sms-vault-provision","https://edge-runtime.supabase.com/hag-sms-vault-provision-evil","https://edge-runtime.supabase.com/%68ag-sms-vault-provision"])assert.equal((await ch(pre(url))).status,403);
for(const o of ["null","https://evil.invalid","http://www.heartlandathleticsgroup.com","https://www.heartlandathleticsgroup.com.evil.invalid"]){
 const v=await ch(pre(internal,{origin:o}));assert.equal(v.status,403);assert.equal(v.headers.get("access-control-allow-origin"),null);
}
for(const o of [{"access-control-request-method":"GET"},{"access-control-request-method":""},{"access-control-request-headers":"authorization,apikey,x-extra"},{"access-control-request-headers":"authorization,authorization"},{"access-control-request-headers":""}])assert.equal((await ch(pre(internal,o))).status,403);
assert.equal((await ch(new Request(internal,{method:"OPTIONS"}))).status,403);
assert.equal((await createVaultProvisioning({mode:"hosted-canary",read:canaryRead,request:canaryRequest})(pre())).status,503);
assert.equal((await ch(new Request(internal,{method:"POST",headers:{origin,"content-type":"application/json"},body:JSON.stringify({authorizationId:cid})}))).status,403);
assert.equal((await ch(new Request(internal,{method:"GET",headers:{origin}}))).status,403);
assert.equal(canaryReads.length,beforeReads);assert.equal(canaryCalls.length,beforeCalls);
const mapped=await ch(new Request(internal,{method:"POST",headers:{origin,authorization:"Bearer "+jwt,"content-type":"application/json"},body:JSON.stringify({authorizationId:cid})}));
assert.equal(mapped.status,200);assert.equal(mapped.headers.get("access-control-allow-origin"),origin);assert.deepEqual(await mapped.json(),{passed:true});assert.equal(canaryCalls.length,beforeCalls+2);
console.log("PASS: exact runtime path variants, browser preflight headers, hostile origin/path/header denials, no preflight reads or RPCs, unchanged authenticated POST gate");

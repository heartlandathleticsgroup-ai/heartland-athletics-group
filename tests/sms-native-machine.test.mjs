import assert from "node:assert/strict";
import {createNativeMachineRpc,NATIVE_SMS_MACHINE_UNLOCKED} from "../release/sms/native-machine-client-candidate.mjs";
import {fixedRuntimeRoute,packagedNativeRuntime,NATIVE_SMS_RUNTIME_UNLOCKED} from "../release/sms/native-machine-runtime-candidate.mjs";
import {createHmac} from "node:crypto";
import {INBOUND_URL} from "../release/sms/webhook-candidate.mjs";
import {TWILIO_PROFILE} from "../release/sms/twilio-profile-candidate.mjs";
const password="fixture-password-"+ "z".repeat(32),email="machine@example.invalid",pub="sb_publishable_fixture",jwt="fixture.jwt.signature",id="00000000-0000-4000-8000-000000000111";
const names=[],requests=[];let now=1800000000000,fail=false;
const read=n=>{names.push(n);return {HAG_PROJECT_PUBLISHABLE_KEY:pub,HAG_SMS_MACHINE_EMAIL:email,HAG_SMS_MACHINE_PASSWORD:password,HAG_SMS_TWILIO_ACCOUNT_SID:"AC"+"a".repeat(32),HAG_SMS_TWILIO_SERVICE_SID:TWILIO_PROFILE.serviceSid,HAG_SMS_TWILIO_NUMBER:TWILIO_PROFILE.number,HAG_SMS_TWILIO_AUTH_TOKEN:"a".repeat(32)}[n];};
const request=async(url,o)=>{
 assert.equal(o.redirect,"error");assert.equal(o.credentials,"omit");assert.equal(o.headers.apikey,pub);
 const b=JSON.parse(o.body);requests.push(url);
 if(url.endsWith("/auth/v1/token?grant_type=password")){assert.deepEqual(b,{email,password});assert.equal(o.headers.Authorization,undefined);return Response.json({access_token:jwt,expires_in:3600,refresh_token:"not retained"});}
 assert.ok(url.endsWith("/rest/v1/rpc/hag_sms_native_machine"));assert.equal(o.headers.Authorization,"Bearer "+jwt);assert.ok(!o.body.includes(password)&&!o.body.includes("refresh_token"));
 assert.deepEqual(Object.keys(b),["p_lane","p_op","p_nonce","p_epoch","p_payload"]);assert.equal(b.p_lane,"inbound");assert.equal(b.p_op,"inbound");
 return fail?new Response(null,{status:503}):Response.json(true);
};
const opts={mode:"isolated-acceptance",lane:"inbound",read,request,clock:()=>now,nonce:()=>id};
assert.equal(NATIVE_SMS_MACHINE_UNLOCKED,false);assert.equal(NATIVE_SMS_RUNTIME_UNLOCKED,false);
assert.throws(()=>createNativeMachineRpc({...opts,mode:"hosted-review"}));assert.equal(names.length,0);
const rpc=createNativeMachineRpc(opts);await assert.rejects(rpc("receipt",[]));assert.equal(requests.length,0);
await Promise.all([rpc("inbound",[]),rpc("inbound",[])]);assert.equal(requests.filter(x=>x.includes("/auth/")).length,1);assert.equal(requests.length,3);
now+=601000;await rpc("inbound",[]);assert.equal(requests.filter(x=>x.includes("/auth/")).length,2);
fail=true;await assert.rejects(rpc("inbound",[]),/unavailable/);assert.equal(requests.length,6);fail=false;
const locked=packagedNativeRuntime({lane:"inbound",read:()=>{throw Error("must not read");},request:()=>{throw Error("must not call");}});
assert.equal((await locked(new Request(INBOUND_URL))).status,503);
const r=packagedNativeRuntime({...opts});
const p=new URLSearchParams({AccountSid:"AC"+"a".repeat(32),MessagingServiceSid:TWILIO_PROFILE.serviceSid,From:"+12025550131",To:TWILIO_PROFILE.number,MessageSid:"SM"+"b".repeat(32),Body:"STOP",NumMedia:"0"});
const sig=createHmac("sha1","a".repeat(32)).update(INBOUND_URL+[...p.keys()].sort().map(k=>k+p.get(k)).join("")).digest("base64");
const u="https://edge-runtime.supabase.com/hag-twilio-inbound";
const make=(url,signature)=>new Request(url,{method:"POST",headers:{"Content-Type":"application/x-www-form-urlencoded","X-Twilio-Signature":signature},body:p.toString()});
const before=requests.length;assert.equal((await r(make(u,"wrong"))).status,403);assert.equal(requests.length,before);
assert.equal((await r(make(u+"/other",sig))).status,403);assert.equal(requests.length,before);
assert.equal((await r(make(u,sig))).status,200);assert.equal(requests.length,before+2);
assert.equal(fixedRuntimeRoute(make(u+"?bad=1",sig),INBOUND_URL),null);
console.log("PASS: standard Auth token acquisition/cache, fixed RPC, no credential parameters, gateway runtime routing, signature-before-login, fail closed and no retry");

// Existing public browser key is a safe default; never fall back from invalid configured keys.
const fallbackRequests=[];const fallback=createNativeMachineRpc({...opts,read:n=>n==="HAG_PROJECT_PUBLISHABLE_KEY"?undefined:read(n),request:async(url,o)=>{assert.equal(o.headers.apikey,"sb_publishable_JeTzqF2gS0-pEHLs3VLOmg_GmK22bon");fallbackRequests.push(url);return Response.json(url.includes("/auth/")?{access_token:jwt,expires_in:3600}:null);}});
assert.equal(await fallback("inbound",[]),null);assert.equal(fallbackRequests.length,2);
const invalid=createNativeMachineRpc({...opts,read:n=>n==="HAG_PROJECT_PUBLISHABLE_KEY"?"invalid":read(n),request:async()=>{throw Error("unexpected request");}});await assert.rejects(invalid("inbound",[]),/configuration/);

import assert from "node:assert/strict";
import {createHmac} from "node:crypto";
import {checkedSmsDbOptions,createSmsExecutor} from "../release/gmail/runtime/twilio-driver-candidate.mjs";
import {createHostedSmsRuntime,createSmsRuntimeFixture,SMS_RUNTIME_UNLOCKED} from "../release/gmail/runtime/twilio-runtime-candidate.mjs";
import {TWILIO_INBOUND} from "../release/gmail/runtime/twilio-webhook.mjs";
const ca="-----BEGIN CERTIFICATE-----\nfixture\n-----END CERTIFICATE-----",roles=["intake","inbound","receipts","dispatch"];
const database=Object.fromEntries(roles.map(k=>[k,"postgresql://hag_sms_"+k+"_login.unrqbfngcgvqnytxbtgj:fixture@aws-0-us-east-2.pooler.supabase.com:6543/postgres"]));
const config={runtime:"isolated-acceptance",database,ca,accountSid:"AC"+"a".repeat(32),serviceSid:"MG"+"b".repeat(32),number:"+18005550123",authToken:"a".repeat(32),joinKey:"0123456789abcdef".repeat(4),apiKeySid:"SK"+"c".repeat(32),apiSecret:"d".repeat(32),workerKey:"fedcba9876543210".repeat(4),enrollment:false,dispatch:false};
let opens=0,queries=[],network=0,closed=0,identityOk=true;
const postgres=options=>{
 opens++;
 const login=options.username.split(".")[0],role=login.replace(/_login$/,"");
 assert.equal(options.ssl.rejectUnauthorized,true);assert.equal(options.ssl.servername,options.host);assert.equal(options.prepare,false);assert.equal(options.max,1);
 const tx={array:a=>a,unsafe:async(q,args)=>{queries.push({role,q,args});if(q.startsWith("select current_user"))return [{role,login,narrow:identityOk}];if(q.startsWith("select hag_private."))return [{value:true}];return [];}};
 return {begin:fn=>fn(tx),end:async()=>{closed++;}};
};
const fetchFixture=async()=>{network++;throw Error("No network");};
assert.equal(SMS_RUNTIME_UNLOCKED,false);
const hosted=createHostedSmsRuntime({config:{runtime:"approved",dispatch:true,enrollment:true},postgres,fetchFixture});
assert.equal((await hosted.inbound(new Request(TWILIO_INBOUND))).status,503);
assert.equal((await hosted.status({get body(){throw Error("read");}})).status,503);
assert.equal((await hosted.join({})).status,503);assert.equal(await hosted.ack(),"disabled");
assert.equal((await hosted.worker({})).status,503);
assert.equal(opens,0);assert.equal(network,0);
assert.throws(()=>createSmsRuntimeFixture({mode:"production",config,postgres,fetchFixture}));
assert.throws(()=>checkedSmsDbOptions(database.inbound,ca,"dispatch"));
assert.throws(()=>checkedSmsDbOptions(database.inbound.replace("6543","5432"),ca,"inbound"));
assert.throws(()=>checkedSmsDbOptions(database.inbound,"", "inbound"));
const runtime=createSmsRuntimeFixture({mode:"isolated-acceptance",config,postgres,fetchFixture});
assert.equal(opens,4);
await assert.rejects(()=>runtime.join({}));assert.equal(await runtime.ack(),"disabled");assert.equal((await runtime.worker(new Request("https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-sms-worker",{method:"POST"}))).status,403);assert.equal(queries.length,0);
const p=new URLSearchParams({AccountSid:config.accountSid,MessagingServiceSid:config.serviceSid,MessageSid:"SM"+"e".repeat(32),From:"+12025550123",To:config.number,Body:"STOP"});
const sig=createHmac("sha1",config.authToken).update(TWILIO_INBOUND+[...p.keys()].sort().map(k=>k+p.get(k)).join("")).digest("base64");
const req=()=>new Request(TWILIO_INBOUND,{method:"POST",headers:{"content-type":"application/x-www-form-urlencoded","x-twilio-signature":sig},body:p});
assert.equal((await runtime.inbound(req())).status,200);
assert.equal(queries.filter(q=>q.q.startsWith("select hag_private.")).length,1);
assert.equal(queries.at(-1).role,"hag_sms_inbound");assert.equal(queries.at(-1).args[2],"stop");
identityOk=false;assert.equal((await runtime.inbound(req())).status,503);
const e=createSmsExecutor({postgres,url:database.receipts,ca,kind:"receipts"});const before=queries.length;
await assert.rejects(()=>e.execute("select hag_private.sms_ack_claim() as value",[]));assert.equal(queries.length,before);
await e.close();await runtime.close();assert.equal(closed,5);assert.equal(network,0);
console.log("PASS: source-locked SMS runtime, isolated callback opt-out with enrollment/dispatch disabled, strict role capabilities and TLS identity");

 // Complete synthetic worker -> narrow role -> provider response -> receipt path.
 // No real credentials, provider transport, subscriber records or hosted connections.
 const {smsWorkerSignature,SMS_WORKER_URL}=await import("../release/gmail/runtime/twilio-worker-candidate.mjs");
 const {STATUS_URL}=await import("../release/gmail/runtime/twilio-status-candidate.mjs");
 const ticket="00000000-0000-4000-8000-000000000011",dest="+12025550123",providerSid="SM"+"f".repeat(32);
 let seen=new Set(),claimed=false,started=false,finished=false,sent=0,receipts=0;
 const synthetic=options=>{
  const login=options.username.split(".")[0],role=login.replace(/_login$/,"");
  return {begin:fn=>fn({array:a=>a,unsafe:async(q,args)=>{
   if(q.startsWith("select current_user"))return [{role,login,narrow:true}];
   if(q.includes("sms_worker_claim")){assert.equal(role,"hag_sms_dispatch");if(seen.has(args[0])||claimed)return [{value:null}];seen.add(args[0]);claimed=true;return [{value:{ticket,destination:dest}}];}
   if(q.includes("sms_quiet_start")){assert.equal(role,"hag_sms_dispatch");assert.deepEqual(args,[ticket]);started=true;return [{value:true}];}
   if(q.includes("sms_finish_reconcile")){assert.equal(role,"hag_sms_dispatch");assert.ok(started);assert.deepEqual(args,[ticket,"accepted",providerSid]);finished=true;return [{value:true}];}
   if(q.includes("sms_receive_receipt")){assert.equal(role,"hag_sms_receipts");assert.ok(finished);assert.deepEqual(args,[providerSid,dest,"delivered",null]);receipts++;return [{value:true}];}
   if(q.startsWith("SET LOCAL"))return [];
   throw Error("Unexpected query");
  }}),end:async()=>{}};
 };
 const active=createSmsRuntimeFixture({mode:"isolated-acceptance",config:{...config,dispatch:true},postgres:synthetic,fetchFixture:async(url,o)=>{
  assert.ok(started);sent++;assert.equal(new URLSearchParams(o.body).get("To"),dest);
  return new Response(JSON.stringify({sid:providerSid,account_sid:config.accountSid,messaging_service_sid:config.serviceSid,to:dest}),{status:201});
 }});
 const nonce="00000000-0000-4000-8000-000000000012",epoch=Math.floor(Date.now()/1000);
 const workerRequest=()=>new Request(SMS_WORKER_URL,{method:"POST",headers:{"x-hag-timestamp":String(epoch),"x-hag-nonce":nonce,"x-hag-signature":smsWorkerSignature({key:config.workerKey,epoch,nonce})}});
 assert.equal((await active.worker(workerRequest())).status,204);assert.ok(finished);assert.equal(sent,1);
 assert.equal((await active.worker(workerRequest())).status,204);assert.equal(sent,1);
 const statusForm=new URLSearchParams({AccountSid:config.accountSid,MessagingServiceSid:config.serviceSid,MessageSid:providerSid,From:config.number,To:dest,MessageStatus:"delivered"});
 const signature=createHmac("sha1",config.authToken).update(STATUS_URL+[...statusForm.keys()].sort().map(k=>k+statusForm.get(k)).join("")).digest("base64");
 assert.equal((await active.status(new Request(STATUS_URL,{method:"POST",headers:{"content-type":"application/x-www-form-urlencoded","x-twilio-signature":signature},body:statusForm}))).status,204);
 assert.equal(receipts,1);await active.close();
 console.log("PASS: composed synthetic signed worker, restricted dispatch, acceptance receipt and replay denial; no provider traffic");

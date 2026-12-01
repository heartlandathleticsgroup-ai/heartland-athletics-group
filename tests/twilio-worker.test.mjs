import assert from "node:assert/strict";
import {createSmsWorkerFixture,smsWorkerSignature,SMS_WORKER_URL} from "../release/gmail/runtime/twilio-worker-candidate.mjs";
const key="0123456789abcdef".repeat(4),epoch=1795880000,nonce="00000000-0000-4000-8000-000000000001";
let ready=false,calls=0;
const worker=createSmsWorkerFixture({mode:"isolated-acceptance",key,clock:()=>epoch*1000,ready:async()=>ready,run:async(n,e)=>{calls++;assert.equal(n,nonce);assert.equal(e,epoch);}});
function req(stamp=epoch,overrides={},url=SMS_WORKER_URL,body=undefined){
 const sig=smsWorkerSignature({key,epoch:stamp,nonce});
 return new Request(url,{method:"POST",headers:{"x-hag-timestamp":String(stamp),"x-hag-nonce":nonce,"x-hag-signature":sig,...overrides},body});
}
assert.equal((await worker(req())).status,503);
assert.equal(calls,0);
ready=true;
assert.equal((await worker(req(epoch-61))).status,403);
assert.equal((await worker(req(epoch+6))).status,403);
assert.equal((await worker(req(epoch,{"x-hag-signature":"0".repeat(64)}))).status,403);
assert.equal((await worker(req(epoch,{origin:"https://example.com"}))).status,403);
assert.equal((await worker(req(epoch,{},SMS_WORKER_URL+"?x=1"))).status,403);
assert.equal((await worker(req(epoch,{},SMS_WORKER_URL,"{}"))).status,403);
assert.equal(calls,0);
assert.equal((await worker(req())).status,204);assert.equal(calls,1);
// Cross-instance replay is rejected by the atomic database claim, not by local memory.
assert.throws(()=>createSmsWorkerFixture({mode:"production",key,ready:async()=>true,run:async()=>{}}));
console.log("PASS: signed SMS worker request authentication, stale and future rejection, fixed route, no arbitrary body, disabled default");

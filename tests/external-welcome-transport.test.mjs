import assert from "node:assert/strict";
import {attemptWelcome} from "../release/gmail/external-welcome-transport-candidate.mjs";
import {createSignedWorkerFixture,WORKER_URL} from "../release/gmail/runtime/signed-worker-candidate.mjs";
const key="0123456789abcdef".repeat(4),clock=()=>1795839000000,nonce=()=>"00000000-0000-4000-8000-000000000001";
let requests=0,pumps=0,ready=false;
const seen=new Set();
const worker=createSignedWorkerFixture({mode:"isolated-acceptance",key,clock,ready:async()=>ready,consume:async n=>{if(seen.has(n))return false;seen.add(n);return true;},pump:async()=>{pumps++;return "accepted-not-delivered";}});
const transport=(url,init)=>{
 requests++;
 assert.equal(url,WORKER_URL);
 assert.equal(init.method,"POST");
 assert.equal(init.body,"{}");
 assert.equal(init.redirect,"error");
 assert.equal(init.credentials,"omit");
 assert.equal(init.cache,"no-store");
 assert.deepEqual(Object.keys(init.headers).sort(),["Content-Type","x-hag-nonce","x-hag-signature","x-hag-timestamp"]);
 return worker(new Request(url,init));
};
const fixture={mode:"isolated-acceptance",key,clock,nonce,transport};
assert.equal(await attemptWelcome({...fixture,mode:"release-candidate"}),"disabled");
assert.equal(await attemptWelcome({...fixture,key:"invalid"}),"configuration-unavailable");
assert.equal(await attemptWelcome({...fixture,nonce:()=>"invalid"}),"configuration-unavailable");
assert.equal(requests,0);
assert.equal(await attemptWelcome(fixture),"worker-unavailable");
assert.equal(pumps,0);assert.equal(seen.size,0);
ready=true;
assert.equal(await attemptWelcome(fixture),"accepted-not-delivered");
assert.equal(await attemptWelcome(fixture),"worker-rejected");
assert.equal(pumps,1);assert.equal(requests,3);
for(const [response,outcome] of [
 [()=>new Response("x".repeat(513),{status:200}),"response-review"],
 [()=>Response.json({ok:true,outcome:"unexpected"}),"response-review"],
 [()=>Response.json({ok:true,outcome:"ambiguous-hold-no-resend"}),"ambiguous-hold-no-resend"],
 [()=>new Response("",{status:302}),"worker-rejected"],
 [()=>{throw Error("synthetic transport failure");},"transport-review"]
]){
 let calls=0;
 assert.equal(await attemptWelcome({...fixture,transport:()=>{calls++;return response();}}),outcome);
 assert.equal(calls,1);
}
console.log("PASS: isolated external signed transport: fixed route, disabled refusal, replay, bounded response, accepted-not-delivered, ambiguity and no retry; no external requests");

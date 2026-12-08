import assert from "node:assert/strict";
import {SMS_COVERAGE_SOURCE_VERIFIED,reviewCoverageFixture,topologyReviewRequests,reviewTopologyFixture} from "../release/sms/coverage-review-candidate.mjs";
import {TWILIO_PROFILE} from "../release/sms/twilio-profile-candidate.mjs";
const now=Date.now(),profile={accountSid:"AC"+"a".repeat(32),number:TWILIO_PROFILE.number,serviceSid:TWILIO_PROFILE.serviceSid,sinkSid:"DG"+"b".repeat(32),subscriptionSid:"DF"+"c".repeat(32)};
const evidence={...profile,complete:true,errors:0,from:now-60000,through:now-1000,observedAt:now,lagMs:1000,proofDigest:"d".repeat(64),stopIds:["NO"+"e".repeat(32)]};
const ledger={from:evidence.from,previousThrough:evidence.from,through:evidence.through,stopIds:[...evidence.stopIds]};
const base={mode:"isolated-acceptance",now,profile,evidence,ledger};
assert.equal(SMS_COVERAGE_SOURCE_VERIFIED,false);
const good=reviewCoverageFixture(base);assert.equal(good.eligible,true);assert.equal(good.action,"review-only");assert.match(good.evidenceDigest,/^[a-f0-9]{64}$/);
for(const patch of [{complete:false},{errors:1},{lagMs:5001},{observedAt:now+1},{observedAt:now-31000},{through:now-31000},{sinkSid:"DG"+"d".repeat(32)},{serviceSid:"MG"+"0".repeat(32)},{proofDigest:""},{stopIds:[]},{stopIds:[...evidence.stopIds,...evidence.stopIds]}])assert.equal(reviewCoverageFixture({...base,evidence:{...evidence,...patch}}).action,"hold");
for(const patch of [{previousThrough:ledger.from-1},{through:ledger.through+1},{stopIds:[]},{stopIds:["NO"+"f".repeat(32)]}])assert.equal(reviewCoverageFixture({...base,ledger:{...ledger,...patch}}).action,"hold");
assert.equal(reviewCoverageFixture({...base,mode:"hosted-review"}).action,"hold");
assert.equal(reviewCoverageFixture({}).action,"hold");
console.log("PASS: independent coverage evidence contract, missing STOP, identity drift, errors, lag, gaps, stale proof, no automatic lease renewal or hosted authorization");

const topology={mode:"isolated-acceptance",accountSid:profile.accountSid,sinkSid:profile.sinkSid,subscriptionSid:profile.subscriptionSid,sink:{sid:profile.sinkSid,sink_type:"webhook",status:"active",sink_configuration:{destination:"https://fixture.invalid/hag-twilio-suppression",method:"POST"}},subscription:{sid:profile.subscriptionSid,account_sid:profile.accountSid,sink_sid:profile.sinkSid},events:{types:[{account_sid:profile.accountSid,subscription_sid:profile.subscriptionSid,type:"com.twilio.messaging.inbound-message.received",schema_version:8}],meta:{page:0,next_page_url:null}}};
assert.equal(topologyReviewRequests(topology).length,3);assert.ok(topologyReviewRequests(topology).every(x=>x.method==="GET"&&x.url.startsWith("https://events.twilio.com/v1/")));
assert.deepEqual(reviewTopologyFixture(topology),{eligible:true,action:"review-only",coverageProven:false});
assert.equal(reviewTopologyFixture({...topology,sink:{...topology.sink,status:"failed"}}).action,"hold");
assert.equal(reviewTopologyFixture({...topology,events:{...topology.events,meta:{page:0,next_page_url:"https://fixture.invalid"}}}).action,"hold");
assert.equal(reviewTopologyFixture({...topology,subscription:{...topology.subscription,sink_sid:"DG"+"0".repeat(32)}}).action,"hold");
console.log("PASS: exact read-only topology identity, pagination and failure checks; no provider coverage inference");

import {createHandoffFixture,SMS_TRANSPORT_HANDOFF_UNLOCKED} from "../release/sms/transport-handoff-candidate.mjs";
const ticket="00000000-0000-4000-8000-000000000201",msg={lane:"cycle",ticket,destination:"+12025550141",body:"Synthetic acknowledgment"};
const hconfig={mode:"isolated-acceptance",accountSid:profile.accountSid,serviceSid:profile.serviceSid,number:profile.number};
let consumes=0,deliveries=0,allow=true;
const response={status:201,body:{sid:"SM"+"1".repeat(32),account_sid:profile.accountSid,messaging_service_sid:profile.serviceSid,from:profile.number,to:msg.destination}};
const handoff=createHandoffFixture({...hconfig,consumeCommitted:async x=>{consumes++;assert.ok(Object.isFrozen(x));assert.equal(x.body,"Synthetic acknowledgment");return allow;},deliverFixture:async x=>{deliveries++;assert.equal(x.body,"Synthetic acknowledgment");return response;}});
assert.equal(SMS_TRANSPORT_HANDOFF_UNLOCKED,false);
allow=false;assert.equal((await handoff(msg)).outcome,"held");assert.equal(deliveries,0);
allow=true;const pending=handoff(msg);msg.body="Changed after authorization";assert.equal((await pending).outcome,"accepted");assert.equal(deliveries,1);msg.body="Synthetic acknowledgment";
const badCommit=createHandoffFixture({...hconfig,consumeCommitted:async()=>{throw Error("uncertain");},deliverFixture:async()=>{deliveries++;}});
assert.equal((await badCommit(msg)).outcome,"held");assert.equal(deliveries,1);
const timeoutCommit=createHandoffFixture({...hconfig,authorizeMs:5,consumeCommitted:async()=>new Promise(resolve=>setTimeout(()=>resolve(true),25)),deliverFixture:async()=>{deliveries++;}});
assert.equal((await timeoutCommit(msg)).outcome,"held");
const ambiguous=createHandoffFixture({...hconfig,consumeCommitted:async()=>true,transportMs:5,deliverFixture:async(_m,signal)=>{deliveries++;return new Promise(resolve=>signal.addEventListener("abort",()=>resolve(response),{once:true}));}});
assert.equal((await ambiguous(msg)).outcome,"held");assert.equal(deliveries,2);
for(const code of [21610,30630]){
 const block=createHandoffFixture({...hconfig,consumeCommitted:async()=>true,deliverFixture:async()=>({status:400,body:{code}})});
 assert.deepEqual(await block(msg),{outcome:"provider-blocked",receipt:null,errorCode:String(code)});
}
const wrong=createHandoffFixture({...hconfig,consumeCommitted:async()=>true,deliverFixture:async()=>({...response,body:{...response.body,from:"+18005550123"}})});
assert.equal((await wrong(msg)).outcome,"held");
assert.throws(()=>createHandoffFixture({...hconfig,mode:"hosted-review",consumeCommitted:async()=>true,deliverFixture:async()=>response}));
await new Promise(resolve=>setTimeout(resolve,30));assert.equal(deliveries,2);
console.log("PASS: committed handoff before immutable payload delivery, uncertain commit and timeout denial, no retry, exact provider response and raw block codes");

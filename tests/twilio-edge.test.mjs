import assert from "node:assert/strict";
import {createHmac} from "node:crypto";
import {SMS_EDGE_UNLOCKED,disabledSmsEdgeHandler,createSmsEdgeFixture} from "../release/gmail/runtime/twilio-edge-candidate.mjs";
import {TWILIO_INBOUND} from "../release/gmail/runtime/twilio-webhook.mjs";
import {STATUS_URL} from "../release/gmail/runtime/twilio-status-candidate.mjs";
const accountSid="AC"+"a".repeat(32),serviceSid="MG"+"b".repeat(32),number="+18005550123",authToken="a".repeat(32),dest="+12025550123",sid="SM"+"c".repeat(32);
let inbound=[],receipts=[],ok=true;
const inboundQuery=async(sql,params)=>{inbound.push({sql,params});return {rows:[{value:ok}]};};
const receiptQuery=async(sql,params)=>{receipts.push({sql,params});return {rows:[{value:ok}]};};
const config={mode:"isolated-acceptance",accountSid,serviceSid,number,authToken,inboundQuery,receiptQuery,joinReady:async()=>true};
const route=createSmsEdgeFixture(config);
function request(kind,body,opts={}){
 const url=kind==="inbound"?TWILIO_INBOUND:STATUS_URL;
 const p=new URLSearchParams({AccountSid:accountSid,MessagingServiceSid:serviceSid,MessageSid:sid,From:kind==="inbound"?dest:number,To:kind==="inbound"?number:dest,...body});
 const signature=createHmac("sha1",authToken).update(url+[...p.keys()].sort().map(k=>k+p.get(k)).join("")).digest("base64");
 return new Request(opts.url||url,{method:"POST",headers:{"content-type":"application/x-www-form-urlencoded","x-twilio-signature":opts.signature||signature,...opts.headers},body:p});
}
assert.equal(SMS_EDGE_UNLOCKED,false);
assert.throws(()=>createSmsEdgeFixture({...config,mode:"production"}));
assert.throws(()=>createSmsEdgeFixture({...config,receiptQuery:inboundQuery}));
for(const kind of ["inbound","status"]){
 const req=request(kind,kind==="inbound"?{Body:"STOP"}:{MessageStatus:"delivered"});
 assert.equal((await disabledSmsEdgeHandler(kind)(req)).status,503);
 assert.equal(req.bodyUsed,false);
}
assert.equal(inbound.length+receipts.length,0);
assert.equal((await route.inbound(request("inbound",{Body:"STOP"},{signature:"invalid"}))).status,403);
assert.equal((await route.inbound(request("inbound",{Body:"STOP"},{url:TWILIO_INBOUND+"?fake=1"}))).status,403);
assert.equal((await route.inbound(request("inbound",{Body:"STOP"},{url:TWILIO_INBOUND+"/"}))).status,403);
assert.equal((await route.inbound(request("inbound",{Body:"STOP"},{url:"https://example.test/functions/v1/hag-twilio-inbound"}))).status,403);
assert.equal((await route.inbound(request("inbound",{Body:"STOP"},{headers:{origin:"https://example.test"}}))).status,403);
assert.equal(inbound.length+receipts.length,0);
const stop=await route.inbound(request("inbound",{Body:"STOP"},{url:"http://edge-internal/hag-twilio-inbound",headers:{"x-forwarded-host":"fake.example"}}));
assert.equal(stop.status,200);assert.equal(await stop.text(),"<Response/>");
assert.deepEqual(inbound[0].params,[sid,dest,"stop",null,null]);
assert.match(inbound[0].sql,/sms_inbound_event/);assert.equal(receipts.length,0);
assert.equal((await route.inbound(request("inbound",{Body:"JOIN "+"b".repeat(24)}))).status,200);
assert.deepEqual(inbound[1].params,[sid,dest,"join","b".repeat(24),null]);
assert.equal((await route.status(request("status",{MessageStatus:"delivered"}))).status,204);
assert.deepEqual(receipts[0].params,[sid,dest,"delivered",null]);assert.match(receipts[0].sql,/sms_receive_receipt/);
assert.equal(inbound.length,2);
const paused=createSmsEdgeFixture({...config,joinReady:async()=>false});
assert.equal((await paused.inbound(request("inbound",{Body:"JOIN "+"b".repeat(24)}))).status,200);
assert.equal(inbound.length,2);
assert.equal((await paused.inbound(request("inbound",{Body:"STOP"}))).status,200);
assert.equal(inbound.length,3);
assert.equal((await route.status(request("inbound",{Body:"STOP"}))).status,403);
ok=false;assert.equal((await route.status(request("status",{MessageStatus:"failed"}))).status,503);
console.log("PASS: disabled Edge response, canonical route, signed role-bound SQL, no browser access, no cross-route or duplicate replies, no external calls");
